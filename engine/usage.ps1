# What uses memory and processor, by program, and what starts with Windows. Loaded by winshear.psm1. Only reads.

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
    }
}
