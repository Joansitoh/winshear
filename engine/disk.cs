// The disk part that needs speed or Windows calls. Compiled by disk.ps1 with the compiler of Windows PowerShell, so C# 5.
// What was learnt from others, and from whom: docs/research/disk.md. No code of theirs is here.
using System; using System.Collections.Generic; using System.IO; using System.Linq; using System.Runtime.InteropServices; using System.Security.Cryptography; using System.Threading; using Microsoft.Win32.SafeHandles;
namespace Winshear {

  static class Api {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] public struct Data { public uint Attr; public uint c1, c2, a1, a2, w1, w2; public uint SizeHigh, SizeLow, Tag, r1;
      [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string Name; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 14)] public string Short; }
    [StructLayout(LayoutKind.Sequential)] public struct Info { public uint Attr, c1, c2, a1, a2, w1, w2, Serial, SizeHigh, SizeLow, Links, IndexHigh, IndexLow; }
    [DllImport("kernel32", CharSet = CharSet.Unicode, SetLastError = true)] public static extern IntPtr FindFirstFileExW(string p, int level, out Data d, int search, IntPtr filter, int flags);
    [DllImport("kernel32", CharSet = CharSet.Unicode, SetLastError = true)] public static extern bool FindNextFileW(IntPtr h, out Data d);
    [DllImport("kernel32")] public static extern bool FindClose(IntPtr h);
    [DllImport("kernel32", CharSet = CharSet.Unicode, SetLastError = true)] public static extern SafeFileHandle CreateFileW(string p, uint access, uint share, IntPtr sec, uint mode, uint flags, IntPtr t);
    [DllImport("kernel32")] public static extern bool GetFileInformationByHandle(SafeFileHandle h, out Info i);
    [DllImport("kernel32", CharSet = CharSet.Unicode, SetLastError = true)] static extern uint GetCompressedFileSizeW(string p, out uint high);
    [DllImport("kernel32", SetLastError = true)] public static extern bool DeviceIoControl(SafeFileHandle h, uint code, byte[] i, int il, byte[] o, int ol, out int got, IntPtr ov);
    [DllImport("kernel32", SetLastError = true)] public static extern bool ReadFile(SafeFileHandle h, byte[] b, int n, out int got, ref NativeOverlapped o);
    [DllImport("kernel32", CharSet = CharSet.Unicode, SetLastError = true)] static extern uint GetFinalPathNameByHandleW(SafeFileHandle h, System.Text.StringBuilder s, uint n, uint flags);
    // where an open file or folder really is, links along the way followed
    public static string Final(SafeFileHandle h) { var s = new System.Text.StringBuilder(32768); uint n = GetFinalPathNameByHandleW(h, s, 32768, 0); return n == 0 || n >= 32768 ? "" : s.ToString(); }
    public static string Raw(string p) { return p.StartsWith("\\\\") ? p : "\\\\?\\" + p; }
    public static SafeFileHandle Open(string p, uint access, uint flags) { return CreateFileW(Raw(p), access, 7, IntPtr.Zero, 3, flags, IntPtr.Zero); }
    // what a file really takes, or -1
    public static long OnDisk(string p) { uint h; uint l = GetCompressedFileSizeW(Raw(p), out h); return l == 0xFFFFFFFF && Marshal.GetLastWin32Error() != 0 ? -1 : ((long)h << 32) | l; }
  }

  // ---------- where the space goes ----------

  public class Folder {
    public string Name; public string Path; public long Size; public long Files; public Folder[] Folders = none; public bool Denied;
    internal long Own, OwnFiles; internal List<Folder> Kids; static readonly Folder[] none = new Folder[0];
    internal void Close() {   // adds up from the leaves; a stack of our own, because folders can be nested deeper than a thread's stack
      var order = new List<Folder>(); var todo = new Stack<Folder>(); todo.Push(this);
      while (todo.Count > 0) { var f = todo.Pop(); order.Add(f); if (f.Kids != null) foreach (var k in f.Kids) todo.Push(k); }
      for (int i = order.Count - 1; i >= 0; i--) { var f = order[i]; f.Size = f.Own; f.Files = f.OwnFiles;
        if (f.Kids != null) { foreach (var k in f.Kids) { f.Size += k.Size; f.Files += k.Files; } f.Kids.Sort((a, b) => b.Size.CompareTo(a.Size)); f.Folders = f.Kids.ToArray(); f.Kids = null; } } }
  }
  // Size is what it takes on the disk; Length what it holds. They differ in compressed files and in those with holes.
  public class BigFile { public string Path; public long Size; public long Length; public DateTime Changed; }

  public class Scan {
    public Folder Root; public BigFile[] Biggest = new BigFile[0]; public BigFile[] Large = new BigFile[0]; public string Error; public volatile bool Done;
    public bool FromTable;   // read from the file table of the drive: every folder, what each file really takes, in seconds
    public long Files { get { return Interlocked.Read(ref files); } } public long Bytes { get { return Interlocked.Read(ref bytes); } } public long Denied { get { return Interlocked.Read(ref denied); } }
    public long Reserved;   // what Windows keeps free for its updates: it counts as used and is in no file
    long files, bytes, denied; int busy, idle; volatile bool stop; readonly string store; const long big = 1 << 20;
    readonly Stack<Folder> todo = new Stack<Folder>(); readonly List<BigFile> large = new List<BigFile>();
    public Scan(string path, int keep, bool table) {
      path = System.IO.Path.GetFullPath(path); if (path.Length > 3) path = path.TrimEnd('\\');
      store = System.IO.Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "WinSxS");
      Root = new Folder { Name = path, Path = path };
      Background(() => {
        try {
          if (table && path.Length == 3) { try { FromTable = new Table(this).Read(); } catch (Exception) { } }
          if (!FromTable && !stop) { Root = new Folder { Name = path, Path = path }; files = bytes = 0; large.Clear(); Walk(); }
          Root.Close(); large.Sort((a, b) => b.Size.CompareTo(a.Size)); Large = large.ToArray(); Biggest = large.Take(keep).ToArray();
        } catch (Exception e) { Error = e.Message; }
        Done = true;
      });
    }
    public void Stop() { stop = true; lock (todo) Monitor.PulseAll(todo); }
    internal static Thread Background(ThreadStart what) { var t = new Thread(what); t.IsBackground = true; t.Priority = ThreadPriority.BelowNormal; t.Start(); return t; }
    internal static void Together(int n, Action what) {   // the same work in several threads; the first error comes out
      Exception bad = null; var all = new List<Thread>();
      for (int i = 0; i < n; i++) all.Add(Background(() => { try { what(); } catch (Exception e) { bad = e; } }));
      foreach (var t in all) t.Join(); if (bad != null) throw new IOException(bad.Message, bad);
    }

    // -- folder by folder: works everywhere and without administrator rights

    void Walk() {
      todo.Push(Root);
      Together(Math.Max(2, Math.Min(8, Environment.ProcessorCount / 2)), () => { try { Work(); } catch { stop = true; lock (todo) Monitor.PulseAll(todo); throw; } });
    }
    void Work() {
      while (true) {
        Folder f;
        lock (todo) { while (todo.Count == 0) { if (busy == 0 || stop) { Monitor.PulseAll(todo); return; } idle++; Monitor.Wait(todo); idle--; } if (stop) return; f = todo.Pop(); busy++; }
        try { Read(f); } finally { lock (todo) { busy--; if (idle > 0 && busy == 0) Monitor.PulseAll(todo); } }
      }
    }
    void Read(Folder f) {
      string dir = f.Path.EndsWith("\\") ? f.Path : f.Path + "\\"; Api.Data d;
      IntPtr h = Api.FindFirstFileExW(Api.Raw(dir) + "*", 1, out d, 0, IntPtr.Zero, 2);
      if (h == new IntPtr(-1)) { int e = Marshal.GetLastWin32Error(); if (e == 5) { f.Denied = true; Interlocked.Increment(ref denied); } return; }
      bool shared = dir.StartsWith(store + "\\", StringComparison.OrdinalIgnoreCase); long n = 0, sum = 0; List<Folder> kids = null;
      try { do {
          if (stop) break;
          if ((d.Attr & 0x10) != 0) {
            // junctions and symbolic links lead somewhere counted already; other marks (cloud folders) are real folders
            if (d.Name == "." || d.Name == ".." || ((d.Attr & 0x400) != 0 && (d.Tag == 0xA0000003 || d.Tag == 0xA000000C))) continue;
            if (kids == null) kids = new List<Folder>(); kids.Add(new Folder { Name = d.Name, Path = dir + d.Name });
          } else {
            n++; long length = ((long)d.SizeHigh << 32) | d.SizeLow, s = length;
            if ((d.Attr & 0x441000) != 0) s = 0;   // only in the cloud
            else if (shared && s > 0 && Links(dir + d.Name) > 1) s = 0;   // the component store shares most files with the rest of Windows, where they are counted
            else if ((d.Attr & 0xA00) != 0) { s = Api.OnDisk(dir + d.Name); if (s < 0) s = length; }   // compressed by NTFS, or with holes
            sum += s; if (s >= big) lock (large) large.Add(new BigFile { Path = dir + d.Name, Size = s, Length = length, Changed = Time(((long)d.w2 << 32) | d.w1) });
          }
        } while (Api.FindNextFileW(h, out d)); } finally { Api.FindClose(h); }
      f.Own = sum; f.OwnFiles = n; Interlocked.Add(ref files, n); Interlocked.Add(ref bytes, sum);
      if (kids != null) { f.Kids = kids; lock (todo) { foreach (var k in kids) todo.Push(k); if (idle > 0) Monitor.PulseAll(todo); } }
    }
    static uint Links(string p) { using (var h = Api.Open(p, 0, 0x200000)) { Api.Info i; return !h.IsInvalid && Api.GetFileInformationByHandle(h, out i) ? i.Links : 1; } }
    static DateTime Time(long t) { try { return DateTime.FromFileTimeUtc(t).ToLocalTime(); } catch (ArgumentException) { return DateTime.MinValue; } }

    // -- from the master file table of NTFS: one pass over a few GB in order, instead of opening every folder. Needs administrator.

    class Table {
      class Link { public uint File, Parent; public string Name; }
      readonly Scan scan; int size, cluster; long total; readonly List<long[]> parts = new List<long[]>();   // place on the drive, first record, bytes
      long[] taken, length, when; uint[] parent; string[] name; byte[] kind; readonly List<Link> links = new List<Link>(); int next;
      public Table(Scan s) { scan = s; }
      static ushort U16(byte[] b, int o) { return (ushort)(b[o] | b[o + 1] << 8); }
      static uint U32(byte[] b, int o) { return BitConverter.ToUInt32(b, o); }
      static long I64(byte[] b, int o) { return BitConverter.ToInt64(b, o); }

      public bool Read() {
        string root = scan.Root.Path, volume = "\\\\.\\" + root.Substring(0, 2); int got;
        using (var h = Api.CreateFileW(volume, 0x80000080, 7, IntPtr.Zero, 3, 0, IntPtr.Zero)) {
          var info = new byte[128]; if (h.IsInvalid || !Api.DeviceIoControl(h, 0x90064, null, 0, info, info.Length, out got, IntPtr.Zero)) return false;   // no administrator, or not NTFS
          cluster = (int)U32(info, 44); scan.Reserved = Math.Max(0, I64(info, 32)) * cluster; size = (int)U32(info, 48); total = I64(info, 56);
          if (size < 512 || size % 512 != 0 || cluster < size || total <= 0 || total / size > 200000000) return false;
        }
        using (var h = Api.CreateFileW(volume + "\\$MFT", 0x80, 7, IntPtr.Zero, 3, 0x200000, IntPtr.Zero)) {
          var from = new byte[8]; var map = new byte[65536]; if (h.IsInvalid) return false;
          while (!Api.DeviceIoControl(h, 0x90073, from, 8, map, map.Length, out got, IntPtr.Zero)) { if (Marshal.GetLastWin32Error() != 234 || map.Length > 1 << 26) return false; map = new byte[map.Length * 2]; }
          long at = I64(map, 8) * cluster; int n = (int)U32(map, 0);
          for (int i = 0; i < n && at < total; i++) {
            long end = Math.Min(total, I64(map, 16 + i * 16) * cluster), place = I64(map, 24 + i * 16) * cluster; if (place < 0) return false;
            while (at < end) { long n1 = Math.Min(1 << 22, end - at); parts.Add(new[] { place, at / size, n1 }); at += n1; place += n1; }
          }
        }
        long count = total / size; taken = new long[count]; length = new long[count]; when = new long[count]; parent = new uint[count]; name = new string[count]; kind = new byte[count];
        Together(Math.Max(2, Math.Min(6, Environment.ProcessorCount / 2)), () => {
          using (var h = Api.CreateFileW(volume, 0x80000000, 7, IntPtr.Zero, 3, 0, IntPtr.Zero)) {
            if (h.IsInvalid) throw new EndOfStreamException(); var b = new byte[1 << 22];
            for (int i; !scan.stop && (i = Interlocked.Increment(ref next) - 1) < parts.Count; ) {
              var p = parts[i]; int g, n = (int)((p[2] + 4095) / 4096 * 4096); var o = new NativeOverlapped { OffsetLow = (int)p[0], OffsetHigh = (int)(p[0] >> 32) };
              if (!Api.ReadFile(h, b, n, out g, ref o) || g < p[2]) throw new EndOfStreamException()   /* folder by folder, then */;
              long f = 0, s = 0; for (int r = 0; r + size <= p[2]; r += size) Record(b, r, p[1] + r / size, ref f, ref s);
              Interlocked.Add(ref scan.files, f); Interlocked.Add(ref scan.bytes, s);
            }
          }
        });
        if (scan.stop) { scan.files = scan.bytes = 0; return true; }   // half a table gives no true paths
        return Build();
      }
      void Record(byte[] b, int r, long self, ref long files, ref long bytes) {
        if (U32(b, r) != 0x454C4946 || (b[r + 22] & 1) == 0 || self >= kind.Length) return;   // FILE, in use
        // the last two bytes of each sector are kept apart, to notice a record written halfway
        int fix = r + U16(b, r + 4), n = U16(b, r + 6); if (n != size / 512 + 1 || fix + n * 2 > r + size) return;
        for (int i = 1; i < n; i++) { int e = r + i * 512 - 2; if (b[e] != b[fix] || b[e + 1] != b[fix + 1]) return; b[e] = b[fix + i * 2]; b[e + 1] = b[fix + i * 2 + 1]; }
        long main = I64(b, r + 32) & 0xFFFFFFFFFFFF; bool extra = main != 0; if (!extra) main = self; if (main >= kind.Length) return;
        bool dir = (b[r + 22] & 2) != 0; long sum = 0; int names = 0, first = 0; bool keep = dir || extra;
        for (int a = r + U16(b, r + 20); a + 24 <= r + size; ) {
          uint type = U32(b, a), len = U32(b, a + 4); if (type == 0xFFFFFFFF || len < 24 || a + len > r + size) break;
          int v = a + U16(b, a + 20); bool outside = b[a + 8] != 0;
          if (outside) {
            if (I64(b, a + 16) == 0) {   // of a stream in several pieces only the first carries the sizes
              // Every stream counts: a file compressed the CompactOS way has its data in one of its own and nothing in the usual one
              sum += (U16(b, a + 12) & 0x8001) != 0 && U16(b, a + 32) >= 72 ? I64(b, a + 64) : I64(b, a + 40);
              if (type == 0x80 && b[a + 9] == 0) { length[main] = I64(b, a + 48); if (I64(b, a + 48) >= big) keep = true; }
            }
          } else if (type == 0x10) when[main] = I64(b, v + 8);
          else if (type == 0x20) keep = true;   // more of it in other records
          else if (type == 0x30 && b[v + 65] != 2) {   // 2: the short name of old programs
            uint p = (uint)(I64(b, v) & 0xFFFFFFFF);
            if (names++ == 0 && !extra) { parent[main] = p; first = v; } else lock (links) links.Add(new Link { File = (uint)main, Parent = p, Name = Text(b, v) });
          }
          a += (int)len;
        }
        if (main == 8) sum = 0;   // the list of bad clusters says it is as large as the drive
        Interlocked.Add(ref taken[main], sum); bytes += sum; if (extra) return;
        if (first > 0 && (keep || sum >= big)) name[self] = Text(b, first);   // the names of small files are not needed
        kind[self] = (byte)(dir ? 2 : 1); if (!dir) files++;
      }
      static string Text(byte[] b, int v) { return System.Text.Encoding.Unicode.GetString(b, v + 66, b[v + 64] * 2); }
      bool Build() {
        if (kind.Length < 6 || kind[5] != 2) return false;
        var dirs = new Folder[kind.Length]; dirs[5] = scan.Root;
        for (int i = 0; i < kind.Length; i++) if (kind[i] == 2 && i != 5) dirs[i] = new Folder { Own = taken[i] };
        foreach (var l in links) if (kind[l.File] != 0 && parent[l.File] == 0) { parent[l.File] = l.Parent; name[l.File] = l.Name; }   // named only in another record
        for (int i = 0; i < kind.Length; i++) if (kind[i] == 2 && i != 5) { var up = Up(dirs, parent[i]); dirs[i].Name = name[i] ?? "?"; if (up.Kids == null) up.Kids = new List<Folder>(); up.Kids.Add(dirs[i]); }
        scan.Root.Own += taken[5]; var inStore = new HashSet<Folder>(); var todo = new Stack<Folder>(); todo.Push(scan.Root);
        while (todo.Count > 0) { var f = todo.Pop(); if (f.Kids == null) continue; string dir = f.Path.EndsWith("\\") ? f.Path : f.Path + "\\"; bool s = inStore.Contains(f);
          foreach (var k in f.Kids) { k.Path = dir + k.Name; if (s || k.Path.Equals(scan.store, StringComparison.OrdinalIgnoreCase)) inStore.Add(k); todo.Push(k); } }
        // a file with several names is counted once, and outside the component store when it has a name outside
        foreach (var l in links) if (kind[l.File] == 1 && inStore.Contains(Up(dirs, parent[l.File])) && !inStore.Contains(Up(dirs, l.Parent))) { parent[l.File] = l.Parent; name[l.File] = l.Name; }
        for (int i = 0; i < kind.Length; i++) {
          if (kind[i] != 1) continue; var f = Up(dirs, parent[i]); f.Own += taken[i]; f.OwnFiles++;
          if (taken[i] >= big && f.Path != null) scan.large.Add(new BigFile { Path = (f.Path.EndsWith("\\") ? f.Path : f.Path + "\\") + (name[i] ?? "?"), Size = taken[i], Length = length[i], Changed = Time(when[i]) });
        }
        return true;
      }
      static Folder Up(Folder[] dirs, uint p) { return p < dirs.Length && dirs[p] != null ? dirs[p] : dirs[5]; }
    }
  }

  // ---------- what is left over ----------

  // Name: how the folder is called (or At: where it is inside a person's folder). Beside / Inside: any of these next to it / in it proves what it is; "a+b" asks for both.
  // Inside installed programs the same names are parts of them, so rules by name do not look there unless Program says so.
  public class Rule { public string Id; public bool Program; public string[] Name = new string[0], At = new string[0], Beside = new string[0], Inside = new string[0]; }
  public class Leftover { public string Rule; public Folder Folder; public DateTime Used; }
  public static class Leftovers {
    public static Leftover[] Find(Folder root, Rule[] rules, long least) {
      var by = new Dictionary<string, List<Rule>>(StringComparer.OrdinalIgnoreCase); var at = new List<KeyValuePair<string[], Rule>>();
      foreach (var r in rules) { foreach (var n in r.Name) { if (!by.ContainsKey(n)) by[n] = new List<Rule>(); by[n].Add(r); } foreach (var p in r.At) at.Add(new KeyValuePair<string[], Rule>(p.Split('\\'), r)); }
      var found = new List<Leftover>(); var todo = new Stack<Folder>(); todo.Push(root);
      while (todo.Count > 0) {
        var f = todo.Pop();
        foreach (var k in f.Folders) {   // the largest first
          if (k.Size < least) break; if (Guard.Theirs(k.Path)) continue;
          Rule hit = null; List<Rule> named; var steps = k.Path.Split('\\');
          if (steps.Length > 3 && steps[1].Equals("Users", StringComparison.OrdinalIgnoreCase)) foreach (var a in at) if (Same(a.Key, steps, 3)) { hit = a.Value; break; }
          if (hit == null && by.TryGetValue(k.Name, out named)) hit = named.FirstOrDefault(r => (r.Program || !Guard.Program(f.Path)) && (r.Beside.Length == 0 || r.Beside.Any(m => Has(f.Path, m))) && (r.Inside.Length == 0 || r.Inside.Any(m => Has(k.Path, m))));
          if (hit == null) todo.Push(k); else if (!Link(k.Path)) found.Add(new Leftover { Rule = hit.Id, Folder = k, Used = Last(hit.Name.Length > 0 ? f.Path : k.Path) });
        }
      }
      return found.OrderByDescending(x => x.Folder.Size).ToArray();
    }
    static bool Same(string[] want, string[] have, int from) { if (have.Length - from != want.Length) return false; for (int i = 0; i < want.Length; i++) if (want[i] != "*" && !want[i].Equals(have[from + i], StringComparison.OrdinalIgnoreCase)) return false; return true; }
    static bool Has(string dir, string marks) { try { return marks.Split('+').All(m => m.Contains("*") ? Directory.EnumerateFiles(dir, m).Any() : File.Exists(Path.Combine(dir, m)) || Directory.Exists(Path.Combine(dir, m))); } catch (Exception) { return false; } }
    static bool Link(string p) { try { return (File.GetAttributes(p) & FileAttributes.ReparsePoint) != 0; } catch (Exception) { return true; } }
    // when somebody last touched the project, or the cache: the newest thing right inside it
    static DateTime Last(string p) { try { return new DirectoryInfo(p).EnumerateFileSystemInfos().Select(i => i.LastWriteTime).DefaultIfEmpty().Max(); } catch (Exception) { return DateTime.MinValue; } }
  }

  // ---------- the same file twice ----------

  public class TwinGroup { public BigFile[] Files; public long Length; public long Spare { get { return Files.Skip(1).Sum(f => f.Size); } } }
  public class Twins {
    public TwinGroup[] Groups = new TwinGroup[0]; public string Error; public volatile bool Done; public long Total; volatile bool stop; long read; public long Read { get { return Interlocked.Read(ref read); } }
    const int edge = 65536;
    // Same length, then the same beginning and end, then every byte (SHA-256). Files that differ are nearly always told apart without reading them whole.
    readonly HashSet<string> skip; readonly Dictionary<string, bool> programs = new Dictionary<string, bool>(StringComparer.OrdinalIgnoreCase);
    static readonly HashSet<string> parts = new HashSet<string>(StringComparer.OrdinalIgnoreCase) { ".dll", ".sys", ".ocx", ".node", ".pyd" };
    // Of a program kept in any folder (portable ones, games): something to run next to it or further up. Not looked for in a drive or in Downloads, Desktop and the like, where people drop anything.
    bool OfProgram(string file) {
      if (parts.Contains(System.IO.Path.GetExtension(file))) return true;
      for (string d = System.IO.Path.GetDirectoryName(file); d != null; d = System.IO.Path.GetDirectoryName(d)) {
        if (skip.Contains(d)) return true; var s = d.TrimEnd('\\').Split('\\'); if (s.Length < 2 || (s.Length < 5 && s[1].Equals("Users", StringComparison.OrdinalIgnoreCase))) continue;
        bool yes; if (!programs.TryGetValue(d, out yes)) { try { yes = Directory.EnumerateFiles(d, "*.exe").Any(); } catch (Exception) { yes = true; } programs[d] = yes; } if (yes) return true;
      }
      return false;
    }
    // Still there, still two files, and still equal: asked again right before one of them goes
    public static bool Same(string a, string b) {
      try {
        using (var x = Api.Open(a, 0x80000000, 0x08000000)) using (var y = Api.Open(b, 0x80000000, 0x08000000)) {
          Api.Info i, j; if (x.IsInvalid || y.IsInvalid || !Api.GetFileInformationByHandle(x, out i) || !Api.GetFileInformationByHandle(y, out j)) return false;
          if ((i.Serial == j.Serial && i.IndexHigh == j.IndexHigh && i.IndexLow == j.IndexLow) || i.SizeHigh != j.SizeHigh || i.SizeLow != j.SizeLow) return false;
          using (var p = new FileStream(x, FileAccess.Read, 1)) using (var q = new FileStream(y, FileAccess.Read, 1)) using (var s = SHA256.Create()) using (var t = SHA256.Create()) return s.ComputeHash(p).SequenceEqual(t.ComputeHash(q));
        }
      } catch (Exception) { return false; }
    }
    public Twins(BigFile[] files, string[] leftovers, int threads) {
      skip = new HashSet<string>(leftovers, StringComparer.OrdinalIgnoreCase);
      Scan.Background(() => {
        try {
          var some = files.Where(f => f.Length >= 1 << 20 && !Guard.Theirs(f.Path) && !Guard.Program(f.Path)).GroupBy(f => f.Length).Where(g => g.Count() > 1).SelectMany(g => g).Where(f => !stop && !OfProgram(f.Path)).ToList();
          Total = some.Count * 2L * edge; var close = Sort(some, threads, false); Total += close.Sum(g => g.Sum(f => f.Length));
          Groups = Sort(close.SelectMany(g => g).ToList(), threads, true).Select(g => new TwinGroup { Length = g[0].Length, Files = g.OrderBy(f => f.Changed).ThenBy(f => f.Path.Length).ToArray() }).OrderByDescending(g => g.Spare).ToArray();
        } catch (Exception e) { Error = e.Message; }
        Done = true;
      });
    }
    public void Stop() { stop = true; }
    List<List<BigFile>> Sort(List<BigFile> files, int threads, bool whole) {
      var by = new Dictionary<string, List<BigFile>>(); int next = 0; var seen = new HashSet<string>();
      Scan.Together(threads, () => {
        var b = new byte[1 << 20];
        for (int i; !stop && (i = Interlocked.Increment(ref next) - 1) < files.Count; ) {
          string id, key = Key(files[i], b, whole, out id); if (key == null) continue;
          lock (by) { if (!seen.Add(id)) continue; /* another name of one file */ List<BigFile> l; if (!by.TryGetValue(key, out l)) by[key] = l = new List<BigFile>(); l.Add(files[i]); }
        }
      });
      return by.Values.Where(l => l.Count > 1).ToList();
    }
    string Key(BigFile f, byte[] b, bool whole, out string id) {
      id = null;
      try {
        if (((int)File.GetAttributes(Api.Raw(f.Path)) & 0x441400) != 0) return null;   // reading a file that is only in the cloud would download it
        using (var h = Api.Open(f.Path, 0x80000000, whole ? 0x08000000u : 0)) {
          Api.Info i; if (h.IsInvalid || !Api.GetFileInformationByHandle(h, out i)) return null; id = i.Serial + "/" + i.IndexHigh + "/" + i.IndexLow;
          using (var s = new FileStream(h, FileAccess.Read, 1)) using (var sha = SHA256.Create()) {
            if (s.Length != f.Length) return null; long at = 0;
            while (at < f.Length) {
              if (stop) return null; if (!whole && at == edge) { at = f.Length - edge; s.Position = at; }
              int n = s.Read(b, 0, whole ? b.Length : (int)Math.Min(edge, f.Length - at)); if (n <= 0) return null; if (!whole && at < edge && at + n > edge) return null;
              sha.TransformBlock(b, 0, n, null, 0); at += n; Interlocked.Add(ref read, n);
            }
            sha.TransformFinalBlock(b, 0, 0); return f.Length + "/" + BitConverter.ToString(sha.Hash);
          }
        }
      } catch (Exception) { return null; }
    }
  }

  // ---------- compressing a folder the way Windows compresses itself (CompactOS) ----------

  // Programs read the files as always; whatever writes to one leaves it uncompressed again. Works on NTFS.
  public class Press {
    public long Files, Length, Now, After, Failed, Moved; public int Already, Worth; public bool Stream, Changing; public string Error; public volatile bool Done; volatile bool stop;
    readonly List<KeyValuePair<string, long>> worth = new List<KeyValuePair<string, long>>(); readonly List<KeyValuePair<string, long>> pressed = new List<KeyValuePair<string, long>>(); readonly string path; string real;
    public long Todo { get { return (Changing ? worth : pressed).Sum(f => f.Value); } }
    [StructLayout(LayoutKind.Sequential)] struct How { public uint Algorithm, Flags; }
    [DllImport("wofutil")] static extern int WofSetFileDataLocation(SafeFileHandle h, uint provider, ref How how, uint size);
    [DllImport("ntdll")] static extern int RtlGetCompressionWorkSpaceSize(ushort f, out int size, out int other);
    [DllImport("ntdll")] static extern int RtlCompressBuffer(ushort f, byte[] i, int il, byte[] o, int ol, int chunk, out int got, byte[] work);
    const int block = 8192; const uint xpress8k = 2; const ushort xpress = 4;   // XPRESS in blocks of 8 KB: fast to read. LZX saves more and costs processor on every read
    // written to all the time, so it would not last
    static readonly HashSet<string> alive = new HashSet<string>(StringComparer.OrdinalIgnoreCase) { ".vhd", ".vhdx", ".avhdx", ".vmdk", ".vdi", ".qcow2", ".mdf", ".ldf", ".pst", ".ost", ".db", ".sqlite", ".log" };

    public Press(string folder) {   // looks and estimates; changes nothing
      path = folder; Scan.Background(() => { try { Look(); } catch (Exception e) { Error = e.Message; } Done = true; });
    }
    public void Stop() { stop = true; }
    void Look() {
      string windows; using (var h = Api.Open(path, 0x80, 0x02000000)) real = Api.Final(h).TrimEnd('\\') + "\\"; using (var h = Api.Open(Environment.GetFolderPath(Environment.SpecialFolder.Windows), 0x80, 0x02000000)) windows = Api.Final(h).TrimEnd('\\') + "\\";
      if (real.Length < 8 || real.StartsWith(windows, StringComparison.OrdinalIgnoreCase) || windows.StartsWith(real, StringComparison.OrdinalIgnoreCase)) throw new IOException("This folder cannot be compressed: windows");
      var all = new List<FileInfo>(); var todo = new Stack<string>(); todo.Push(path);
      while (todo.Count > 0 && !stop) {
        try { foreach (var i in new DirectoryInfo(todo.Pop()).EnumerateFileSystemInfos()) { if ((i.Attributes & FileAttributes.ReparsePoint) != 0) continue; var f = i as FileInfo; if (f == null) todo.Push(i.FullName); else all.Add(f); } } catch (Exception) { }
      }
      int next = 0; Files = all.Count;
      Scan.Together(Workers(), () => {
        int size, other; RtlGetCompressionWorkSpaceSize(xpress, out size, out other); var work = new byte[size]; var i8 = new byte[block]; var o8 = new byte[block * 2];
        for (int i; !stop && (i = Interlocked.Increment(ref next) - 1) < all.Count; ) {
          var f = all[i]; long length = f.Length, now = Api.OnDisk(f.FullName); if (now < 0) now = length; long after = now;
          bool tight = now < length && (f.Attributes & (FileAttributes.Compressed | FileAttributes.SparseFile)) == 0;
          if (!tight && length > 4096 && ((int)f.Attributes & 0x445B00) == 0 && !alive.Contains(f.Extension)) { after = Guess(f.FullName, length, i8, o8, work); if (after > length * 0.95) after = now; }
          lock (all) {
            Length += length; Now += now; After += after; if (f.Name.Equals("dstorage.dll", StringComparison.OrdinalIgnoreCase)) Stream = true;
            if (tight) { Already++; pressed.Add(new KeyValuePair<string, long>(f.FullName, length)); } else if (after < now) { Worth++; worth.Add(new KeyValuePair<string, long>(f.FullName, length)); }
          }
        }
      });
    }
    static int Workers() { return Math.Max(2, Math.Min(8, Environment.ProcessorCount / 2)); }
    // Compresses a sample of blocks with the very method Windows will use
    static long Guess(string p, long length, byte[] i8, byte[] o8, byte[] work) {
      try {
        using (var s = new FileStream(p, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete, block)) {
          long blocks = (length + block - 1) / block, step = Math.Max(1, blocks / 32), read = 0, made = 0;
          for (long b = 0; b < blocks; b += step) { s.Position = b * block; int n = s.Read(i8, 0, block); if (n <= 0) break; int got; if (RtlCompressBuffer(xpress, i8, n, o8, o8.Length, 4096, out got, work) != 0 || got > n) got = n; read += n; made += got; }
          return read == 0 ? length : ((long)((double)made / read * length) + blocks * 4 + 4095) / 4096 * 4096;
        }
      } catch (Exception) { return length; }
    }
    public void Go(bool undo) {
      if (!Done || Error != null) throw new InvalidOperationException();
      Done = false; Changing = !undo; Moved = Failed = 0; stop = false; var list = undo ? pressed : worth; int next = 0;
      Scan.Background(() => {
        try {
          long room = new DriveInfo(Path.GetPathRoot(path)).AvailableFreeSpace, need = undo ? Length - Now + (1L << 30) : (list.Count == 0 ? 0 : list.Max(f => f.Value)) + (1L << 30);
          if (room < need) throw new IOException("There is not enough free space on the drive");
          Scan.Together(Workers(), () => { for (int i; !stop && (i = Interlocked.Increment(ref next) - 1) < list.Count; ) { if (!One(list[i].Key, undo)) Interlocked.Increment(ref Failed); Interlocked.Add(ref Moved, list[i].Value); } });
        } catch (Exception e) { Error = e.Message; }
        Done = true;
      });
    }
    bool One(string p, bool undo) {
      using (var h = Api.CreateFileW(Api.Raw(p), 0x80000000 | 0x100, 7, IntPtr.Zero, 3, 0x200000, IntPtr.Zero)) {   // the file itself, never where a link leads
        if (h.IsInvalid || !Api.Final(h).StartsWith(real, StringComparison.OrdinalIgnoreCase)) return false; int got;   // a folder on the way may have become a link since we looked
        if (undo) return Api.DeviceIoControl(h, 0x90314, null, 0, null, 0, out got, IntPtr.Zero) || Marshal.GetLastWin32Error() == 342;   // 342: it was not compressed
        var how = new How { Algorithm = xpress8k }; int r = WofSetFileDataLocation(h, 2, ref how, 8); return r >= 0 || r == unchecked((int)0x80070158);   // it would not gain anything
      }
    }
  }

  // ---------- to the recycle bin ----------

  public static class Guard {
    static readonly HashSet<string> windows = new HashSet<string>(StringComparer.OrdinalIgnoreCase) { "Windows", "Windows.old", "$Recycle.Bin", "System Volume Information", "Recovery", "$WinREAgent", "Config.Msi", "Program Files", "Program Files (x86)", "ProgramData", "WindowsApps" };
    static readonly HashSet<string> tools = new HashSet<string>(StringComparer.OrdinalIgnoreCase) { "AppData", "node_modules", "steamapps", "SteamLibrary", "Epic Games", "XboxGames", "Riot Games" };
    // Windows' own and the folders of installed programs: what goes there is decided by an uninstaller, not by us
    public static bool Theirs(string p) { var s = p.Split('\\'); return s.Length < 2 || s[1] == "" || windows.Contains(s[1]); }
    // Two equal files of a program are both needed
    public static bool Program(string p) { return p.Split('\\').Any(s => tools.Contains(s) || (s.Length > 1 && s[0] == '.')); }
  }
  // Windows' own move to the bin, with its own progress. The older SHFileOperation deletes for good, without a word, when the bin is turned off (seen 2026-12-25),
  // whatever its documentation says of FOF_WANTNUKEWARNING. This one tells before each thing whether it goes to the bin, and what would not is left alone.
  [ComImport, Guid("43826D1E-E718-42EE-BC55-A1E261C37BFE"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)] public interface IShellItem { }
  [ComImport, Guid("04B0F1A7-9490-44BC-96E1-4296A31252E2"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)] public interface ISink {
    [PreserveSig] int Start(); [PreserveSig] int Finish(int hr);
    [PreserveSig] int PreRename(uint f, IntPtr i, IntPtr n); [PreserveSig] int PostRename(uint f, IntPtr i, IntPtr n, int hr, IntPtr made);
    [PreserveSig] int PreMove(uint f, IntPtr i, IntPtr to, IntPtr n); [PreserveSig] int PostMove(uint f, IntPtr i, IntPtr to, IntPtr n, int hr, IntPtr made);
    [PreserveSig] int PreCopy(uint f, IntPtr i, IntPtr to, IntPtr n); [PreserveSig] int PostCopy(uint f, IntPtr i, IntPtr to, IntPtr n, int hr, IntPtr made);
    [PreserveSig] int PreDelete(uint f, IntPtr i); [PreserveSig] int PostDelete(uint f, IntPtr i, int hr, IntPtr made);
    [PreserveSig] int PreNew(uint f, IntPtr to, IntPtr n); [PreserveSig] int PostNew(uint f, IntPtr to, IntPtr n, IntPtr template, uint attributes, int hr, IntPtr made);
    [PreserveSig] int Progress(uint total, uint done); [PreserveSig] int ResetTimer(); [PreserveSig] int PauseTimer(); [PreserveSig] int ResumeTimer();
  }
  [ComImport, Guid("947AAB5F-0A5C-4C13-B4D6-4BF7836FC9F8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)] public interface IFileOperation {
    uint Advise(ISink sink); void Unadvise(uint cookie); void SetOperationFlags(uint flags);
    void A(); void B(); void C(); void D(); void E(); void F(); void G(); void H(); void I(); void J(); void K(); void L();   // not used here: message, dialog, properties, owner, apply (2), rename (2), move (2), copy (2)
    void DeleteItem(IShellItem item, ISink sink); void M(); void N();
    [PreserveSig] int PerformOperations(); [return: MarshalAs(UnmanagedType.Bool)] bool GetAnyOperationsAborted();
  }
  public class Watch : ISink {
    public bool Refused;
    public int PreDelete(uint f, IntPtr i) { if ((f & 0x80) != 0) return 0; Refused = true; return unchecked((int)0x80004004); }   // TSF_DELETE_RECYCLE_IF_POSSIBLE is missing: it would be gone for good
    public int Start() { return 0; } public int Finish(int hr) { return 0; } public int PreRename(uint f, IntPtr i, IntPtr n) { return 0; } public int PostRename(uint f, IntPtr i, IntPtr n, int hr, IntPtr m) { return 0; }
    public int PreMove(uint f, IntPtr i, IntPtr t, IntPtr n) { return 0; } public int PostMove(uint f, IntPtr i, IntPtr t, IntPtr n, int hr, IntPtr m) { return 0; }
    public int PreCopy(uint f, IntPtr i, IntPtr t, IntPtr n) { return 0; } public int PostCopy(uint f, IntPtr i, IntPtr t, IntPtr n, int hr, IntPtr m) { return 0; }
    public int PostDelete(uint f, IntPtr i, int hr, IntPtr m) { return 0; } public int PreNew(uint f, IntPtr t, IntPtr n) { return 0; } public int PostNew(uint f, IntPtr t, IntPtr n, IntPtr x, uint a, int hr, IntPtr m) { return 0; }
    public int Progress(uint t, uint d) { return 0; } public int ResetTimer() { return 0; } public int PauseTimer() { return 0; } public int ResumeTimer() { return 0; }
  }
  public static class Bin {
    [DllImport("shell32", CharSet = CharSet.Unicode, PreserveSig = false)] static extern void SHCreateItemFromParsingName(string path, IntPtr context, [In] ref Guid id, [MarshalAs(UnmanagedType.Interface)] out IShellItem item);
    // How many were left because the bin would not have kept them
    public static int Send(string[] paths) { int left = 0; Exception e = null;
      // the shell wants a thread of this kind; the caller's may not be
      var t = new Thread(() => { try { foreach (var p in paths) {   // one by one, so that one that cannot go does not stop the others
          var id = typeof(IShellItem).GUID; IShellItem item; try { SHCreateItemFromParsingName(p, IntPtr.Zero, ref id, out item); } catch (Exception) { continue; }
          var o = (IFileOperation)Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("3AD05575-8857-4850-9277-11B85BDB8E09"))); var w = new Watch();
          o.SetOperationFlags(0x84050); o.DeleteItem(item, w); o.PerformOperations();   // to the bin, no question for each, ask before losing anything
          if (w.Refused) left++; else if (o.GetAnyOperationsAborted()) break;   // the person pressed cancel
        } } catch (Exception x) { e = x; } }); t.SetApartmentState(ApartmentState.STA); t.Start(); t.Join(); if (e != null) throw e; return left; }
  }

  // ---------- health, asked to the disk itself ----------

  // Questions any program may ask, so no administrator is needed. NVMe: its health log. SATA: the statistics log of the ATA standard, on disks that keep it.
  public class Health {
    public bool Known; public int Warning, Spare = -1, SpareLeast, Used = -1, Temperature; public long Hours, Written, Errors = -1, Moved = -1;
    static byte[] Ask(SafeFileHandle h, int property, int protocol, int type, int value, int sub) {
      var b = new byte[560]; int got; int[] q = { property, 0, protocol, type, value, sub, 40, 512 }; Buffer.BlockCopy(q, 0, b, 0, 32);
      if (!Api.DeviceIoControl(h, 0x2D1400, b, b.Length, b, b.Length, out got, IntPtr.Zero) || got < 560) return null; var r = new byte[512]; Array.Copy(b, 48, r, 0, 512); return r;
    }
    static long Value(byte[] page, int at, long none) { return page != null && (page[at + 7] & 0xC0) == 0xC0 ? BitConverter.ToInt64(page, at) & 0xFFFFFFFFFFFF : none; }   // supported and valid
    static byte[] Page(SafeFileHandle h, int n) { var p = Ask(h, 50, 2, 2, 4, n); return p != null && p[2] == n && p[0] != 0 ? p : null; }
    public static Health Read(int disk) {
      var r = new Health();
      using (var h = Api.CreateFileW("\\\\.\\PhysicalDrive" + disk, 0, 3, IntPtr.Zero, 3, 0, IntPtr.Zero)) {
        if (h.IsInvalid) return r;
        var n = Ask(h, 49, 3, 2, 2, 0) ?? Ask(h, 50, 3, 2, 2, 0);
        if (n != null && (n[1] | n[2]) != 0) {   // a virtual disk may answer all zeros
          r.Known = true; r.Warning = n[0]; r.Temperature = BitConverter.ToUInt16(n, 1) - 273; r.Spare = n[3]; r.SpareLeast = n[4]; r.Used = n[5];
          r.Written = BitConverter.ToInt64(n, 48) * 512000; r.Hours = BitConverter.ToInt64(n, 128); r.Errors = BitConverter.ToInt64(n, 160);
        } else if (Page(h, 0) != null) {
          byte[] a = Page(h, 1), m = Page(h, 3), e = Page(h, 4), s = Page(h, 7); r.Known = true;
          r.Hours = Value(a, 16, 0) & 0xFFFFFFFF; r.Written = Value(a, 24, 0) * 512; r.Moved = Value(m, 32, -1); r.Errors = Value(e, 8, -1); long u = Value(s, 8, -1); r.Used = u < 0 ? -1 : (int)(u & 255);
        }
        if (r.Temperature == 0) { var q = new byte[12]; q[0] = 52; var t = new byte[256]; int got; if (Api.DeviceIoControl(h, 0x2D1400, q, 12, t, 256, out got, IntPtr.Zero) && got >= 32 && BitConverter.ToUInt16(t, 12) > 0) r.Temperature = BitConverter.ToInt16(t, 26); }
        if (r.Temperature < 0 || r.Temperature > 150) r.Temperature = 0;
      }
      return r;
    }
    // hard disks: moving the heads between several files is slower than one at a time
    public static bool Seeks(string letter) {
      using (var h = Api.CreateFileW("\\\\.\\" + letter + ":", 0, 3, IntPtr.Zero, 3, 0, IntPtr.Zero)) { var q = new byte[12]; q[0] = 7; var o = new byte[12]; int got; return !h.IsInvalid && Api.DeviceIoControl(h, 0x2D1400, q, 12, o, 12, out got, IntPtr.Zero) && o[8] != 0; }
    }
  }
}
