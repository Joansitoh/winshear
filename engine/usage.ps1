# What uses memory and processor, by program, and what starts with Windows, and what holds games back. Loaded by winshear.psm1. Only reads.

$script:Titles = @{}

function Get-FileInfo([string]$path) {
    if (-not $script:Titles.ContainsKey($path)) { $script:Titles[$path] = try { $i = [Diagnostics.FileVersionInfo]::GetVersionInfo($path); @(([string]$i.FileDescription).Trim(), [string]$i.CompanyName) } catch { @('', '') } }
    $script:Titles[$path]
}
function Get-FileTitle([string]$path, [string]$else) {
    # what the program calls itself, or its file name
    $t = if ($path) { (Get-FileInfo $path)[0] }; if ($t) { $t } else { $else }
}

function Get-CommandFile([string]$command) {
    # the program inside a command line: "C:\a b\c.exe" /x  or  C:\a b\c.exe /x
    $c = [Environment]::ExpandEnvironmentVariables($command)
    if ($c -match '^\s*"([^"]+)"' -or $c -match '(?i)^\s*(.+?\.(?:exe|bat|cmd|com|vbs|js))(\s|$)') { $Matches[1] }
}

function Test-WindowsFile([string]$path, [string]$name) {
    if (-not $path) { return $name -notlike '*.exe' }   # the kernel's own
    if ($path -like "$env:SystemRoot\*") { return (Get-FileInfo $path)[1] -match '^(Microsoft|$)' }   # drivers put their programs there too
    $path -like "$env:ProgramFiles\Windows Defender*" -or $path -like "$env:ProgramData\Microsoft\Windows Defender\*" -or $path -like "$env:ProgramFiles\WindowsApps\MicrosoftWindows.*"
}

function Get-StartupItem {
    # What Windows starts when this person signs in: registry, Startup folders and Store apps. On says whether Task Manager lets it.
    $sid = (Get-WinshearContext).UserSid; $cv = 'Software\Microsoft\Windows\CurrentVersion'
    $lm = [Microsoft.Win32.Registry]::LocalMachine; $us = [Microsoft.Win32.Registry]::Users
    $on = { param($hive, $base, $kind, $name) $k = $hive.OpenSubKey("$base$cv\Explorer\StartupApproved\$kind"); if (-not $k) { return $true }; try { $v = $k.GetValue($name); -not ($v -is [byte[]] -and $v.Count -and ($v[0] -band 1)) } finally { $k.Close() } }
    foreach ($r in @($lm, '', "$cv\Run", 'Run'), @($lm, '', 'Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run', 'Run32'), @($us, "$sid\", "$sid\$cv\Run", 'Run')) {
        $k = $r[0].OpenSubKey($r[2]); if (-not $k) { continue }
        foreach ($n in $k.GetValueNames()) {
            $file = Get-CommandFile ([string]$k.GetValue($n))
            # what runs somebody's script is not "part of Windows", and its own name says nothing
            if ($file -and [IO.Path]::GetFileName($file) -match '^(powershell|pwsh|cmd|wscript|cscript|mshta|rundll32|regsvr32|conhost)\.exe$') { $file = '' }
            [pscustomobject]@{ Name = Get-FileTitle $file $n; Id = $n; On = [bool](& $on $r[0] $r[1] $r[3] $n); Windows = [bool]($file -and (Test-WindowsFile $file $n)) }
        }
        $k.Close()
    }
    $mine = Read-UserValue $sid "$cv\Explorer\Shell Folders" 'Startup'
    foreach ($f in @([Environment]::GetFolderPath('CommonStartup'), $lm, ''), @($mine, $us, "$sid\")) {
        if (-not $f[0] -or -not [IO.Directory]::Exists($f[0])) { continue }
        foreach ($i in Get-ChildItem -LiteralPath $f[0] -File | Where-Object Name -ne 'desktop.ini') { [pscustomobject]@{ Name = $i.BaseName; Id = $i.Name; On = [bool](& $on $f[1] $f[2] 'StartupFolder' $i.Name); Windows = $false } }
    }
    $k = $us.OpenSubKey("$sid\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\SystemAppData")
    if ($k) {
        foreach ($p in $k.GetSubKeyNames()) {
            $a = $k.OpenSubKey($p); if (-not $a) { continue }
            foreach ($t in $a.GetSubKeyNames()) {
                $s = $a.OpenSubKey($t); if (-not $s) { continue }
                $v = $s.GetValue('State'); $s.Close(); if ($v -isnot [int]) { continue }
                [pscustomobject]@{ Name = ($p -replace '_.*$' -replace '^[^.]+\.', ''); Id = "$p\$t"; On = $v -in 2, 4; Windows = $p -like 'MicrosoftWindows.*' }   # 2 on, 4 on by policy
            }
            $a.Close()
        }
        $k.Close()
    }
}

function Get-GameCheck {
    # What holds games back in this PC, or does not: only what can be read, and only what somebody has measured or the maker documents.
    # Id: words in ui/strings.json, games.<id>. State: warn (worth changing), info (your choice), good.
    $say = { param($id, $state, $of) [pscustomobject]@{ Id = $id; State = $state; Of = @($of) } }
    $sid = (Get-WinshearContext).UserSid; $cv = 'Software\Microsoft\Windows\CurrentVersion'
    if (-not ('Winshear.Screens' -as [type])) {
        Add-Type -TypeDefinition @"
using System; using System.Collections.Generic; using System.Runtime.InteropServices;
namespace Winshear { public static class Screens {
  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] struct Device { public int Size; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string Name; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Text; public int Flags; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Id; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Key; }
  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] struct Mode { [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string Name; public short Spec, Driver, Size, Extra; public int Fields, X, Y, Turn, Fixed; public short Color, Duplex, YRes, TT, Collate; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string Form; public short Pixels; public int Bits, Width, Height, Flags, Hz, a, b, c, d, e, f, g, h; }
  [DllImport("user32", CharSet = CharSet.Unicode)] static extern bool EnumDisplayDevices(string of, int i, ref Device d, int flags);
  [DllImport("user32", CharSet = CharSet.Unicode)] static extern bool EnumDisplaySettings(string of, int i, ref Mode m);
  [DllImport("user32")] static extern IntPtr SetThreadDpiAwarenessContext(IntPtr c);
  static Mode New() { Mode m = new Mode(); m.Size = (short)Marshal.SizeOf(typeof(Mode)); return m; }
  public static int[][] Read() {   // for each screen in use: width, height, now and the most it can do at that size
    IntPtr was = SetThreadDpiAwarenessContext((IntPtr)(-4)); try { return All(); } finally { SetThreadDpiAwarenessContext(was); } }   // without this, sizes come divided by the scale
  static int[][] All() {
    var l = new List<int[]>(); Device d = new Device(); d.Size = Marshal.SizeOf(typeof(Device));
    for (int i = 0; EnumDisplayDevices(null, i, ref d, 0); i++) {
      if ((d.Flags & 1) == 0) continue;
      Mode now = New(); if (!EnumDisplaySettings(d.Name, -1, ref now)) continue;
      int top = now.Hz; Mode m = New();
      for (int j = 0; EnumDisplaySettings(d.Name, j, ref m); j++) if (m.Width == now.Width && m.Height == now.Height && (m.Flags & 2) == 0 && m.Hz > top) top = m.Hz;
      l.Add(new int[] { now.Width, now.Height, now.Hz, top }); }
    return l.ToArray(); }
} }
"@
    }
    # Where the figures come from: one module, Tom's Hardware "Single-DIMM DDR5 gaming" (4.2 % with a 9800X3D, 7.9 % with a 14600K); memory integrity, computerbase.de/2023-03 (5800X, 14 games at 720p: 6 % on average, 8 % in the slowest frames).
    foreach ($check in @(
        { foreach ($s in [Winshear.Screens]::Read()) { if ($s[2] -gt 1) { & $say 'screen' $(if ($s[3] - $s[2] -gt 2) { 'warn' } else { 'good' }) $s } } }   # 0 and 1 mean "whatever the screen does"; 59 is 60
        {
            $ram = @(Get-CimInstance Win32_PhysicalMemory); if ($ram.Count) { & $say 'sticks' $(if ($ram.Count -eq 1) { 'warn' } else { 'good' }) $ram.Count }
            $slow = @($ram | Where-Object { $_.ConfiguredClockSpeed -and $_.Speed - $_.ConfiguredClockSpeed -gt 50 } | Sort-Object ConfiguredClockSpeed)[0]
            if ($slow -and (Get-CimInstance Win32_ComputerSystem).PCSystemType -ne 2) { & $say 'speed' 'warn' @($slow.ConfiguredClockSpeed, $slow.Speed) }   # a laptop's maker decides it
        }
        { Get-PowerApi; $top = [Winshear.Power]::Read([Winshear.Power]::Active(), '54533251-82be-4824-96c1-47b60b740d00', 'bc5038f7-23e0-4960-96da-33abaf5935ec'); if ($top) { & $say 'plan' $(if ($top[0] -lt 100 -or "$([Winshear.Power]::Active())" -eq 'a1841308-3541-4fab-bc81-f71556f20b4a') { 'warn' } else { 'good' }) } }   # maximum processor state, plugged in
        { & $say 'mode' $(if ((Read-UserValue $sid 'Software\Microsoft\GameBar' 'AutoGameModeEnabled') -eq '0') { 'warn' } else { 'good' }) }
        { & $say 'record' $(if ((Read-UserValue $sid "$cv\GameDVR" 'HistoricalCaptureEnabled') -eq '1') { 'warn' } else { 'good' }) }
        { & $say 'windowed' $(if ([string](Read-UserValue $sid $DxPath $DxName) -match '(^|;)SwapEffectUpgradeEnable=1') { 'good' } else { 'info' }) }
        { if (2 -in (Get-CimInstance -Namespace root\Microsoft\Windows\DeviceGuard Win32_DeviceGuard).SecurityServicesRunning) { & $say 'integrity' 'info' } }
        { $net = @([Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces() | Where-Object { $_.OperationalStatus -eq 'Up' -and @($_.GetIPProperties().GatewayAddresses).Count }); if ($net -and -not @($net | Where-Object { $_.NetworkInterfaceType -ne 'Wireless80211' }).Count) { & $say 'wifi' 'info' } }
        # Two groups of cores, one with more cache: Windows sends games to that one with the help of Game Bar
        { if ([string]@(Get-CimInstance Win32_Processor)[0].Name -match '\b[79]9[05]0X3D') { $who = if ((Get-WinshearContext).Elevated) { @{ User = $sid } } else { @{} }; if (-not @(Get-AppxPackage Microsoft.XboxGamingOverlay @who).Count) { & $say 'x3d' 'warn' } } }
    )) { try { & $check } catch { } }   # one that cannot be read is left out, and the rest are still there
}

function Get-WinshearUsage {
    <# Memory and processor by program, over a few seconds, and what starts with Windows. Reads only.
       Memory is what a program has for itself (private working set): what several share is counted for none, so the parts never add up to "in use". #>
    param([ValidateRange(1, 60)][int]$Seconds = 6)
    $os = Get-CimInstance Win32_OperatingSystem; $service = @{}; $file = @{}
    foreach ($s in Get-CimInstance Win32_Service -Filter "State='Running'") { $service[[int]$s.ProcessId] = 1 + $service[[int]$s.ProcessId]; $file[[int]$s.ProcessId] = Get-CommandFile ([string]$s.PathName) }
    $time = { param($p) ($p.KernelModeTime + $p.UserModeTime) / 1e7 }
    $was = @{}; $clock = [Diagnostics.Stopwatch]::StartNew(); foreach ($p in Get-CimInstance Win32_Process -Property ProcessId, CreationDate, KernelModeTime, UserModeTime) { $was["$($p.ProcessId) $($p.CreationDate)"] = & $time $p }
    Start-Sleep $Seconds
    $all = @(Get-CimInstance Win32_Process -Property ProcessId, CreationDate, KernelModeTime, UserModeTime, Name, ExecutablePath, CommandLine); $took = $clock.Elapsed.TotalSeconds * [Environment]::ProcessorCount
    $own = @{}; foreach ($p in Get-CimInstance Win32_PerfRawData_PerfProc_Process -Property IDProcess, WorkingSetPrivate) { $own[[int]$p.IDProcess] = [long]$p.WorkingSetPrivate }
    $by = @{}; $squeezed = [long]0
    foreach ($p in $all) {
        $id = [int]$p.ProcessId; if (-not $id) { continue }   # 0 is the time nobody uses
        if ($p.Name -eq 'Memory Compression') { $squeezed = $own[$id]; continue }   # belongs to the other programs
        $path = [string]$p.ExecutablePath; if (-not $path) { $path = [string]$file[$id] }
        if (-not $path) { $path = [string]@('', '\wbem' | ForEach-Object { "$env:SystemRoot\System32$_\$($p.Name)" } | Where-Object { [IO.File]::Exists($_) })[0] }   # without administrator, those of other accounts are hidden
        $key = [string]$p.Name; $web = $false
        if ($key -eq 'msedgewebview2.exe' -and [string]$p.CommandLine -match '--webview-exe-name=(?:"([^"]+)"|(.+?\.exe))') { $key = "$($Matches[1])$($Matches[2])"; $web = $true }   # web parts count for the program that shows them
        $g = $by[$key]; if (-not $g) { $g = $by[$key] = [pscustomobject]@{ Name = ''; Exe = $key; Windows = $false; Memory = [long]0; Web = [long]0; Cpu = 0.0; CpuSeconds = 0.0; Processes = 0; Services = 0 } }
        if (-not $web) { $g.Windows = [bool](Test-WindowsFile $path $p.Name); $g.Name = Get-FileTitle $path ($key -replace '\.exe$'); $g.Services += [int]$service[$id] }
        $g.Memory += $own[$id]; if ($web) { $g.Web += $own[$id] }
        $now = & $time $p; $g.CpuSeconds += $now; $g.Processes++
        $before = $was["$($p.ProcessId) $($p.CreationDate)"]; $g.Cpu += [Math]::Max(0.0, $now - $(if ($null -ne $before) { $before } else { 0 })) / $took * 100
    }
    foreach ($g in $by.Values) { if (-not $g.Name) { $g.Name = $g.Exe -replace '\.exe$' } }
    [pscustomobject]@{
        Total = [long]$os.TotalVisibleMemorySize * 1KB; InUse = ([long]$os.TotalVisibleMemorySize - $os.FreePhysicalMemory) * 1KB; Compressed = $squeezed; Seconds = $Seconds
        Windows = [long](@($by.Values | Where-Object Windows) | Measure-Object Memory -Sum).Sum; Programs = [long](@($by.Values | Where-Object { -not $_.Windows }) | Measure-Object Memory -Sum).Sum
        Items = @($by.Values | Sort-Object Memory -Descending); Startup = @(Get-StartupItem | Sort-Object { -not $_.On }, Name)
        Games = @(Get-GameCheck | Sort-Object { [array]::IndexOf(@('warn', 'info', 'good'), $_.State) })
    }
}
