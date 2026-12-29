# The few changes that no action type can express. Loaded by winshear.psm1.
#
# Each procedure: Read (args, sid) -> state with .core (what undo must bring back, comparable), Test (args, state) -> on|off|absent|unknown,
# Set (args, state, sid), Undo (args, state, sid) and, when undo cannot give the exact same state, Back (args, state, now) -> bool.
# Read must never change anything: it also runs on PCs where the user only looks.
# Space (args, sid), optional: about how many bytes it would free.
# OneWay = $true: maintenance with nothing to put back. It is not written to the journal, and counts as done for the rest of the session.

# ---- helper: a procedure made of ordinary registry values that are computed when it runs ----
function Read-RegGroup($actions, $sid) {
    $list = @($actions | ForEach-Object { $s = & $RegistryType.Read $_ $sid; [pscustomobject]@{ action = $_; before = $s } })
    [pscustomobject]@{
        core  = [pscustomobject]@{ values = @($list | ForEach-Object { [pscustomobject][ordered]@{ name = "$($_.action.path)|$($_.action.name)"; was = $_.before.core } }) }
        group = $list
    }
}
function Undo-RegGroup($state, $sid) { foreach ($g in $state.group) { & $RegistryType.Undo $g.action $g.before $sid } }
function New-RegAction($path, $name, $kind, $value) { [pscustomobject]@{ type = 'registry'; path = $path; name = $name; kind = $kind; value = $value } }

function Invoke-Program([string]$exe, [string[]]$arguments, [int]$seconds = 600, [int[]]$ok = 0) {
    # Runs a program without a window and fails on an unexpected exit code or when it takes too long.
    $p = New-Object Diagnostics.Process
    $p.StartInfo.FileName = $exe; $p.StartInfo.Arguments = $arguments -join ' '
    $p.StartInfo.UseShellExecute = $false; $p.StartInfo.CreateNoWindow = $true
    [void]$p.Start()
    if (-not $p.WaitForExit($seconds * 1000)) { throw "$(Split-Path $exe -Leaf) is still running after $seconds seconds. Wait for it and look again" }
    if ($p.ExitCode -notin $ok) { throw "$(Split-Path $exe -Leaf) ended with code $($p.ExitCode)" }
    $p.ExitCode
}

$WU = 'HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'
$WUX = 'HKLM\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings'

function Get-PinActions {
    $c = Get-WinshearContext
    New-RegAction $WU 'TargetReleaseVersion' 'DWord' 1
    New-RegAction $WU 'ProductVersion' 'String' $(if ($c.Build -ge 22000) { 'Windows 11' } else { 'Windows 10' })
    New-RegAction $WU 'TargetReleaseVersionInfo' 'String' $c.Version
}

function Get-PauseActions([int]$days) {
    $now = [DateTime]::UtcNow; $end = $now.AddDays([Math]::Min($days, 35))
    $f = 'yyyy-MM-ddTHH:mm:ssZ'; $inv = [Globalization.CultureInfo]::InvariantCulture
    foreach ($n in 'PauseUpdatesStartTime', 'PauseQualityUpdatesStartTime', 'PauseFeatureUpdatesStartTime') { New-RegAction $WUX $n 'String' $now.ToString($f, $inv) }
    foreach ($n in 'PauseUpdatesExpiryTime', 'PauseQualityUpdatesEndTime', 'PauseFeatureUpdatesEndTime') { New-RegAction $WUX $n 'String' $end.ToString($f, $inv) }
}

function Find-Program([string]$name) {
    # Uninstall entries whose display name matches (* allowed), machine-wide ones only
    foreach ($root in 'SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall', 'SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall') {
        $k = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($root); if (-not $k) { continue }
        foreach ($n in $k.GetSubKeyNames()) {
            $s = $k.OpenSubKey($n); if (-not $s) { continue }
            $d = [string]$s.GetValue('DisplayName')
            if ($d -and $d -like $name) { [pscustomobject]@{ Key = $n; Name = $d; Msi = $s.GetValue('WindowsInstaller') -eq 1 -and $n -match '^\{[0-9A-Fa-f-]{36}\}$'; Quiet = [string]$s.GetValue('QuietUninstallString') } }
            $s.Close()
        }
        $k.Close()
    }
}

# ---- Edge and OneDrive ----
$X86 = ${env:ProgramFiles(x86)}; if (-not $X86) { $X86 = $env:ProgramFiles }

function Get-SignedDownload([string]$url, [string]$name) {
    # Downloads into our own folder, which only administrators can write, and accepts it only if Microsoft signed it.
    $dir = Join-Path (Get-WinshearContext).StateDir 'downloads'; [void][IO.Directory]::CreateDirectory($dir)
    $file = Join-Path $dir $name
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    (New-Object Net.WebClient).DownloadFile($url, $file)
    try { Assert-MicrosoftSigned $file } catch { Remove-Item -LiteralPath $file; throw }
    $file
}

function Assert-MicrosoftSigned([string]$file) {
    $sig = Get-AuthenticodeSignature -LiteralPath $file
    if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch '(^|, )O=Microsoft Corporation(,|$)') { throw "$file is not signed by Microsoft, so it was not run." }
}

function Test-OtherBrowser([string]$sid) {
    foreach ($r in @([Microsoft.Win32.Registry]::LocalMachine, 'SOFTWARE\Clients\StartMenuInternet'), @([Microsoft.Win32.Registry]::Users, "$sid\SOFTWARE\Clients\StartMenuInternet")) {
        $k = $r[0].OpenSubKey($r[1]); if (-not $k) { continue }
        $n = @($k.GetSubKeyNames() | Where-Object { $_ -notmatch '^(Microsoft Edge|IEXPLORE)' }); $k.Close(); if ($n.Count) { return $true }
    }
    $false
}

function Find-EdgeSetup {
    # The registered version can lag behind the one on disk while an update is under way, so take the newest that is really there.
    @(Get-ChildItem -Path "$X86\Microsoft\Edge\Application\*\Installer\setup.exe" -ErrorAction SilentlyContinue | Sort-Object { [version]$_.Directory.Parent.Name } -Descending)[0].FullName
}

function Invoke-EdgeSetup([scriptblock]$find, [string[]]$arguments) {
    # Code 60: Edge is updating itself, usual on a PC just turned on, and its setup runs one at a time. The update moves setup.exe, so it is looked for each time.
    $end = [DateTime]::UtcNow.AddMinutes(8)
    while (($code = Invoke-Program (& $find) $arguments 300 0, 19, 29, 60, 93, 532) -eq 60) {
        if ([DateTime]::UtcNow -gt $end) { throw 'Edge is updating itself. Wait a few minutes and try again.' }
        Start-Sleep 10
    }
    # 93 and 532: it only obeys Windows Settings, and only in Europe (docs/research/edge-removal.md)
    if ($code -in 93, 532) {
        $i = New-Object Diagnostics.ProcessStartInfo "$env:SystemRoot\explorer.exe", 'ms-settings:appsfeatures'; $i.UseShellExecute = $false; [void][Diagnostics.Process]::Start($i)   # see Start-Program in the window
        throw 'Edge only lets Windows Settings remove it. The list of apps is open now: Microsoft Edge > ... > Uninstall. If Uninstall is grey, Microsoft does not allow it in the region of this PC.'
    }
}

function Read-UserValue([string]$sid, [string]$path, [string]$name) {
    $k = [Microsoft.Win32.Registry]::Users.OpenSubKey("$sid\$path"); if ($k) { try { [string]$k.GetValue($name, $null, 'DoNotExpandEnvironmentNames') } finally { $k.Close() } }
}

# Windows 11 gives .log, .ini and .inf only to the Notepad of the Store; .txt also belongs to the old one, with this class.
$TextClass = 'txtfilelegacy'
function Get-TypeClass([string]$type) { $k = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SOFTWARE\Classes\$type"); if ($k) { try { [string]$k.GetValue('') } finally { $k.Close() } } else { '' } }
function Test-OpenedBy([string]$type, [string]$sid) {
    # Many programs only add themselves to this list, and Windows opens the type with them when nothing else is set. AppX: a Store app, such as the Notepad
    foreach ($h in @([Microsoft.Win32.Registry]::LocalMachine, 'SOFTWARE\Classes'), @([Microsoft.Win32.Registry]::Users, "$sid\Software\Classes")) {
        $k = $h[0].OpenSubKey("$($h[1])\$type\OpenWithProgids"); if (-not $k) { continue }
        try { foreach ($n in $k.GetValueNames()) { if ($n -and $n -notlike 'AppX*' -and $n -ne $TextClass -and (Get-TypeKey "$n\shell" $sid)) { return $true } } } finally { $k.Close() }
    }
    $false
}
function Get-TypeKey([string]$name, [string]$sid) { foreach ($k in [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SOFTWARE\Classes\$name"), [Microsoft.Win32.Registry]::Users.OpenSubKey("$sid\Software\Classes\$name")) { if ($k) { $k.Close(); $true } } }
function Get-FreeTextType($s) {
    # Of the two values of each type, those of the types that no other program had taken in that state
    $all = @($s.group); $taken = @($all | Where-Object { $v = [string]$_.before.core.value; -not $_.action.name -and ($v -notin '', $TextClass -or (-not $v -and ($_.action.path -replace '.*\\') -in $s.others)) } | ForEach-Object { $_.action.path })
    $all | Where-Object { $_.action.path -notin $taken }
}

# ---- power plans, network adapters, DirectX and the icons next to the clock ----
# Their state is a list of { name, was }: one for each plan, adapter or icon there is. What came or went since then is not ours to put back.
function New-ValueState($values) { [pscustomobject]@{ core = [pscustomobject]@{ values = @($values | Where-Object { $_ } | Sort-Object name) } } }
function Get-OursLeft($s, $now, [string]$ours) {
    # What undo has to put back: what still has the value we gave it. What the person changed after us stays as they left it
    foreach ($v in $s.core.values) { if ([string]$v.was -cne $ours -and @($now.core.values | Where-Object { $_.name -eq $v.name -and [string]$_.was -ceq $ours }).Count) { $v } }
}
function Get-PowerApi {
    if (-not ('Winshear.Power' -as [type])) {
        Add-Type -TypeDefinition @"
using System; using System.Collections.Generic; using System.ComponentModel; using System.Runtime.InteropServices;
namespace Winshear { public static class Power {
  [DllImport("powrprof")] static extern uint PowerEnumerate(IntPtr root, IntPtr plan, IntPtr group, uint what, uint i, ref Guid buffer, ref uint size);
  [DllImport("powrprof")] static extern uint PowerReadACValueIndex(IntPtr root, ref Guid plan, ref Guid group, ref Guid setting, out uint v);
  [DllImport("powrprof")] static extern uint PowerReadDCValueIndex(IntPtr root, ref Guid plan, ref Guid group, ref Guid setting, out uint v);
  [DllImport("powrprof")] static extern uint PowerWriteACValueIndex(IntPtr root, ref Guid plan, ref Guid group, ref Guid setting, uint v);
  [DllImport("powrprof")] static extern uint PowerWriteDCValueIndex(IntPtr root, ref Guid plan, ref Guid group, ref Guid setting, uint v);
  [DllImport("powrprof")] static extern uint PowerGetActiveScheme(IntPtr root, out IntPtr plan);
  [DllImport("powrprof")] static extern uint PowerSetActiveScheme(IntPtr root, ref Guid plan);
  [DllImport("kernel32")] static extern IntPtr LocalFree(IntPtr p);
  static void Check(uint e) { if (e != 0) throw new Win32Exception((int)e); }
  public static Guid Active() { IntPtr p; Check(PowerGetActiveScheme(IntPtr.Zero, out p)); try { return (Guid)Marshal.PtrToStructure(p, typeof(Guid)); } finally { LocalFree(p); } }
  public static Guid[] Plans() { var l = new List<Guid>(); for (uint i = 0; ; i++) { Guid g = Guid.Empty; uint n = 16; if (PowerEnumerate(IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, 16, i, ref g, ref n) != 0) return l.ToArray(); l.Add(g); } }
  public static uint[] Read(Guid plan, Guid group, Guid setting) { uint a, d; return PowerReadACValueIndex(IntPtr.Zero, ref plan, ref group, ref setting, out a) == 0 && PowerReadDCValueIndex(IntPtr.Zero, ref plan, ref group, ref setting, out d) == 0 ? new uint[] { a, d } : null; }
  public static void Write(Guid plan, Guid group, Guid setting, uint ac, uint dc) { Check(PowerWriteACValueIndex(IntPtr.Zero, ref plan, ref group, ref setting, ac)); Check(PowerWriteDCValueIndex(IntPtr.Zero, ref plan, ref group, ref setting, dc)); }
  public static void Refresh() { Guid g = Active(); Check(PowerSetActiveScheme(IntPtr.Zero, ref g)); }   // a change in the active plan waits for this
} }
"@
    }
}
$NetClass = 'SYSTEM\CurrentControlSet\Control\Class\{4d36e972-e325-11ce-bfc1-08002be10318}'
function Get-AdapterSetting([string]$keyword) {
    # Of the real network adapters whose driver offers it. Windows remembers the ones that are no longer plugged in, and those cannot be changed
    $here = $null; $c = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($NetClass); if (-not $c) { return }
    try {
        foreach ($n in $c.GetSubKeyNames() -match '^\d{4}$') {
            $k = $c.OpenSubKey($n); if (-not $k) { continue }
            try {
                $offers = $k.OpenSubKey("Ndi\params\$keyword"); if (-not $offers) { continue }; $offers.Close()
                $v = $k.GetValue($keyword); if ($null -eq $v -or -not ([int]$k.GetValue('Characteristics') -band 4)) { continue }
                if ($null -eq $here) { $here = @(Get-NetAdapter -IncludeHidden | Where-Object Status -ne 'Not Present' | ForEach-Object InterfaceGuid) }
                $id = [string]$k.GetValue('NetCfgInstanceId'); if ($id -in $here) { [pscustomobject]@{ name = $id; was = [string]$v } }
            } finally { $k.Close() }
        }
    } finally { $c.Close() }
}
function Set-AdapterSetting([string]$id, [string]$keyword, [string]$value) {
    # This restarts the adapter, so what comes next waits until there is network again
    $a = @(Get-NetAdapter -IncludeHidden | Where-Object InterfaceGuid -eq $id)[0]; if (-not $a) { return }
    $was = $a.Status; Set-NetAdapterAdvancedProperty -InputObject (Get-NetAdapterAdvancedProperty -InterfaceDescription $a.InterfaceDescription -IncludeHidden | Where-Object RegistryKeyword -eq $keyword) -RegistryValue $value   # -RegistryKeyword would take the * of the name for "anything"
    $end = [DateTime]::UtcNow.AddSeconds(30); while ($was -eq 'Up' -and (Get-NetAdapter -IncludeHidden | Where-Object InterfaceGuid -eq $id).Status -ne 'Up' -and [DateTime]::UtcNow -lt $end) { Start-Sleep 1 }
}
$DxPath = 'Software\Microsoft\DirectX\UserGpuPreferences'; $DxName = 'DirectXUserGlobalSettings'
function Set-DirectXSetting([string]$sid, [string]$name, $value) {
    # One text holds all the settings: "A=1;B=0;". Only ours changes; $null takes it out
    $rest = @([string](Read-UserValue $sid $DxPath $DxName) -split ';' | Where-Object { $_.Trim() -and $_ -notlike "$name=*" }); if ($null -ne $value) { $rest += "$name=$value" }
    $k = Open-RegKey (Resolve-RegPath "HKCU\$DxPath" $sid) $true
    try { if ($rest) { $k.SetValue($DxName, "$($rest -join ';');", 'String') } else { $k.DeleteValue($DxName, $false) } } finally { $k.Close() }
}
$TrayPath = 'Control Panel\NotifyIconSettings'
function Set-TrayIcon([string]$sid, [string]$id, $value) {
    $k = [Microsoft.Win32.Registry]::Users.OpenSubKey("$sid\$TrayPath\$id", $true); if (-not $k) { return }
    try { if ($null -eq $value) { $k.DeleteValue('IsPromoted', $false) } else { $k.SetValue('IsPromoted', [int]$value, 'DWord') } } finally { $k.Close() }
}

function Get-UserProfile([string]$sid) { [string](Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\$sid" -ErrorAction SilentlyContinue).ProfileImagePath }

function Get-OneDriveInstall([string]$sid) {
    $u = 'Software\Microsoft\Windows\CurrentVersion\Uninstall\OneDriveSetup.exe'
    $user = Read-UserValue $sid $u 'UninstallString'
    if ($user) { return [pscustomobject]@{ scope = 'user'; uninstall = $user } }
    foreach ($p in 'SOFTWARE\Microsoft', 'SOFTWARE\WOW6432Node\Microsoft') {
        $k = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("$p\Windows\CurrentVersion\Uninstall\OneDriveSetup.exe")
        if ($k) { $s = [string]$k.GetValue('UninstallString'); $k.Close(); if ($s) { return [pscustomobject]@{ scope = 'machine'; uninstall = $s } } }
    }
}

function Assert-OneDriveSafe([string]$sid) {
    # Never leaves someone without files: stops if any exists only in the cloud, or if the user's own folders live inside OneDrive.
    $roots = @()
    foreach ($p in 'Software\Microsoft\OneDrive\Accounts', 'Software\SyncEngines\Providers\OneDrive') {
        $k = [Microsoft.Win32.Registry]::Users.OpenSubKey("$sid\$p"); if (-not $k) { continue }
        foreach ($n in $k.GetSubKeyNames()) { $roots += Read-UserValue $sid "$p\$n" 'UserFolder'; $roots += Read-UserValue $sid "$p\$n" 'MountPoint' }
        $k.Close()
    }
    $home0 = Get-UserProfile $sid
    if ($home0) { $roots += @(Get-ChildItem -LiteralPath $home0 -Directory -Filter 'OneDrive*' -Force -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName }) }
    $roots = @($roots | Where-Object { $_ } | ForEach-Object { $_.TrimEnd('\') } | Select-Object -Unique)
    foreach ($n in 'Desktop', 'Personal', 'My Pictures', 'My Music', 'My Video', '{374DE290-123F-4565-9164-39C4925E467B}') {
        $v = (Read-UserValue $sid 'Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders' $n) -replace '(?i)%USERPROFILE%', $home0.Replace('$', '$$')
        foreach ($r in $roots) { if ("$v\".StartsWith("$r\", 'OrdinalIgnoreCase')) { throw "The folder $v is inside OneDrive. In OneDrive: Settings > Sync and backup > Manage backup, stop the backup, and try again. Nothing was changed." } }
    }
    foreach ($r in $roots) {
        if (-not (Test-Path -LiteralPath $r)) { continue }
        $todo = New-Object Collections.Generic.Stack[string]; $todo.Push($r)
        while ($todo.Count) {
            foreach ($i in (New-Object IO.DirectoryInfo $todo.Pop()).EnumerateFileSystemInfos()) {
                $bits = [int]$i.Attributes
                if ($bits -band 0x441000) { throw "Some files exist only in the cloud, for example $($i.FullName). In File Explorer, right-click the OneDrive folder > Always keep on this device, wait until it finishes, and try again. Nothing was changed." }
                # cloud folders also carry the reparse mark; only real links are skipped
                if (($bits -band 0x10) -and (-not ($bits -band 0x400) -or -not (Get-Item -LiteralPath $i.FullName -Force).LinkType)) { $todo.Push($i.FullName) }
            }
        }
    }
}

$script:Ran = @{}   # maintenance already done in this session

function Test-CompactOs {
    # `compact /CompactOS:query` answers in the system language, so ask the filter that keeps compressed system files.
    if (-not ('Winshear.Wof' -as [type])) {
        Add-Type -TypeDefinition 'using System; using System.Runtime.InteropServices; namespace Winshear { public static class Wof { [DllImport("wofutil.dll", CharSet = CharSet.Unicode)] public static extern int WofIsExternalFile(string path, out int isExternal, out uint provider, IntPtr info, IntPtr size); } }'
    }
    $n = 0; $files = 'shell32.dll', 'mshtml.dll', 'imageres.dll', 'windows.storage.dll', 'twinui.dll'
    foreach ($x in $files) { $e = 0; $p = [uint32]0; if ([Winshear.Wof]::WofIsExternalFile("$env:SystemRoot\System32\$x", [ref]$e, [ref]$p, [IntPtr]::Zero, [IntPtr]::Zero) -eq 0 -and $e -and $p -eq 2) { $n++ } }
    $n -ge 3
}

function Assert-NoPendingUpdate {
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') { throw 'Windows has an update waiting for a restart. Restart first, then try again.' }
}

# Deletes files as the signed-in person, without administrator rights: someone else's program could swap a folder in there for a link to
# another place while we delete, and with their own rights that gains them nothing. Newer files and open ones stay. Links are not followed.
$UserCleaner = @'
$limit = [DateTime]::UtcNow.AddDays(-DAYS)
foreach ($pattern in @(ROOTS)) { foreach ($root in @(Get-Item -Path ([Environment]::ExpandEnvironmentVariables($pattern)) -Force -ErrorAction SilentlyContinue)) {
    if ($root -isnot [IO.DirectoryInfo] -or ($root.Attributes -band 1024)) { continue }
    $dirs = New-Object Collections.Generic.List[string]; $todo = New-Object Collections.Generic.Stack[string]; $todo.Push($root.FullName)
    while ($todo.Count) {
        try {
            foreach ($i in (New-Object IO.DirectoryInfo $todo.Pop()).GetFileSystemInfos()) {
                if ($i.Attributes -band 1024) { continue }
                if ($i -is [IO.DirectoryInfo]) { if ($i.CreationTimeUtc -lt $limit) { $dirs.Add($i.FullName) }; $todo.Push($i.FullName) }
                elseif ($i.LastWriteTimeUtc -lt $limit -and $i.CreationTimeUtc -lt $limit) { try { $i.Attributes = 'Normal'; $i.Delete() } catch { } }
            }
        } catch { }
    }
    for ($n = $dirs.Count - 1; $n -ge 0; $n--) { try { [IO.Directory]::Delete($dirs[$n], $false) } catch { } }
} }
exit 0
'@

function Remove-UserFiles([string[]]$patterns, [int]$days, [string]$sid) {
    $roots = ($patterns | ForEach-Object { "'$($_.Replace("'", "''"))'" }) -join ', '
    $code = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($UserCleaner.Replace('DAYS', [string]$days).Replace('ROOTS', $roots)))
    Invoke-AsSystem "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" "-NoProfile -NonInteractive -WindowStyle Hidden -EncodedCommand $code" $sid 900
}

function Invoke-AsUser([string]$code, [string]$sid, [int]$seconds = 300) {   # it takes one second; while Defender updated itself, more than a minute was seen
    # In a person's own folders we work with that person's rights: a folder swapped for a link gains nobody anything
    $in = [Microsoft.Win32.Registry]::Users.OpenSubKey($sid); if (-not $in) { throw 'That person is not signed in' }; $in.Close()   # a task of theirs would wait without ever starting
    $code = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes("`$ErrorActionPreference = 'Stop'; try { $code } catch { exit 1 }"))
    Invoke-AsSystem "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" "-NoProfile -NonInteractive -WindowStyle Hidden -EncodedCommand $code" $sid $seconds
}

# A Start menu with nothing pinned: the start2.bin that a clean Windows 11 24H2 (26100) wrote by itself with the policy ConfigureStartPins = {"applyOnce":true,"pinnedList":[]}
$EmptyStart = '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'
$StartFile = 'AppData\Local\Packages\Microsoft.Windows.StartMenuExperienceHost_cw5n1h2txyewy\LocalState\start2.bin'
$StoreFile = 'AppData\Local\Packages\Microsoft.WindowsStore_8wekyb3d8bbwe\LocalState\store.db'
function Set-StartPins([string]$code, [string]$sid) {
    Invoke-AsUser "`$f = Join-Path `$env:USERPROFILE '$StartFile'; `$keep = `$f + '.winshear'; $code" $sid
    Get-Process StartMenuExperienceHost -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue   # it comes back by itself and reads the file
}

function Get-UserFilesSpace([string[]]$patterns, [int]$days, [string]$sid) {
    $home1 = Get-UserProfile $sid; $n = [long]0
    foreach ($p in $patterns) {
        $p = $p -replace '(?i)%LOCALAPPDATA%', "$home1\AppData\Local".Replace('$', '$$') -replace '(?i)%APPDATA%', "$home1\AppData\Roaming".Replace('$', '$$')
        foreach ($d in @(Get-Item -Path $p -Force -ErrorAction SilentlyContinue)) { if ($d -is [IO.DirectoryInfo]) { $n += Get-FolderSize $d.FullName $days } }
    }
    $n
}

$TempFolders = '%LOCALAPPDATA%\Temp', '%LOCALAPPDATA%\CrashDumps'
# Only what a browser downloads again by itself. Never history, cookies, passwords, sessions or the data sites keep.
$BrowserCaches = @{
    msedge = '%LOCALAPPDATA%\Microsoft\Edge\User Data\*\Cache', '%LOCALAPPDATA%\Microsoft\Edge\User Data\*\Code Cache', '%LOCALAPPDATA%\Microsoft\Edge\User Data\*\GPUCache'
    chrome = '%LOCALAPPDATA%\Google\Chrome\User Data\*\Cache', '%LOCALAPPDATA%\Google\Chrome\User Data\*\Code Cache', '%LOCALAPPDATA%\Google\Chrome\User Data\*\GPUCache'
    brave = '%LOCALAPPDATA%\BraveSoftware\Brave-Browser\User Data\*\Cache', '%LOCALAPPDATA%\BraveSoftware\Brave-Browser\User Data\*\Code Cache', '%LOCALAPPDATA%\BraveSoftware\Brave-Browser\User Data\*\GPUCache'
    firefox = @('%LOCALAPPDATA%\Mozilla\Firefox\Profiles\*\cache2')
}

function Get-InnerVolumes { Get-Volume -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter -and [string]$_.DriveType -eq 'Fixed' -and [string]$_.FileSystemType -in 'NTFS', 'ReFS' } }

function Get-SystemLeftovers([int]$days) {
    # Old files of Windows' own temporary and crash folders. Anyone may create folders in Windows\Temp, so only those made by Windows or an administrator are entered.
    $limit = [DateTime]::UtcNow.AddDays(-$days); $todo = New-Object Collections.Generic.Stack[string]
    foreach ($r in 'Temp', 'Minidump', 'LiveKernelReports') { $todo.Push("$env:SystemRoot\$r") }
    $dump = Get-Item -LiteralPath "$env:SystemRoot\MEMORY.DMP" -Force -ErrorAction SilentlyContinue; if ($dump -and $dump.LastWriteTimeUtc -lt $limit) { $dump }
    while ($todo.Count) {
        try { $all = (New-Object IO.DirectoryInfo $todo.Pop()).GetFileSystemInfos() } catch { continue }
        foreach ($i in $all) {
            if ($i.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
            if ($i -is [IO.DirectoryInfo]) {
                try { $o = $i.GetAccessControl('Owner').GetOwner([Security.Principal.SecurityIdentifier]).Value } catch { continue }
                if ($o -in 'S-1-5-18', 'S-1-5-32-544' -or $o -like 'S-1-5-80-*') { $todo.Push($i.FullName) }
            } elseif ($i.LastWriteTimeUtc -lt $limit -and $i.CreationTimeUtc -lt $limit) { $i }
        }
    }
}

function Get-TempSpace([int]$days, [string]$sid) {
    (Get-UserFilesSpace $TempFolders $days $sid) + [long](Get-SystemLeftovers $days | Measure-Object Length -Sum).Sum
}

function Get-OldDrivers {
    # Driver packages that came after Windows, are not used by any device and have a newer version of themselves installed.
    $used = @(Get-CimInstance Win32_PnPSignedDriver | ForEach-Object { $_.InfName })
    Get-WindowsDriver -Online | Where-Object { -not $_.Inbox } | Group-Object { "$(Split-Path $_.OriginalFileName -Leaf)|$($_.ProviderName)|$($_.ClassGuid)" } | Where-Object Count -gt 1 | ForEach-Object {
        $_.Group | Sort-Object Date, { [version]$_.Version } -Descending | Select-Object -Skip 1 | Where-Object { $_.Driver -notin $used }
    }
}

$script:Procedures = @{

    'hibernation' = @{   # args: { state: "off" }
        Read = {
            param($x)
            $k = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SYSTEM\CurrentControlSet\Control\Power')
            try {
                [pscustomobject]@{ core = [pscustomobject][ordered]@{
                    on = $k.GetValue('HibernateEnabled') -eq 1; type = $k.GetValue('HiberFileType'); percent = $k.GetValue('HiberFileSizePercent') } }
            } finally { $k.Close() }
        }
        Test = { param($x, $s) if ($s.core.on) { 'off' } else { 'on' } }
        Set  = { param($x) [void](Invoke-Program "$env:SystemRoot\System32\powercfg.exe" '/hibernate', 'off' 60) }
        Undo = {
            param($x, $s)
            $p = "$env:SystemRoot\System32\powercfg.exe"
            [void](Invoke-Program $p '/hibernate', 'on' 60)
            if ($s.core.percent -ge 40) { [void](Invoke-Program $p '/hibernate', '/size', $s.core.percent 60) }
            elseif ($s.core.type -eq 1) { [void](Invoke-Program $p '/hibernate', '/type', 'reduced' 60) }
        }
        Back = { param($x, $s, $now) $now.core.on -eq $s.core.on }
        Space = { (Get-Item -LiteralPath "$env:SystemDrive\hiberfil.sys" -Force -ErrorAction SilentlyContinue).Length }
    }

    'pin-feature-version' = @{   # stay on the Windows version installed now
        Read = { param($x, $sid) Read-RegGroup (Get-PinActions) $sid }
        Test = { param($x, $s) if (@($s.group | Where-Object { (& $RegistryType.Test $_.action $_.before) -ne 'on' }).Count) { 'off' } else { 'on' } }
        Set  = { param($x, $s, $sid) foreach ($g in $s.group) { & $RegistryType.Set $g.action $g.before $sid } }
        Undo = { param($x, $s, $sid) Undo-RegGroup $s $sid }
    }

    'text-files' = @{   # args: { types: [".log", ...] }: kinds of text file that nobody else opens go to the old Notepad, the way .txt already does
        Read = { param($x, $sid) Read-RegGroup @(foreach ($t in $x.types) { New-RegAction "HKLM\SOFTWARE\Classes\$t" '' 'String' $TextClass; New-RegAction "HKLM\SOFTWARE\Classes\$t" 'PerceivedType' 'String' 'text' }) $sid | Add-Member -PassThru others @($x.types | Where-Object { Test-OpenedBy $_ $sid }) }
        Test = {
            param($x, $s)
            $mine = @(Get-FreeTextType $s)
            if (-not $mine.Count -or (Get-TypeClass '.txt') -ne $TextClass -or -not (Test-Path "$env:SystemRoot\System32\notepad.exe")) { 'absent' }   # the old Notepad is not there to take them
            elseif (@($mine | Where-Object { (& $RegistryType.Test $_.action $_.before) -ne 'on' }).Count) { 'off' } else { 'on' }
        }
        Set  = { param($x, $s, $sid) foreach ($g in Get-FreeTextType $s) { & $RegistryType.Set $g.action $g.before $sid } }
        Undo = {
            param($x, $s, $sid)
            foreach ($g in Get-FreeTextType $s) { if ((Get-TypeClass ($g.action.path -replace '.*\\')) -in '', $TextClass) { & $RegistryType.Undo $g.action $g.before $sid } }
        }
        Back = {
            param($x, $s, $now)
            # What some other program had, or took meanwhile, is not ours to put back
            $then = @(Get-FreeTextType $s | ForEach-Object { $_.action.path }); $free = @(Get-FreeTextType $now | Where-Object { $_.action.path -in $then } | ForEach-Object { "$($_.action.path)|$($_.action.name)" })
            for ($i = 0; $i -lt @($s.core.values).Count; $i++) { $v = $s.core.values[$i]; if ($v.name -in $free -and -not (Test-SameState ([pscustomobject]@{ core = $v }) ([pscustomobject]@{ core = $now.core.values[$i] }))) { return $false } }
            $true
        }
    }

    'power-setting' = @{   # args: { group, setting, ac, dc }: in every power plan, so that changing plan does not bring it back
        Read = { param($x) Get-PowerApi; New-ValueState @(foreach ($p in [Winshear.Power]::Plans()) { $v = [Winshear.Power]::Read($p, $x.group, $x.setting); if ($v) { [pscustomobject]@{ name = "$p"; was = "$($v[0]),$($v[1])" } } }) }
        Test = { param($x, $s) if (-not @($s.core.values).Count) { 'absent' } elseif (@($s.core.values | Where-Object { $_.was -ne "$($x.ac),$($x.dc)" }).Count) { 'off' } else { 'on' } }
        Set  = { param($x, $s) foreach ($v in $s.core.values) { [Winshear.Power]::Write($v.name, $x.group, $x.setting, $x.ac, $x.dc) }; [Winshear.Power]::Refresh() }
        Undo = { param($x, $s) foreach ($v in @(Get-OursLeft $s (& $Procedures['power-setting'].Read $x) "$($x.ac),$($x.dc)")) { $ac, $dc = $v.was.Split(','); [Winshear.Power]::Write($v.name, $x.group, $x.setting, $ac, $dc) }; [Winshear.Power]::Refresh() }
        Back = { param($x, $s, $now) -not @(Get-OursLeft $s $now "$($x.ac),$($x.dc)").Count }
    }

    'network-adapter' = @{   # args: { keyword: "*InterruptModeration", value: "0" }: one of Microsoft's standard keywords, in the adapters that offer it
        Read = { param($x) New-ValueState (Get-AdapterSetting $x.keyword) }
        Test = { param($x, $s) if (-not @($s.core.values).Count) { 'absent' } elseif (@($s.core.values | Where-Object { $_.was -ne $x.value }).Count) { 'off' } else { 'on' } }
        Set  = { param($x, $s) foreach ($v in $s.core.values) { if ($v.was -ne $x.value) { Set-AdapterSetting $v.name $x.keyword $x.value } } }
        Undo = { param($x, $s) foreach ($v in @(Get-OursLeft $s (& $Procedures['network-adapter'].Read $x) $x.value)) { Set-AdapterSetting $v.name $x.keyword $v.was } }
        Back = { param($x, $s, $now) -not @(Get-OursLeft $s $now $x.value).Count }
    }

    'directx-setting' = @{   # args: { name: "SwapEffectUpgradeEnable", value: "1" }: one of the switches of Settings > Display > Graphics
        PerUser = $true
        Read = { param($x, $sid) $v = $null; if ([string](Read-UserValue $sid $DxPath $DxName) -match "(?:^|;)$([regex]::Escape($x.name))=([^;]*)") { $v = $Matches[1] }; [pscustomobject]@{ core = [pscustomobject]@{ value = $v } } }
        Test = { param($x, $s) if ($s.core.value -eq $x.value) { 'on' } else { 'off' } }
        Set  = { param($x, $s, $sid) Set-DirectXSetting $sid $x.name $x.value }
        Undo = { param($x, $s, $sid) if ((& $Procedures['directx-setting'].Read $x $sid).core.value -eq $x.value) { Set-DirectXSetting $sid $x.name $s.core.value } }
        Back = { param($x, $s, $now) $now.core.value -ne $x.value -or $s.core.value -eq $x.value }
    }

    'tray-icons' = @{   # Windows 11 keeps for each icon next to the clock whether it is shown or behind the arrow
        PerUser = $true
        Read = {
            param($x, $sid)
            $k = [Microsoft.Win32.Registry]::Users.OpenSubKey("$sid\$TrayPath"); if (-not $k) { return New-ValueState }
            try { New-ValueState @(foreach ($n in $k.GetSubKeyNames()) { $i = $k.OpenSubKey($n); if ($i) { [pscustomobject]@{ name = $n; was = $i.GetValue('IsPromoted') }; $i.Close() } }) } finally { $k.Close() }
        }
        Test = { param($x, $s) if (-not @($s.core.values).Count) { 'absent' } elseif (@($s.core.values | Where-Object { $_.was -ne 1 }).Count) { 'off' } else { 'on' } }
        Set  = { param($x, $s, $sid) foreach ($v in $s.core.values) { Set-TrayIcon $sid $v.name 1 } }
        Undo = { param($x, $s, $sid) foreach ($v in @(Get-OursLeft $s (& $Procedures['tray-icons'].Read $x $sid) '1')) { Set-TrayIcon $sid $v.name $v.was } }
        Back = { param($x, $s, $now) -not @(Get-OursLeft $s $now '1').Count }
    }

    'pause-updates' = @{   # args: { days: 1..35 }
        Read = { param($x, $sid) Read-RegGroup (Get-PauseActions $x.days) $sid }
        Test = {
            param($x, $s)
            $until = [DateTime]::MinValue
            $v = @($s.group | Where-Object { $_.action.name -eq 'PauseUpdatesExpiryTime' })[0].before.core.value
            $ok = [DateTime]::TryParse([string]$v, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AdjustToUniversal, [ref]$until)
            if ($ok -and $until -gt [DateTime]::UtcNow) { 'on' } else { 'off' }
        }
        Set  = { param($x, $s, $sid) foreach ($g in $s.group) { & $RegistryType.Set $g.action $g.before $sid } }
        Undo = { param($x, $s, $sid) Undo-RegGroup $s $sid }
    }

    'reserved-storage-disabled' = @{
        Read = { param($x) [pscustomobject]@{ core = $(if ((Get-WinshearContext).Elevated) { [pscustomobject]@{ state = [string](Get-WindowsReservedStorageState).ReservedStorageState } }) } }
        Test = { param($x, $s) if (-not $s.core) { 'unknown' } elseif ($s.core.state -eq 'Disabled') { 'on' } else { 'off' } }
        Set  = { param($x) Set-WindowsReservedStorageState -State Disabled | Out-Null }
        Undo = { param($x, $s) Set-WindowsReservedStorageState -State $s.core.state | Out-Null }
    }

    'uninstall-program' = @{   # args: { displayName: "exact name or with *" }; only silent uninstallers, never one that would open windows
        Read = { param($x) $f = @(Find-Program $x.displayName); [pscustomobject]@{ core = [pscustomobject]@{ programs = @($f | ForEach-Object { $_.Name } | Sort-Object) }; found = $f } }
        Test = { param($x, $s) if (@($s.core.programs).Count) { 'off' } else { 'absent' } }
        Set  = {
            param($x, $s)
            foreach ($p in $s.found) {
                if ($p.Msi) { if ((Invoke-Program "$env:SystemRoot\System32\msiexec.exe" '/x', $p.Key, '/qn', '/norestart' 600 0, 1605, 3010) -eq 3010) { Add-Note "$($p.Name): finishes after a restart" } }
                elseif ($p.Quiet) { [void](Invoke-Program "$env:SystemRoot\System32\cmd.exe" '/d', '/s', '/c', "`"$($p.Quiet)`"" 600 0, 1641, 3010) }
                else { throw "$($p.Name): it has no silent uninstaller. Remove it in Settings > Apps." }
            }
        }
        Undo = { param($x, $s) Stop-Manual "$($s.core.programs -join ', '): install it again from its maker's site." }
        Back = { param($x, $s, $now) -not @($s.core.programs | Where-Object { $_ -notin $now.core.programs }).Count }
    }

    'defender-policy' = @{   # args: { path, name, value, status, want }. The policy alone proves nothing: Defender's own state is read back.
        Read = {
            param($x, $sid)
            $r = & $RegistryType.Read (New-RegAction $x.path $x.name 'DWord' $x.value) $sid
            $m = try { Get-MpComputerStatus -ErrorAction Stop } catch { $null }
            $live = if ($m) { if ($m.PSObject.Properties[$x.status]) { $m.($x.status) } else { try { (Get-MpPreference -ErrorAction Stop).($x.status) } catch { $null } } }
            $r | Add-Member mode ([string]$m.AMRunningMode); $r | Add-Member live $live; $r | Add-Member tamper ([bool]$m.IsTamperProtected)
            $r
        }
        Test = {
            param($x, $s)
            $set = (& $RegistryType.Test (New-RegAction $x.path $x.name 'DWord' $x.value) $s) -eq 'on'
            if (-not $set -and $s.mode -ne 'Normal') { return 'absent' }   # Defender is not the antivirus in charge
            if ($set -and $s.live -eq $x.want) { 'on' } else { 'off' }
        }
        Set  = {
            param($x, $s, $sid)
            if ($s.tamper) { throw 'Turn off Tamper Protection yourself first: Windows Security > Virus & threat protection > Manage settings. Then try again.' }
            $a = New-RegAction $x.path $x.name 'DWord' $x.value
            & $RegistryType.Set $a $s $sid
            $end = [DateTime]::UtcNow.AddSeconds(30)
            do { Start-Sleep 1; $now = & $script:Procedures['defender-policy'].Read $x $sid } while ($now.live -ne $x.want -and [DateTime]::UtcNow -lt $end)
            if ($now.live -ne $x.want) { & $RegistryType.Undo $a $s $sid; throw 'Defender ignored the change, so it was put back.' }
        }
        Undo = { param($x, $s, $sid) & $RegistryType.Undo (New-RegAction $x.path $x.name 'DWord' $x.value) $s $sid; Add-Note 'If you turned off Tamper Protection for this, turn it on again in Windows Security.' }
    }

    'defender-preference' = @{   # args: { name, value }: only the harmless ones listed here, that have no policy
        Read = { param($x) $m = try { Get-MpPreference -ErrorAction Stop } catch { $null }; $v = if ($m -and $m.PSObject.Properties[[string]$x.name]) { $m.($x.name) }; [pscustomobject]@{ core = [pscustomobject]@{ value = $v } } }
        Test = { param($x, $s) if ($null -eq $s.core.value) { 'absent' } elseif ($s.core.value -eq $x.value) { 'on' } else { 'off' } }
        Set  = { param($x) if ($x.name -notin 'DisableCpuThrottleOnIdleScans') { throw "Unknown procedure '$($x.name)'" }; $p = @{ ([string]$x.name) = $x.value }; Set-MpPreference @p -ErrorAction Stop }
        Undo = { param($x, $s) $p = @{ ([string]$x.name) = $s.core.value }; Set-MpPreference @p -ErrorAction Stop }
    }

    'start-pins' = @{   # nothing pinned in Start. What was pinned stays next to the file, in the person's own folder; that copy is also the mark that it was done, because Start rewrites the file
        PerUser = $true
        Read = { param($x, $sid) $f = "$(Get-UserProfile $sid)\$StartFile"; [pscustomobject]@{ core = [pscustomobject]@{ there = [IO.File]::Exists($f); emptied = [IO.File]::Exists("$f.winshear") } } }
        Test = { param($x, $s) if (-not $s.core.there) { 'absent' } elseif ($s.core.emptied) { 'on' } else { 'off' } }
        Set  = { param($x, $s, $sid) Set-StartPins "[IO.File]::Copy(`$f, `$keep, `$false); [IO.File]::WriteAllBytes(`$f, [Convert]::FromBase64String('$EmptyStart'))" $sid }
        Undo = {
            param($x, $s, $sid)
            if (-not [IO.File]::Exists("$(Get-UserProfile $sid)\$StartFile.winshear")) { Stop-Manual 'The copy of what was pinned in Start is gone. Pin the apps again yourself.' }
            Set-StartPins '[IO.File]::Copy($keep, $f, $true); [IO.File]::Delete($keep)' $sid
        }
    }

    'store-search' = @{   # Windows Search reads the Store's list of apps from this file; without permission it suggests none
        PerUser = $true
        Read = {
            param($x, $sid)
            $f = "$(Get-UserProfile $sid)\$StoreFile"; $closed = $false
            if ([IO.File]::Exists($f)) { $closed = try { [bool]@((New-Object IO.FileInfo $f).GetAccessControl('Access').GetAccessRules($true, $false, [Security.Principal.SecurityIdentifier]) | Where-Object { $_.IdentityReference.Value -eq 'S-1-1-0' -and [string]$_.AccessControlType -eq 'Deny' }).Count } catch { $true } }
            [pscustomobject]@{ core = [pscustomobject]@{ there = [IO.File]::Exists($f); closed = $closed } }
        }
        Test = { param($x, $s) if (-not $s.core.there) { 'absent' } elseif ($s.core.closed) { 'on' } else { 'off' } }
        Set  = { param($x, $s, $sid) Invoke-AsUser "icacls.exe (Join-Path `$env:USERPROFILE '$StoreFile') /deny '*S-1-1-0:(RD,WD,AD)' | Out-Null; if (`$LASTEXITCODE) { exit 1 }" $sid }
        Back = { param($x, $s, $now) -not $now.core.closed }
        Undo = { param($x, $s, $sid) if (-not [IO.File]::Exists("$(Get-UserProfile $sid)\$StoreFile")) { return }; Invoke-AsUser "icacls.exe (Join-Path `$env:USERPROFILE '$StoreFile') /remove:d '*S-1-1-0' | Out-Null; if (`$LASTEXITCODE) { exit 1 }" $sid }
    }

    'edge-uninstall' = @{   # keeps the profile (bookmarks, passwords), Edge Update and WebView2
        Space = { Get-FolderSize "$X86\Microsoft\Edge" }
        Read = {
            param($x)
            [pscustomobject]@{ core = [pscustomobject]@{ installed = Test-Path -LiteralPath "$X86\Microsoft\Edge\Application\msedge.exe" } }
        }
        Test = { param($x, $s) if ($s.core.installed) { 'off' } else { 'on' } }
        Set  = {
            param($x, $s, $sid)
            if (-not (Test-OtherBrowser $sid)) { throw 'Edge is the only browser on this PC. Install another one first, then try again.' }
            $u = @('SOFTWARE\WOW6432Node\Microsoft', 'SOFTWARE\Microsoft' | ForEach-Object { (Get-ItemProperty "HKLM:\$_\Windows\CurrentVersion\Uninstall\Microsoft Edge" -ErrorAction SilentlyContinue).UninstallString } | Where-Object { $_ })[0]
            if (-not $u) { throw 'Edge has no uninstall entry on this PC.' }
            if ($u -notmatch '(?i)^"?([a-z]:\\[^"]+\\setup\.exe)"?\s*(.*)$') { throw "Edge has an uninstaller of a kind not known here: $u" }
            $exe = $Matches[1]; $arguments = $Matches[2]
            $stub = "$env:SystemRoot\SystemApps\Microsoft.MicrosoftEdge_8wekyb3d8bbwe"; $madeDir = $false; $madeFile = $false
            try {
                # Outside Europe the uninstaller only goes on when the old Edge seems to be there; an empty file is enough.
                if (-not (Test-Path -LiteralPath $stub)) { [void](New-Item -ItemType Directory $stub); $madeDir = $true }
                if (-not (Test-Path -LiteralPath "$stub\MicrosoftEdge.exe")) { [void](New-Item -ItemType File "$stub\MicrosoftEdge.exe"); $madeFile = $true }
                Invoke-EdgeSetup { if (Test-Path -LiteralPath $exe) { $exe } else { Find-EdgeSetup } } $arguments, '--force-uninstall', '--silent'   # no window, no questions
            } finally {
                if ($madeDir) { Remove-Item -LiteralPath $stub -Recurse -Force } elseif ($madeFile) { Remove-Item -LiteralPath "$stub\MicrosoftEdge.exe" -Force }
            }
            $end = [DateTime]::UtcNow.AddSeconds(60)
            while ((Test-Path -LiteralPath "$X86\Microsoft\Edge\Application\msedge.exe") -and [DateTime]::UtcNow -lt $end) { Start-Sleep 1 }
            # the matching Store package would register a dead Edge for new users
            try {
                Get-AppxProvisionedPackage -Online | Where-Object { $_.DisplayName -eq 'Microsoft.MicrosoftEdge.Stable' } | Remove-AppxProvisionedPackage -Online | Out-Null
                Get-AppxPackage -AllUsers Microsoft.MicrosoftEdge.Stable | Remove-AppxPackage -AllUsers
            } catch { Add-Note "Edge's Store package stays: $($_.Exception.Message)" }
            Clear-AppxCache
        }
        Undo = {
            param($x, $s)
            $arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'arm64' } elseif ([Environment]::Is64BitOperatingSystem) { 'x64' } else { 'x86' }
            [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
            $list = (New-Object Net.WebClient).DownloadString('https://edgeupdates.microsoft.com/api/products?view=enterprise') | ConvertFrom-Json
            $rel = @(($list | Where-Object { $_.Product -eq 'Stable' }).Releases | Where-Object { $_.Platform -eq 'Windows' -and $_.Architecture -eq $arch } | Sort-Object { [version]$_.ProductVersion } -Descending)[0]
            $url = @($rel.Artifacts | Where-Object { $_.ArtifactName -eq 'msi' })[0].Location
            if ("$url" -notmatch '^https://[\w.-]+\.microsoft\.com/') { Stop-Manual 'Microsoft gave no Edge installer. Get it from https://www.microsoft.com/edge/download' }
            $msi = Get-SignedDownload $url 'edge.msi'
            try { [void](Invoke-Program "$env:SystemRoot\System32\msiexec.exe" '/i', "`"$msi`"", '/qn', '/norestart' 600 0, 3010) } finally { Remove-Item -LiteralPath $msi -Force }
        }
    }

    'onedrive-uninstall' = @{   # the program only; the OneDrive folder and its files stay where they are
        PerUser = $true
        Space = { param($x, $sid) if (Get-OneDriveInstall $sid) { (Get-FolderSize "$(Get-UserProfile $sid)\AppData\Local\Microsoft\OneDrive") + (Get-FolderSize "$env:ProgramFiles\Microsoft OneDrive") } }
        # ponytail: accounts created later get OneDrive again from the default profile; clean that hive too if someone asks
        Read = { param($x, $sid) $i = Get-OneDriveInstall $sid; [pscustomobject]@{ core = [pscustomobject]@{ scope = $i.scope }; uninstall = $i.uninstall } }
        Test = { param($x, $s) if ($s.core.scope) { 'off' } else { 'on' } }
        Set  = {
            param($x, $s, $sid)
            Assert-OneDriveSafe $sid
            if ($s.core.scope -eq 'user' -and -not (Get-WinshearContext).SameUser) { throw 'OneDrive belongs to the signed-in user: run winshear from that account.' }
            if ($s.uninstall -notmatch '(?i)^"?([a-z]:\\[^"]+?\.exe)"?\s*(.*)$') { throw "OneDrive has an uninstaller of a kind not known here: $($s.uninstall)" }
            $exe = $Matches[1]; $arguments = $Matches[2]
            Get-Process OneDrive -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
            # The whole line of a personal install comes from the person's part of the registry, so it gets that person's rights and no more
            if ($s.core.scope -eq 'user') { Invoke-AsSystem $exe $arguments $sid 300 } else { Assert-MicrosoftSigned $exe; [void](Invoke-Program $exe $arguments 300) }
            $end = [DateTime]::UtcNow.AddSeconds(60)
            while ((Get-OneDriveInstall $sid) -and [DateTime]::UtcNow -lt $end) { Start-Sleep 1 }
        }
        Undo = {
            param($x, $s)
            if ($s.core.scope -eq 'user' -and -not (Get-WinshearContext).SameUser) { throw 'OneDrive belongs to the signed-in user: run winshear from that account.' }
            $exe = @("$env:SystemRoot\System32\OneDriveSetup.exe", "$env:SystemRoot\SysWOW64\OneDriveSetup.exe" | Where-Object { Test-Path -LiteralPath $_ })[0]
            if (-not $exe) { Stop-Manual 'Get OneDrive from https://www.microsoft.com/microsoft-365/onedrive/download' }
            [void](Invoke-Program $exe $(if ($s.core.scope -eq 'machine') { '/silent', '/allusers' } else { , '/silent' }) 600)
            Add-Note 'OneDrive is back; sign in again to sync'
        }
        Back = { param($x, $s, $now) [bool]$now.core.scope }
    }

    'component-cleanup' = @{
        OneWay = $true
        Read = { param($x) [pscustomobject]@{ core = [pscustomobject]@{ done = [bool]$script:Ran['components'] } } }
        Test = { param($x, $s) if ($s.core.done) { 'on' } else { 'off' } }
        Set  = {
            param($x)
            Assert-NoPendingUpdate
            $a = '/Online', '/English', '/Cleanup-Image', '/StartComponentCleanup'
            [void](Invoke-Program "$env:SystemRoot\System32\Dism.exe" $a 5400 0, 3010)
            $script:Ran['components'] = $true
        }
    }

    'previous-windows' = @{   # C:\Windows.old, through Windows' own cleaner
        OneWay = $true
        Space = { Get-FolderSize "$env:SystemDrive\Windows.old" }
        Read = { param($x) [pscustomobject]@{ core = [pscustomobject]@{ present = [bool](Get-ChildItem -LiteralPath "$env:SystemDrive\Windows.old" -Recurse -File -Force -ErrorAction SilentlyContinue | Select-Object -First 1) }   # 26H2 comes with an empty one
        } }
        Test = { param($x, $s) if ($s.core.present) { 'off' } else { 'absent' } }
        Set  = { param($x) Assert-NoPendingUpdate; [void](Invoke-Program "$env:SystemRoot\System32\cleanmgr.exe" '/autoclean' 1800) }
    }

    'disk-cleanup' = @{   # never the recycle bin, downloads, previous Windows or the files Reset needs
        OneWay = $true
        Read = { param($x) [pscustomobject]@{ core = [pscustomobject]@{ done = [bool]$script:Ran['disk'] } } }
        Test = { param($x, $s) if ($s.core.done) { 'on' } else { 'off' } }
        Set  = {
            param($x)
            $root = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\VolumeCaches'; $flag = 'StateFlags0777'; $marked = @()
            try {
                foreach ($n in 'Active Setup Temp Folders', 'D3D Shader Cache', 'Delivery Optimization Files', 'Diagnostic Data Viewer database files', 'Downloaded Program Files', 'Feedback Hub Archive log files',
                    'Internet Cache Files', 'Old ChkDsk Files', 'Setup Log Files', 'System error memory dump files', 'System error minidump files', 'Temporary Files', 'Temporary Setup Files', 'Thumbnail Cache',
                    'Windows Error Reporting Files', 'Windows Upgrade Log Files') {
                    $k = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("$root\$n", $true); if (-not $k) { continue }
                    $k.SetValue($flag, 2, 'DWord'); $k.Close(); $marked += $n
                }
                [void](Invoke-Program "$env:SystemRoot\System32\cleanmgr.exe" '/sagerun:777' 1800)
            } finally { foreach ($n in $marked) { $k = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("$root\$n", $true); if ($k) { $k.DeleteValue($flag, $false); $k.Close() } } }
            $script:Ran['disk'] = $true
        }
    }

    'compact-os' = @{   # args: { state: "always" }
        Read = { param($x) [pscustomobject]@{ core = [pscustomobject]@{ compact = Test-CompactOs } } }
        Test = { param($x, $s) if ($s.core.compact) { 'on' } else { 'off' } }
        Set  = { param($x) [void](Invoke-Program "$env:SystemRoot\System32\compact.exe" '/CompactOS:always' 3600) }
        Undo = {
            param($x)
            if ((New-Object IO.DriveInfo $env:SystemDrive).AvailableFreeSpace -lt 8GB) { throw 'It needs 8 GB free to expand the Windows files again.' }
            [void](Invoke-Program "$env:SystemRoot\System32\compact.exe" '/CompactOS:never' 3600)
        }
    }

    'temp-files' = @{   # args: { days }: temporary files and crash dumps nobody has touched in that time
        OneWay = $true
        Read  = { param($x, $sid) [pscustomobject]@{ core = [pscustomobject]@{ clean = [bool]$script:Ran['temp'] -or (Get-TempSpace $x.days $sid) -lt 10MB } } }
        Test  = { param($x, $s) if ($s.core.clean) { 'on' } else { 'off' } }
        Space = { param($x, $sid) if (-not $script:Ran['temp']) { Get-TempSpace $x.days $sid } }
        Set   = {
            param($x, $s, $sid)
            $was = Get-TempSpace $x.days $sid
            Remove-UserFiles $TempFolders $x.days $sid
            foreach ($i in Get-SystemLeftovers $x.days) { try { $i.Attributes = 'Normal'; $i.Delete() } catch { } }
            $script:Cache.Remove('Sizes')
            if ((Get-TempSpace $x.days $sid) -gt $was / 2) { throw 'Most of these files could not be deleted: programs have them open.' }
            $script:Ran['temp'] = $true
        }
    }

    'old-drivers' = @{
        OneWay = $true
        Read  = { param($x) [pscustomobject]@{ core = $(if ((Get-WinshearContext).Elevated) { [pscustomobject]@{ old = @(Get-OldDrivers | ForEach-Object { $_.Driver } | Sort-Object) } }) } }
        Test  = { param($x, $s) if (-not $s.core) { 'unknown' } elseif ($script:Ran['drivers'] -or -not @($s.core.old).Count) { 'on' } else { 'off' } }
        Space = { param($x) if ((Get-WinshearContext).Elevated) { $n = [long]0; foreach ($d in Get-OldDrivers) { $n += Get-FolderSize (Split-Path $d.OriginalFileName) }; $n } }
        Set   = {
            param($x, $s)
            # without /force: Windows itself refuses when a device still uses it, even one that is unplugged
            foreach ($d in $s.core.old) { try { [void](Invoke-Program "$env:SystemRoot\System32\pnputil.exe" '/delete-driver', $d 120 0, 3010) } catch { Add-Note "$d`: still in use, so it stays" } }
            $script:Ran['drivers'] = $true
        }
    }

    'browser-cache' = @{
        OneWay = $true
        Read  = { param($x, $sid) [pscustomobject]@{ core = [pscustomobject]@{ clean = [bool]$script:Ran['browsers'] -or (Get-UserFilesSpace @($BrowserCaches.Values | ForEach-Object { $_ }) 0 $sid) -lt 20MB } } }
        Test  = { param($x, $s) if ($s.core.clean) { 'on' } else { 'off' } }
        Space = { param($x, $sid) if (-not $script:Ran['browsers']) { Get-UserFilesSpace @($BrowserCaches.Values | ForEach-Object { $_ }) 0 $sid } }
        Set   = {
            param($x, $s, $sid)
            $open = @($BrowserCaches.Keys | Where-Object { Get-Process $_ -ErrorAction SilentlyContinue })
            $todo = @($BrowserCaches.Keys | Where-Object { $_ -notin $open } | ForEach-Object { $BrowserCaches[$_] })
            if ($todo) { Remove-UserFiles $todo 0 $sid }
            if ($open) { $names = @{ msedge = 'Edge'; chrome = 'Chrome'; brave = 'Brave'; firefox = 'Firefox' }; throw "Close these browsers and try again: $(($open | ForEach-Object { $names[$_] } | Sort-Object) -join ', ')" }
            $script:Ran['browsers'] = $true
        }
    }

    'recycle-bin' = @{   # the signed-in person's, on every drive
        OneWay = $true
        Read  = { param($x, $sid) [pscustomobject]@{ core = [pscustomobject]@{ bytes = & $script:Procedures['recycle-bin'].Space $x $sid } } }
        Test  = { param($x, $s) if ($s.core.bytes -gt 0) { 'off' } else { 'on' } }
        Space = { param($x, $sid) $n = [long]0; foreach ($d in [IO.DriveInfo]::GetDrives()) { if ($d.DriveType -eq 'Fixed' -and $d.IsReady) { $n += (Get-ChildItem -LiteralPath "$($d.Name)`$Recycle.Bin\$sid" -Force -ErrorAction SilentlyContinue | Where-Object Name -like '$R*' | ForEach-Object { if ($_.PSIsContainer) { Get-FolderSize $_.FullName } else { $_.Length } } | Measure-Object -Sum).Sum } }; $n }
        Set   = { param($x) if (-not (Get-WinshearContext).SameUser) { throw 'The recycle bin belongs to the signed-in user: run winshear from that account.' }; Clear-RecycleBin -Force -ErrorAction SilentlyContinue }
    }

    'delivery-cache' = @{   # updates kept to share with other PCs
        OneWay = $true
        Read  = { param($x) [pscustomobject]@{ core = $(if ((Get-WinshearContext).Elevated) { [pscustomobject]@{ bytes = [long]((Get-DeliveryOptimizationStatus -ErrorAction SilentlyContinue -WarningAction SilentlyContinue | Measure-Object FileSizeInCache -Sum).Sum) } }) } }
        Test  = { param($x, $s) if (-not $s.core) { 'unknown' } elseif ($script:Ran['delivery'] -or $s.core.bytes -lt 1MB) { 'on' } else { 'off' } }
        Space = { if ((Get-WinshearContext).Elevated) { [long]((Get-DeliveryOptimizationStatus -ErrorAction SilentlyContinue -WarningAction SilentlyContinue | Measure-Object FileSizeInCache -Sum).Sum) } }
        Set   = { Delete-DeliveryOptimizationCache -Force; $script:Ran['delivery'] = $true }
    }

    'optimize-drives' = @{   # Windows picks what suits each disk: TRIM on an SSD, defragmenting on a hard disk
        OneWay = $true
        Read  = { [pscustomobject]@{ core = [pscustomobject]@{ done = [bool]$script:Ran['optimize'] }; drives = @(Get-InnerVolumes) } }
        Test  = { param($x, $s) if (-not $s.drives) { 'absent' } elseif ($s.core.done) { 'on' } else { 'off' } }
        Set   = {
            $bad = @()
            foreach ($v in Get-InnerVolumes) {
                try { Optimize-Volume -DriveLetter $v.DriveLetter -ErrorAction Stop } catch { $bad += "$($v.DriveLetter): $($_.Exception.Message)" }
            }
            if ($bad) { throw "Windows could not optimize every drive. $($bad -join ' ')" }
            $script:Ran['optimize'] = $true
        }
    }
}
