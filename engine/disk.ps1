# Disk: health, and a scanner that says where the space went. Loaded by winshear.psm1. Everything here only reads, except Test-WinshearVolume.

function Get-WinshearDisk {
    <# Every internal or external disk with its health, and its volumes. Reads only. Wear, temperature and hours need administrator and a disk that reports them.
       Verdict: good | watch (Reasons say why) | bad #>
    $admin = (Get-WinshearContext).Elevated
    $trim = try { [Microsoft.Win32.Registry]::GetValue('HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\FileSystem', 'DisableDeleteNotification', 0) -ne 1 } catch { $true }
    $volumes = @(Get-Volume | Where-Object { $_.DriveLetter -and [string]$_.DriveType -eq 'Fixed' -and $_.Size })
    $parts = @(Get-Partition -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter })
    foreach ($d in Get-PhysicalDisk | Sort-Object { [int]$_.DeviceId }) {
        $c = if ($admin) { try { $d | Get-StorageReliabilityCounter -ErrorAction Stop } catch { $null } }
        $mine = @($parts | Where-Object { [string]$_.DiskNumber -eq [string]$d.DeviceId } | ForEach-Object { [string]$_.DriveLetter })
        $why = @()
        if ([string]$d.HealthStatus -ne 'Healthy') { $why += 'health' }
        if ($c.Wear -ge 80) { $why += 'wear' }
        if ($c.Temperature -ge 70) { $why += 'hot' }
        if ($c.ReadErrorsUncorrected -gt 0 -or $c.WriteErrorsUncorrected -gt 0) { $why += 'errors' }
        $v = @($volumes | Where-Object { [string]$_.DriveLetter -in $mine } | Sort-Object DriveLetter | ForEach-Object {
            [pscustomobject]@{ Letter = [string]$_.DriveLetter; Label = [string]$_.FileSystemLabel; Format = [string]$_.FileSystemType; Size = [long]$_.Size; Free = [long]$_.SizeRemaining
                Healthy = [string]$_.HealthStatus -eq 'Healthy'; Full = $_.SizeRemaining -lt $_.Size * 0.1; System = "$($_.DriveLetter):" -eq $env:SystemDrive } })
        if (@($v | Where-Object { -not $_.Healthy }).Count) { $why += 'volume' }
        if (@($v | Where-Object { $_.Full }).Count) { $why += 'full' }
        $media = [string]$d.MediaType; $wear = $hot = $hours = $cut = $null   # really null, or JSON shows them as {}
        if ($media -eq 'SSD') { $cut = $trim; if ($null -ne $c.Wear) { $wear = [int]$c.Wear } }
        # 0 is what many disks answer when they do not know
        if ($c.Temperature) { $hot = [int]$c.Temperature }; if ($c.PowerOnHours) { $hours = [int]$c.PowerOnHours }
        [pscustomobject]@{
            Number = [int]$d.DeviceId; Name = ([string]$d.FriendlyName).Trim(); Media = $media; Bus = [string]$d.BusType; Size = [long]$d.Size
            Verdict = $(if ('health' -in $why) { 'bad' } elseif ($why) { 'watch' } else { 'good' }); Reasons = $why
            Wear = $wear; Temperature = $hot; Hours = $hours; Trim = $cut; Volumes = $v
        }
    }
}

function Test-WinshearVolume {
    <# Looks for errors in the file system of a drive while Windows runs (the online scan of chkdsk). -> none | found (a restart with chkdsk fixes them) | failed #>
    param([Parameter(Mandatory)][ValidatePattern('^[A-Za-z]$')][string]$Letter)
    Assert-MayChange   # it may note down errors for a later repair
    switch ([string](Repair-Volume -DriveLetter $Letter -Scan)) { 'NoErrorsFound' { 'none' } { $_ -in 'ErrorsFound', 'SpotFixNeeded' -or $_ -like '*Error*Fix*' } { 'found' } default { "failed: $_" } }
}

function Start-WinshearScan {
    <# Starts measuring a folder or drive in the background and returns at once. The object has Files, Bytes, Denied, Done, Error and Stop();
       when Done, Root is a tree: Name, Path, Size, Files, Folders (largest first), and Biggest lists the largest files. Links and cloud-only files take no space and count as such. #>
    param([string]$Path = "$env:SystemDrive\", [int]$Biggest = 200)
    if (-not (Test-Path -LiteralPath $Path -PathType Container)) { throw "There is no folder $Path" }
    if (-not ('Winshear.Scan' -as [type])) {
        Add-Type -TypeDefinition @'
using System; using System.Collections.Generic; using System.IO; using System.Runtime.InteropServices; using System.Threading; using Microsoft.Win32.SafeHandles;
namespace Winshear {
  public class Folder {
    public string Name; public string Path; public long Size; public long Files; public Folder[] Folders = none; public bool Denied;
    internal long Own, OwnFiles; internal List<Folder> Kids; static readonly Folder[] none = new Folder[0];
    internal void Close() {   // adds up from the leaves; a stack of our own, because folders can be nested deeper than a thread's stack
      var order = new List<Folder>(); var todo = new Stack<Folder>(); todo.Push(this);
      while (todo.Count > 0) { var f = todo.Pop(); order.Add(f); if (f.Kids != null) foreach (var k in f.Kids) todo.Push(k); }
      for (int i = order.Count - 1; i >= 0; i--) { var f = order[i]; f.Size = f.Own; f.Files = f.OwnFiles;
        if (f.Kids != null) { foreach (var k in f.Kids) { f.Size += k.Size; f.Files += k.Files; } f.Kids.Sort((a, b) => b.Size.CompareTo(a.Size)); f.Folders = f.Kids.ToArray(); f.Kids = null; } } }
  }
  public class BigFile { public string Path; public long Size; public DateTime Changed; }
  public class Scan {
    public Folder Root; public BigFile[] Biggest = new BigFile[0]; public string Error; public volatile bool Done; public long Files { get { return Interlocked.Read(ref files); } } public long Bytes { get { return Interlocked.Read(ref bytes); } } public long Denied { get { return Interlocked.Read(ref denied); } }
    long files, bytes, denied; int busy, idle; volatile bool stop; readonly int keep; readonly string store;
    readonly Stack<Folder> todo = new Stack<Folder>(); readonly List<BigFile> big = new List<BigFile>(); long floor = 1 << 20;
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] struct Data { public uint Attr; public uint c1, c2, a1, a2, w1, w2; public uint SizeHigh, SizeLow, Tag, r1;
      [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string Name; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 14)] public string Short; }
    [StructLayout(LayoutKind.Sequential)] struct Info { public uint Attr, c1, c2, a1, a2, w1, w2, Serial, SizeHigh, SizeLow, Links, IndexHigh, IndexLow; }
    [DllImport("kernel32", CharSet = CharSet.Unicode, SetLastError = true)] static extern IntPtr FindFirstFileExW(string p, int level, out Data d, int search, IntPtr filter, int flags);
    [DllImport("kernel32", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool FindNextFileW(IntPtr h, out Data d);
    [DllImport("kernel32")] static extern bool FindClose(IntPtr h);
    [DllImport("kernel32", CharSet = CharSet.Unicode, SetLastError = true)] static extern SafeFileHandle CreateFileW(string p, uint access, uint share, IntPtr sec, uint mode, uint flags, IntPtr t);
    [DllImport("kernel32")] static extern bool GetFileInformationByHandle(SafeFileHandle h, out Info i);
    public Scan(string path, int keep) {
      this.keep = keep; path = System.IO.Path.GetFullPath(path); if (path.Length > 3) path = path.TrimEnd('\\');
      store = System.IO.Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "WinSxS");
      Root = new Folder { Name = path, Path = path }; todo.Push(Root);
      int n = Math.Max(2, Math.Min(8, Environment.ProcessorCount / 2)); int left = n;
      for (int i = 0; i < n; i++) { var t = new Thread(() => { try { Work(); } catch (Exception e) { Error = e.Message; stop = true; lock (todo) Monitor.PulseAll(todo); }
          if (Interlocked.Decrement(ref left) == 0) { try { Root.Close(); big.Sort((a, b) => b.Size.CompareTo(a.Size)); if (big.Count > keep) big.RemoveRange(keep, big.Count - keep); Biggest = big.ToArray(); } catch (Exception e) { Error = e.Message; } Done = true; } });
        t.IsBackground = true; t.Priority = ThreadPriority.BelowNormal; t.Start(); }
    }
    public void Stop() { stop = true; lock (todo) Monitor.PulseAll(todo); }
    void Work() {
      while (true) {
        Folder f;
        lock (todo) { while (todo.Count == 0) { if (busy == 0 || stop) { Monitor.PulseAll(todo); return; } idle++; Monitor.Wait(todo); idle--; } if (stop) return; f = todo.Pop(); busy++; }
        try { Read(f); } finally { lock (todo) { busy--; if (idle > 0 && busy == 0) Monitor.PulseAll(todo); } }
      }
    }
    void Read(Folder f) {
      string dir = f.Path.EndsWith("\\") ? f.Path : f.Path + "\\"; Data d;
      string raw = dir.StartsWith("\\\\") ? dir : "\\\\?\\" + dir;
      IntPtr h = FindFirstFileExW(raw + "*", 1, out d, 0, IntPtr.Zero, 2);
      if (h == new IntPtr(-1)) { int e = Marshal.GetLastWin32Error(); if (e == 5) { f.Denied = true; Interlocked.Increment(ref denied); } return; }
      bool shared = dir.StartsWith(store + "\\", StringComparison.OrdinalIgnoreCase); long n = 0, sum = 0; List<Folder> kids = null;
      try { do {
          if (stop) break;
          if ((d.Attr & 0x10) != 0) {
            // junctions and symbolic links lead somewhere counted already; other marks (cloud folders) are real folders
            if (d.Name == "." || d.Name == ".." || ((d.Attr & 0x400) != 0 && (d.Tag == 0xA0000003 || d.Tag == 0xA000000C))) continue;
            if (kids == null) kids = new List<Folder>(); kids.Add(new Folder { Name = d.Name, Path = dir + d.Name });
          } else {
            n++; long s = ((long)d.SizeHigh << 32) | d.SizeLow;
            if ((d.Attr & 0x441000) != 0) s = 0;   // only in the cloud
            else if (shared && s > 0 && Links(raw + d.Name) > 1) s = 0;   // the component store shares most files with the rest of Windows, where they are counted
            sum += s; if (s >= Interlocked.Read(ref floor)) Big(dir + d.Name, s, d);
          }
        } while (FindNextFileW(h, out d)); } finally { FindClose(h); }
      f.Own = sum; f.OwnFiles = n; Interlocked.Add(ref files, n); Interlocked.Add(ref bytes, sum);
      if (kids != null) { f.Kids = kids; lock (todo) { foreach (var k in kids) todo.Push(k); if (idle > 0) Monitor.PulseAll(todo); } }
    }
    static uint Links(string p) { using (var h = CreateFileW(p, 0, 7, IntPtr.Zero, 3, 0x200000, IntPtr.Zero)) { Info i; return !h.IsInvalid && GetFileInformationByHandle(h, out i) ? i.Links : 1; } }
    void Big(string p, long s, Data d) {
      lock (big) { big.Add(new BigFile { Path = p, Size = s, Changed = DateTime.FromFileTimeUtc(((long)d.w2 << 32) | d.w1).ToLocalTime() });
        if (big.Count >= keep * 4) { big.Sort((a, b) => b.Size.CompareTo(a.Size)); big.RemoveRange(keep, big.Count - keep); Interlocked.Exchange(ref floor, big[keep - 1].Size); } } }
  }
}
'@
    }
    New-Object Winshear.Scan $Path, $Biggest
}
