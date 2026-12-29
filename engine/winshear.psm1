# The engine: detect, apply, verify, record and undo catalogue entries. Windows PowerShell 5.1.
#
# Every change follows the same path (Invoke-Action): read the current state, write it to the journal, change, read again.
# Undo works from the journal alone, so it does not need the catalogue that made the change.

. ([scriptblock]::Create([IO.File]::ReadAllText("$PSScriptRoot\env.ps1")))   # first of all: see that file
Set-StrictMode -Version 1
$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSEdition -eq 'Core') { throw 'Run this with Windows PowerShell 5.1 (powershell.exe), not PowerShell 7.' }
if ([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess) { throw 'Run this with the 64-bit PowerShell.' }

$script:Root = Split-Path $PSScriptRoot
$script:Cache = @{}
$script:Notes = $null      # warnings of the action being processed
$script:Ctx = $null; $script:Said = ""

# ---------- context ----------

function Get-WinshearContext {
    <# What this PC is and who the changes are for. HKCU means the person signed in, even when elevated as another account. #>
    param([string]$UserSid)
    if ($script:Ctx -and -not $UserSid) { return $script:Ctx }
    $id = [Security.Principal.WindowsIdentity]::GetCurrent(); $shell = $null
    if (-not $UserSid) {
        $UserSid = $id.User.Value
        $session = [Diagnostics.Process]::GetCurrentProcess().SessionId
        for ($i = 0; $i -lt 5 -and -not $shell; $i++) {   # Explorer may be restarting right now
            if ($i) { Start-Sleep 1 }
            $shell = @(Get-CimInstance Win32_Process -Filter "Name='explorer.exe' AND SessionId=$session" -ErrorAction SilentlyContinue)[0]
            if (-not $session) { break }
        }
        if ($shell) {
            $owner = (Invoke-CimMethod -InputObject $shell -MethodName GetOwnerSid -ErrorAction SilentlyContinue).Sid
            if ($owner) { $UserSid = $owner }
        } elseif ($session) { Write-Warning "No desktop found in this session: per-user settings go to $($id.Name)." }
    }
    $cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    $script:Ctx = [pscustomobject]@{
        Build = [int]$cv.CurrentBuildNumber; Revision = [int]$cv.UBR; Version = [string]$cv.DisplayVersion; Edition = [string]$cv.EditionID
        Elevated = ([Security.Principal.WindowsPrincipal]$id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
        UserSid = $UserSid; SameUser = $UserSid -eq $id.User.Value
        StateDir = Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'winshear'
    }
    $script:Ctx
}

function Assert-MayWrite { if ($env:WINSHEAR_NO_APPLY) { throw 'WINSHEAR_NO_APPLY is set: this session may look but not change anything.' } }   # a person's own files need no administrator
function Assert-MayChange {
    Assert-MayWrite
    if (-not (Get-WinshearContext).Elevated) { throw 'Changing Windows needs administrator rights.' }
}

function Stop-Manual([string]$text) { $e = New-Object InvalidOperationException $text; $e.Data['manual'] = $true; throw $e }   # undo cannot do it: the person has to

function Add-Note([string]$text) { if ($null -ne $script:Notes) { $script:Notes.Add($text) } }

# ---------- native helper: open registry keys that administrators may not write ----------

function Get-ProtectedKey([Microsoft.Win32.RegistryKey]$hive, [string]$sub) {
    # Uses the backup and restore privileges administrators already hold, so no key ever changes owner or permissions.
    if (-not ('Winshear.Reg' -as [type])) {
        Add-Type -TypeDefinition @'
using System; using System.ComponentModel; using System.Runtime.InteropServices; using Microsoft.Win32; using Microsoft.Win32.SafeHandles;
namespace Winshear { public static class Reg {
  [StructLayout(LayoutKind.Sequential, Pack = 4)] struct TP { public int Count; public long Luid; public int Attr; }
  [DllImport("advapi32", SetLastError = true)] static extern bool OpenProcessToken(IntPtr p, int access, out IntPtr t);
  [DllImport("advapi32", SetLastError = true, CharSet = CharSet.Unicode)] static extern bool LookupPrivilegeValue(string s, string n, out long l);
  [DllImport("advapi32", SetLastError = true)] static extern bool AdjustTokenPrivileges(IntPtr t, bool all, ref TP n, int len, IntPtr o, IntPtr r);
  [DllImport("kernel32")] static extern IntPtr GetCurrentProcess();
  [DllImport("kernel32")] static extern bool CloseHandle(IntPtr h);
  [DllImport("advapi32", CharSet = CharSet.Unicode)] static extern int RegCreateKeyEx(SafeRegistryHandle root, string sub, int r, string c, int opt, int sam, IntPtr sec, out SafeRegistryHandle h, out int disp);
  static void Enable(string name) {
    IntPtr t; if (!OpenProcessToken(GetCurrentProcess(), 0x28, out t)) throw new Win32Exception();
    try { TP p = new TP(); p.Count = 1; p.Attr = 2;
      if (!LookupPrivilegeValue(null, name, out p.Luid) || !AdjustTokenPrivileges(t, false, ref p, 0, IntPtr.Zero, IntPtr.Zero)) throw new Win32Exception();
      int e = Marshal.GetLastWin32Error(); if (e != 0) throw new Win32Exception(e);
    } finally { CloseHandle(t); } }
  public static RegistryKey Open(RegistryKey hive, string sub) {
    Enable("SeBackupPrivilege"); Enable("SeRestorePrivilege");
    SafeRegistryHandle h; int d; int e = RegCreateKeyEx(hive.Handle, sub, 0, null, 4, 0xF003F, IntPtr.Zero, out h, out d);
    if (e != 0) throw new Win32Exception(e);
    return RegistryKey.FromHandle(h); }
} }
'@
    }
    [Winshear.Reg]::Open($hive, $sub)
}

function Test-Denied($err) {
    $e = $err.Exception
    while ($e) {
        if ($e -is [UnauthorizedAccessException] -or $e -is [Security.SecurityException] -or $e.HResult -eq -2147024891) { return $true }
        $e = $e.InnerException
    }
    $false
}

# ---------- registry ----------

function Resolve-RegPath([string]$path, [string]$sid) {
    if ($path -like 'HKLM\*') { return [pscustomobject]@{ Hive = [Microsoft.Win32.Registry]::LocalMachine; Sub = $path.Substring(5) } }
    if ($path -notlike 'HKCU\*') { throw "Unsupported registry path: $path" }
    $k = [Microsoft.Win32.Registry]::Users.OpenSubKey($sid)
    if (-not $k) { throw "The registry of user $sid is not loaded: that person must be signed in." }
    $k.Close()
    [pscustomobject]@{ Hive = [Microsoft.Win32.Registry]::Users; Sub = "$sid\$($path.Substring(5))" }
}

function Open-RegKey($r, [bool]$write) {
    try {
        if ($write) { return $r.Hive.CreateSubKey($r.Sub) }
        return $r.Hive.OpenSubKey($r.Sub)
    } catch {
        if (-not (Test-Denied $_) -or -not (Get-WinshearContext).Elevated -or (-not $write -and $env:WINSHEAR_NO_APPLY)) { throw }
        # A key we may not even read exists for sure, so opening it for writing creates nothing.
        return Get-ProtectedKey $r.Hive $r.Sub
    }
}

function ConvertTo-RegData([string]$kind, $value) {
    switch ($kind) {
        'DWord' { return [BitConverter]::ToInt32([BitConverter]::GetBytes([uint32]$value), 0) }
        'QWord' { return [BitConverter]::ToInt64([BitConverter]::GetBytes([uint64]$value), 0) }
        'MultiString' { return , [string[]]@($value) }
        { $_ -in 'Binary', 'None' } { return , [byte[]]@($value) }
        default { return [string]$value }
    }
}

function Read-RegData([Microsoft.Win32.RegistryKey]$key, [string]$name) {
    # null when the value does not exist
    if ($name -notin $key.GetValueNames()) { return $null }
    $kind = [string]$key.GetValueKind($name)
    $v = $key.GetValue($name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
    if ($kind -eq 'Unknown' -or $null -eq $v) { throw "Value '$name' has a type that cannot be saved, so it is left alone." }
    $v = switch ($kind) {
        'DWord' { [BitConverter]::ToUInt32([BitConverter]::GetBytes([int]$v), 0) }
        'QWord' { [string][BitConverter]::ToUInt64([BitConverter]::GetBytes([long]$v), 0) }   # as text: JSON numbers lose precision
        { $_ -in 'Binary', 'None', 'MultiString' } { , @($v) }
        default { [string]$v }
    }
    [pscustomobject][ordered]@{ name = $name; kind = $kind; value = $v }
}

function Read-RegTree([Microsoft.Win32.RegistryKey]$key, [int]$level = 0) {
    if ($level -gt 14) { throw 'This key is nested too deep to be saved, so it is left alone.' }   # ConvertTo-Json cuts deeper trees without a word
    # ponytail: permissions of the deleted keys are not saved; they come back with inherited ones. Save the SDDL if an entry ever needs it.
    [pscustomobject][ordered]@{
        values = @($key.GetValueNames() | ForEach-Object { Read-RegData $key $_ })
        keys   = @($key.GetSubKeyNames() | ForEach-Object {
            $s = $key.OpenSubKey($_)
            try { [pscustomobject][ordered]@{ name = $_; tree = Read-RegTree $s ($level + 1) } } finally { $s.Close() }
        })
    }
}

function Write-RegTree([Microsoft.Win32.RegistryKey]$key, $tree) {
    foreach ($v in $tree.values) { $key.SetValue($v.name, (ConvertTo-RegData $v.kind $v.value), [Microsoft.Win32.RegistryValueKind]$v.kind) }
    foreach ($k in $tree.keys) { $s = $key.CreateSubKey($k.name); try { Write-RegTree $s $k.tree } finally { $s.Close() } }
}

function Get-FirstMissingKey($r) {
    # The highest key on the path that does not exist: undo removes from here down what the change had to create.
    $p = ''
    foreach ($part in $r.Sub.Split('\')) {
        $p = if ($p) { "$p\$part" } else { $part }
        try { $k = $r.Hive.OpenSubKey($p) } catch { if (Test-Denied $_) { continue }; throw }
        if (-not $k) { return $p }
        $k.Close()
    }
    $null
}

function Remove-CreatedKeys($r, [string]$from) {
    # Removes only keys that are empty, from the leaf up to $from.
    $p = $r.Sub
    while ($p.Length -ge $from.Length -and "$p\" -like "$([Management.Automation.WildcardPattern]::Escape($from))\*") {
        $k = $r.Hive.OpenSubKey($p)
        if ($k) { $busy = $k.SubKeyCount + $k.ValueCount; $k.Close(); if ($busy) { return }; try { $r.Hive.DeleteSubKey($p, $false) } catch { if (Test-Denied $_) { return }; throw } }   # UCPD keeps its keys; an empty one does nothing
        $i = $p.LastIndexOf('\'); if ($i -lt 0) { return }; $p = $p.Substring(0, $i)
    }
}

# ---------- local group policy ----------
# From build 26300 a Windows driver (UCPD) lets only Windows itself write some policies, such as the widgets one. The way Microsoft gives an administrator
# is the policy file that gpedit edits, and that is what this does. Format: https://learn.microsoft.com/en-us/previous-versions/windows/desktop/policy/registry-policy-file-format

function Read-PolicyFile([string]$file) {
    # one item per setting: key, name and the bytes as they are
    if (-not [IO.File]::Exists($file)) { return }
    $b = [IO.File]::ReadAllBytes($file); $u = [Text.Encoding]::Unicode; $i = 8
    if ($b.Length -lt 8 -or [BitConverter]::ToUInt32($b, 0) -ne 0x67655250 -or [BitConverter]::ToUInt32($b, 4) -ne 1) { throw "$file is not a policy file, so it was left alone." }
    while ($i -lt $b.Length) {
        $from = $i; $i += 2; $text = @()   # "["
        foreach ($n in 1, 2) { $z = $i; while ($b[$z] -or $b[$z + 1]) { $z += 2 }; $text += $u.GetString($b, $i, $z - $i); $i = $z + 4 }   # text, zero, ";"
        $i += 12 + [BitConverter]::ToInt32($b, $i + 6) + 2   # type ";" size ";" data "]"
        if ($i -gt $b.Length -or $u.GetString($b, $i - 2, 2) -ne ']') { throw "$file is not a policy file, so it was left alone." }
        [pscustomobject]@{ key = $text[0]; name = $text[1]; bytes = [byte[]]$b[$from..($i - 1)] }
    }
}

function Get-PolicyEntry([string]$key, [string]$name) { @(Read-PolicyFile "$env:SystemRoot\System32\GroupPolicy\Machine\Registry.pol" | Where-Object { $_.key -eq $key -and $_.name -eq $name })[0] }
function New-PolicyEntry([string]$key, [string]$name, [uint32]$value) {
    $u = [Text.Encoding]::Unicode; $sep = $u.GetBytes(';')
    , [byte[]]($u.GetBytes("[$key`0;$name`0;") + [BitConverter]::GetBytes([uint32]4) + $sep + [BitConverter]::GetBytes([uint32]4) + $sep + [BitConverter]::GetBytes($value) + $u.GetBytes(']'))
}
function Write-Whole([string]$file, [byte[]]$bytes) {
    # the new file takes the place of the old one in one step: a power cut leaves one of the two, never half
    $new = "$file.$([guid]::NewGuid().ToString('N'))"; [IO.File]::WriteAllBytes($new, $bytes)
    if ([IO.File]::Exists($file)) { [IO.File]::Replace($new, $file, "$new.old"); [IO.File]::Delete("$new.old") } else { [IO.File]::Move($new, $file) }
}
function Set-PolicyFile([string]$key, [string]$name, $entry) {
    # $entry: its bytes, or null to take the setting out. Everybody else's settings stay byte by byte.
    # ponytail: no lock against gpedit saving in the same instant; EnterCriticalPolicySection if that ever happens to somebody
    $dir = "$env:SystemRoot\System32\GroupPolicy"; $file = "$dir\Machine\Registry.pol"; $ini = "$dir\gpt.ini"
    $put = $null -ne $entry
    $parts = @(foreach ($x in Read-PolicyFile $file) { if ($x.key -ne $key -or $x.name -ne $name) { $x } elseif ($put) { [pscustomobject]@{ bytes = $entry }; $put = $false } })   # in its place
    if ($put) { $parts += [pscustomobject]@{ bytes = $entry } }
    $m = New-Object IO.MemoryStream; $w = New-Object IO.BinaryWriter $m
    $w.Write([uint32]0x67655250); $w.Write([uint32]1); foreach ($x in $parts) { $w.Write([byte[]]$x.bytes) }; $w.Flush()
    [void][IO.Directory]::CreateDirectory("$dir\Machine")
    # Windows reads the file again only when the version of the machine half (the low 16 bits) changes; 0 would mean "nothing here"
    $ansi = [Text.Encoding]::Default; $text = if ([IO.File]::Exists($ini)) { [IO.File]::ReadAllText($ini, $ansi) } else { "[General]`r`n" }
    $v = if ($text -match '(?im)^\s*Version\s*=\s*(\d+)') { [uint32]$Matches[1] } else { [uint32]0 }
    $low = (($v -band 0xFFFF) + 1) -band 0xFFFF; if (-not $low) { $low = 1 }; $v = ($v -band 0xFFFF0000L) -bor $low
    $text = if ($text -match '(?im)^\s*Version\s*=') { $text -replace '(?im)^\s*Version\s*=\s*\d+', "Version=$v" } else { $text.TrimEnd() + "`r`nVersion=$v`r`n" }
    $ext = '[{35378EAC-683F-11D2-A89A-00C04FBBCFA2}{D02B1F72-3407-48AE-BA88-E8213C6761F1}]'   # "this policy has registry settings"
    if ($text -notmatch '(?im)^\s*gPCMachineExtensionNames\s*=') { $text = $text.TrimEnd() + "`r`ngPCMachineExtensionNames=$ext`r`n" }
    elseif ($text -notlike "*{35378EAC-683F-11D2-A89A-00C04FBBCFA2}*") { $text = $text -replace '(?im)^(\s*gPCMachineExtensionNames\s*=)', "`$1$ext" }
    Write-Whole $file $m.ToArray(); Write-Whole $ini $ansi.GetBytes($text)
}
function Update-Policy { [void](Invoke-Program "$env:SystemRoot\System32\gpupdate.exe" '/target:computer', '/wait:90' 120) }

# What each setting held in the file before we touched it: StateDir\policy.json. Undo changes the file only for what is noted here.
function Read-PolicyNotes { $f = Join-Path (Get-WinshearContext).StateDir 'policy.json'; if ([IO.File]::Exists($f)) { [IO.File]::ReadAllText($f) | ConvertFrom-Json | ForEach-Object { $_ } } }
function Write-PolicyNotes($notes) { Write-Whole (Join-Path (Initialize-StateDir) 'policy.json') ([Text.Encoding]::UTF8.GetBytes((ConvertTo-Json @($notes) -Compress))) }

function Set-LocalPolicy([string]$key, [string]$name, [uint32]$value) {
    $old = Get-PolicyEntry $key $name; $notes = @(Read-PolicyNotes)
    if (-not @($notes | Where-Object { $_.key -eq $key -and $_.name -eq $name }).Count) { Write-PolicyNotes @($notes + [pscustomobject]@{ key = $key; name = $name; old = $(if ($old) { [Convert]::ToBase64String($old.bytes) }) }) }
    try {
        Set-PolicyFile $key $name (New-PolicyEntry $key $name $value); Update-Policy; $end = [DateTime]::UtcNow.AddSeconds(15)
        while ($true) {
            $k = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($key); $now = if ($k) { $k.GetValue($name); $k.Close() }
            if ($null -ne $now -and [BitConverter]::ToUInt32([BitConverter]::GetBytes([int]$now), 0) -eq $value) { return }
            if ([DateTime]::UtcNow -gt $end) { throw 'It took too long' }; Start-Sleep 1
        }
    } catch {
        # or it would arrive by itself later, with nobody knowing
        $why = $_.Exception.Message
        Set-PolicyFile $key $name $(if ($old) { $old.bytes }); Write-PolicyNotes $notes
        throw "Windows did not take the policy, so the policy file was left as it was ($why)."
    }
}
function Undo-LocalPolicy([string]$key, [string]$name) {
    $notes = @(Read-PolicyNotes); $mine = @($notes | Where-Object { $_.key -eq $key -and $_.name -eq $name })[0]; if (-not $mine) { return }
    Set-PolicyFile $key $name $(if ($mine.old) { [Convert]::FromBase64String($mine.old) }); Update-Policy
    Write-PolicyNotes @($notes | Where-Object { $_.key -ne $key -or $_.name -ne $name })
}

function Test-PolicyPath($a) { $a.path -like 'HKLM\SOFTWARE\Policies\*' }

$RegistryType = @{
    Drift = $true
    Read  = {
        param($a, $sid)
        $r = Resolve-RegPath $a.path $sid
        $k = Open-RegKey $r $false
        try {
            if ($a.op -eq 'deleteKey') {
                $core = [ordered]@{ tree = $(if ($k) { Read-RegTree $k }) }
                return [pscustomobject]@{ core = [pscustomobject]$core }
            }
            if (-not $k -and $a.needsKey) { return [pscustomobject]@{ core = [pscustomobject]@{ present = $false }; noKey = $true } }
            $v = if ($k) { Read-RegData $k $a.name }
            [pscustomobject]@{
                core    = [pscustomobject][ordered]@{ present = [bool]$v; kind = $v.kind; value = $v.value }
                created = $(if (-not $k) { Get-FirstMissingKey $r })
            }
        } finally { if ($k) { $k.Close() } }
    }
    Test  = {
        param($a, $s)
        if ($a.op -eq 'deleteKey') { return $(if ($s.core.tree) { 'off' } else { 'on' }) }
        if ($s.noKey) { return 'absent' }
        if ($a.op -eq 'delete') { return $(if ($s.core.present) { 'off' } else { 'on' }) }
        if (-not $s.core.present -or $s.core.kind -ne $a.kind) { return 'off' }
        if ((@($s.core.value) -join "`0") -ceq (@($a.value) -join "`0")) { 'on' } else { 'off' }
    }
    Set   = {
        param($a, $s, $sid)
        $r = Resolve-RegPath $a.path $sid
        if ($a.op -eq 'deleteKey') { $r.Hive.DeleteSubKeyTree($r.Sub, $false); return }
        if (Test-PolicyPath $a) {
            # What the policy file says wins sooner or later, so another value there has to change there
            $there = try { Get-PolicyEntry $r.Sub $a.name } catch { $null }
            if ($there -and ($a.op -or $a.kind -ne 'DWord')) { throw 'It is set in the local policy editor (gpedit). Change it there.' }
            if ($there -and [Convert]::ToBase64String($there.bytes) -ne [Convert]::ToBase64String((New-PolicyEntry $r.Sub $a.name $a.value))) { Set-LocalPolicy $r.Sub $a.name $a.value; return }
        }
        $k = Open-RegKey $r $true
        try {
            if ($a.op -eq 'delete') { $k.DeleteValue($a.name, $false) }
            else { $k.SetValue($a.name, (ConvertTo-RegData $a.kind $a.value), [Microsoft.Win32.RegistryValueKind]$a.kind) }
        } catch {
            if (-not (Test-Denied $_) -or -not (Test-PolicyPath $a) -or $a.op -or $a.kind -ne 'DWord') { throw }
            Set-LocalPolicy $r.Sub $a.name $a.value
        } finally { $k.Close() }
    }
    Undo  = {
        param($a, $s, $sid)
        $r = Resolve-RegPath $a.path $sid
        if ($a.op -eq 'deleteKey') {
            if (-not $s.core.tree) { return }
            $k = Open-RegKey $r $true
            try { Write-RegTree $k $s.core.tree } finally { $k.Close() }
            return
        }
        if (Test-PolicyPath $a) { Undo-LocalPolicy $r.Sub $a.name }   # only if it went through the policy file
        if ($s.core.present) {
            if (Test-SameState $s (& $RegistryType.Read $a $sid)) { return }
            $k = Open-RegKey $r $true
            try { $k.SetValue($a.name, (ConvertTo-RegData $s.core.kind $s.core.value), [Microsoft.Win32.RegistryValueKind]$s.core.kind) } finally { $k.Close() }
        } else {
            $k = Open-RegKey $r $false
            if ($k -and $a.name -notin $k.GetValueNames()) { $k.Close(); $k = $null }
            if ($k) {
                $k.Close(); $k = Open-RegKey $r $true
                try { $k.DeleteValue($a.name, $false) } finally { $k.Close() }
            }
            if ($s.created) { Remove-CreatedKeys $r $s.created }
        }
    }
}

# ---------- services ----------

$StartNames = @{ 0 = 'Boot'; 1 = 'System'; 2 = 'Automatic'; 3 = 'Manual'; 4 = 'Disabled' }

function Read-Service([string]$name) {
    $k = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SYSTEM\CurrentControlSet\Services\$name")
    if (-not $k) { return $null }
    try {
        $start = $k.GetValue('Start')
        if ($null -eq $start) { return $null }
        $s = $StartNames[[int]$start]
        if ($s -eq 'Automatic' -and $k.GetValue('DelayedAutostart') -eq 1) { $s = 'AutomaticDelayed' }
        [pscustomobject]@{ Startup = $s; PerUser = ([int]$k.GetValue('Type') -band 0x40) -ne 0 -and ([int]$k.GetValue('Type') -band 0x80) -eq 0 }
    } finally { $k.Close() }
}

function Get-ServiceInstances([string]$name) {
    # Per-user services run as copies named <template>_<id>, one set per signed-in person.
    $k = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SYSTEM\CurrentControlSet\Services')
    try { @($k.GetSubKeyNames() | Where-Object { $_ -match "^$([regex]::Escape($name))_[0-9a-f]{3,}$" }) } finally { $k.Close() }
}

function Set-ServiceStartup([string]$name, [string]$startup) {
    $word = @{ Boot = 'boot'; System = 'system'; Automatic = 'auto'; AutomaticDelayed = 'delayed-auto'; Manual = 'demand'; Disabled = 'disabled' }[$startup]
    $out = & "$env:SystemRoot\System32\sc.exe" config $name start= $word
    if ($LASTEXITCODE -eq 0) { return }
    if ($LASTEXITCODE -ne 5) { throw "sc.exe config $name failed ($LASTEXITCODE): $(($out | Out-String).Trim())" }
    # The service manager refuses for services with their own permissions; the registry is what counts from the next start on.
    $k = Get-ProtectedKey ([Microsoft.Win32.Registry]::LocalMachine) "SYSTEM\CurrentControlSet\Services\$name"
    try {
        $n = @{ Boot = 0; System = 1; Automatic = 2; AutomaticDelayed = 2; Manual = 3; Disabled = 4 }[$startup]
        $k.SetValue('Start', $n, 'DWord')
        if ($startup -eq 'AutomaticDelayed') { $k.SetValue('DelayedAutostart', 1, 'DWord') } elseif ($startup -eq 'Automatic') { $k.DeleteValue('DelayedAutostart', $false) }
    } finally { $k.Close() }
    Add-Note "$name`: takes effect after a restart"
}

function Get-ServiceObject([string]$name) { try { $s = New-Object ServiceProcess.ServiceController $name; [void]$s.Status; $s } catch { $null } }

function Stop-ServiceTree([string]$name) {
    $s = Get-ServiceObject $name
    if (-not $s -or $s.Status -eq 'Stopped') { return }
    try {
        foreach ($d in $s.DependentServices) { if ($d.Status -ne 'Stopped') { Stop-ServiceTree $d.ServiceName } }
        if ($s.Status -ne 'StopPending') { $s.Stop() }
        $s.WaitForStatus('Stopped', [TimeSpan]::FromSeconds(8))
    } catch { Add-Note "$name`: still running until the next restart" }
}

$ServiceType = @{
    Drift = $true
    Read  = {
        param($a)
        $s = Read-Service $a.name
        $run = Get-ServiceObject $a.name
        [pscustomobject]@{
            core    = [pscustomobject][ordered]@{ startup = $s.Startup }
            running = @(@($run) + @(if ($s.PerUser) { Get-ServiceInstances $a.name | ForEach-Object { Get-ServiceObject $_ } }) |
                Where-Object { $_ -and $_.Status -eq 'Running' } | ForEach-Object { $_.ServiceName })
            depends = @(if ($run) { $run.DependentServices | Where-Object { $_.Status -eq 'Running' } | ForEach-Object { $_.ServiceName } })
        }
    }
    Test  = {
        param($a, $s)
        if (-not $s.core.startup) { 'absent' } elseif ($s.core.startup -eq $a.startup) { 'on' } else { 'off' }
    }
    Set   = {
        param($a)
        Set-ServiceStartup $a.name $a.startup
        if ((Read-Service $a.name).PerUser) {
            foreach ($i in Get-ServiceInstances $a.name) { try { Set-ServiceStartup $i $a.startup } catch { Add-Note "$i`: changes at the next sign-in" } }
        }
        if ($a.startup -eq 'Disabled') {
            Stop-ServiceTree $a.name
            if ((Read-Service $a.name).PerUser) { foreach ($i in Get-ServiceInstances $a.name) { Stop-ServiceTree $i } }
        }
    }
    Undo  = {
        param($a, $s)
        if (-not $s.core.startup) { return }
        Set-ServiceStartup $a.name $s.core.startup
        if ((Read-Service $a.name).PerUser) { foreach ($i in Get-ServiceInstances $a.name) { try { Set-ServiceStartup $i $s.core.startup } catch { Add-Note "$i`: changes at the next sign-in" } } }
        foreach ($n in @($s.running) + @($s.depends)) {
            $c = Get-ServiceObject $n; if (-not $c) { continue }
            try { if ($c.Status -ne 'Running') { $c.Start(); $c.WaitForStatus('Running', [TimeSpan]::FromSeconds(8)) } } catch { Add-Note "$n`: starts again after a restart" }
        }
    }
}

# ---------- scheduled tasks ----------

function Get-TaskFolder([string]$path) {
    if (-not $script:Cache.Scheduler) { $script:Cache.Scheduler = New-Object -ComObject Schedule.Service; $script:Cache.Scheduler.Connect() }
    $p = $path.TrimEnd('\'); if (-not $p) { $p = '\' }
    try { $script:Cache.Scheduler.GetFolder($p) } catch { $null }   # no such folder
}

function Invoke-AsSystem([string]$exe, [string]$arguments, [string]$user, [int]$seconds = 60) {
    # Some of Windows' own tasks only obey SYSTEM. Runs one command as SYSTEM through a task of our own that is deleted right after.
    # With $user (the SID of someone signed in) it runs as that person instead, without administrator rights.
    $name = "winshear-$([guid]::NewGuid().ToString('N'))"
    $root = Get-TaskFolder '\'
    $d = $script:Cache.Scheduler.NewTask(0)
    if ($user) { $d.Principal.UserId = $user; $d.Principal.LogonType = 3; $d.Principal.RunLevel = 0 } else { $d.Principal.UserId = 'S-1-5-18'; $d.Principal.RunLevel = 1 }
    $d.Settings.DisallowStartIfOnBatteries = $false; $d.Settings.StopIfGoingOnBatteries = $false; $d.Settings.ExecutionTimeLimit = "PT$($seconds + 60)S"
    $x = $d.Actions.Create(0); $x.Path = $exe; $x.Arguments = $arguments
    $t = $root.RegisterTaskDefinition($name, $d, 6, $null, $null, $(if ($user) { 3 } else { 5 }))
    try {
        [void]$t.Run($null)
        $end = [DateTime]::UtcNow.AddSeconds($seconds)
        do { Start-Sleep -Milliseconds 200; $r = $t.LastTaskResult } while ([DateTime]::UtcNow -lt $end -and ($t.State -eq 4 -or $r -in 267011, 267009))
        if ($r -ne 0) { throw "As $(if ($user) { 'the signed-in user' } else { 'SYSTEM' }), $exe ended with code $r" }
    } finally {
        # Deleting a task does not end what it runs: left alone, a slow one would make its change after we had written down that nothing changed
        if ($t.State -eq 4) { try { $t.Stop(0) } catch { }; for ($i = 0; $i -lt 50 -and $t.State -eq 4; $i++) { Start-Sleep -Milliseconds 200 } }
        $root.DeleteTask($name, 0)
    }
}

function Set-TaskEnabled([string]$path, [string]$name, [bool]$enabled) {
    $t = (Get-TaskFolder $path).GetTask($name)
    try { $t.Enabled = $enabled } catch {
        if (-not (Test-Denied $_)) { throw }
        # schtasks reports an error for tasks with internal triggers although it does the change, so the task itself is asked.
        $e = $null; try { Invoke-AsSystem "$env:SystemRoot\System32\schtasks.exe" "/Change /TN `"$path$name`" $(if ($enabled) { '/ENABLE' } else { '/DISABLE' })" } catch { $e = $_ }
        if ((Get-TaskFolder $path).GetTask($name).Enabled -ne $enabled) { throw $(if ($e) { $e } else { 'Windows did not accept the change' }) }
    }
}

$TaskType = @{
    Read = {
        param($a)
        $f = Get-TaskFolder $a.path
        $items = @(if ($f) { foreach ($t in $f.GetTasks(1)) { if ($t.Name -like $a.name) { [pscustomobject][ordered]@{ name = $t.Name; enabled = [bool]$t.Enabled } } } })
        [pscustomobject]@{ core = [pscustomobject][ordered]@{ items = @($items | Sort-Object name) } }
    }
    Test = { param($a, $s) if (-not @($s.core.items).Count) { 'absent' } elseif (@($s.core.items | Where-Object { $_.enabled }).Count) { 'off' } else { 'on' } }
    Set  = {
        param($a, $s)
        foreach ($i in $s.core.items) { if ($i.enabled) { try { Set-TaskEnabled $a.path $i.name $false } catch { Add-Note "$($i.name): $($_.Exception.Message)" } } }
    }
    Undo = {
        param($a, $s)
        $f = Get-TaskFolder $a.path
        $names = @(if ($f) { foreach ($t in $f.GetTasks(1)) { $t.Name } })
        foreach ($i in $s.core.items) {
            if (-not $i.enabled) { continue }
            if ($i.name -in $names) { try { Set-TaskEnabled $a.path $i.name $true } catch { Add-Note "$($i.name): $($_.Exception.Message)" } } else { Add-Note "$($i.name): the task no longer exists" }
        }
    }
    # Back when every task that was enabled and still exists is enabled again.
    Back = {
        param($a, $s, $now)
        $off = @($now.core.items | Where-Object { -not $_.enabled } | ForEach-Object { $_.name })
        -not @($s.core.items | Where-Object { $_.enabled -and $_.name -in $off }).Count
    }
}

# ---------- Store apps ----------

$AppxStore = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Appx\AppxAllUserStore'

function Get-AppxCache {
    if (-not $script:Cache.Appx) {
        $all = (Get-WinshearContext).Elevated
        $script:Cache.Appx = @(Get-AppxPackage -AllUsers:$all | Where-Object { -not $_.IsFramework -and -not $_.IsResourcePackage } | ForEach-Object {
            $users = if ($all) { @($_.PackageUserInformation | Where-Object { [string]$_.InstallState -eq 'Installed' -and $_.UserSecurityId.Sid -ne 'S-1-5-18' } | ForEach-Object { $_.UserSecurityId.Sid }) } else { @((Get-WinshearContext).UserSid) }
            [pscustomobject]@{ Name = $_.Name; Full = $_.PackageFullName; Family = $_.PackageFamilyName; Location = $_.InstallLocation; Users = $users; Kept = [bool]$_.NonRemovable }
        })
        $script:Cache.Prov = @(if ($all) { Get-AppxProvisionedPackage -Online | ForEach-Object { [pscustomobject]@{ Name = $_.DisplayName; Full = $_.PackageName } } })
    }
    $script:Cache
}

function Get-Winget {
    # From the protected install folder, not through PATH: that alias lives where the user's own programs can write.
    $p = @(Get-AppxPackage Microsoft.DesktopAppInstaller | Where-Object { $_.PackageFamilyName -eq 'Microsoft.DesktopAppInstaller_8wekyb3d8bbwe' -and $_.InstallLocation -like "$env:ProgramFiles\WindowsApps\*" } | ForEach-Object { Join-Path $_.InstallLocation 'winget.exe' } | Where-Object { Test-Path -LiteralPath $_ })
    if ($p) { $p[0] }
}

function Invoke-Winget([string[]]$arguments) {
    # -> its code. On a new PC App Installer updates itself while this works, and the program moves: it is looked for every time
    for ($i = 0; ; $i++) {
        try { $script:Said = & (Get-Winget) $arguments | Out-String; return $LASTEXITCODE } catch { if ($i -ge 5) { throw }; Start-Sleep 5; Clear-AppxCache }
    }
}
function Install-StoreApp([string]$id) {
    $a = 'install', '--id', $id, '--source', 'msstore', '--accept-package-agreements', '--accept-source-agreements', '--silent', '--disable-interactivity'
    $code = Invoke-Winget $a
    # The winget a new Windows brings expects a certificate the Store no longer uses (0x8A15005E). Its own setting for that, only while this lasts;
    # the connection is still checked by Windows and the packages by their signature.
    if ($code -eq -1978335138) {
        [void](Invoke-Winget 'settings', 'export'); $was = $script:Said -match '"BypassCertificatePinningForMicrosoftStore"\s*:\s*true'
        if (-not $was) { [void](Invoke-Winget 'settings', '--enable', 'BypassCertificatePinningForMicrosoftStore'); Add-Note "While it installed, winget's extra check of the Store certificate was off" }
        try { $code = Invoke-Winget $a } finally { if (-not $was) { [void](Invoke-Winget 'settings', '--disable', 'BypassCertificatePinningForMicrosoftStore') } }
    }
    if ($code -eq -1978335212) { Start-Sleep 10; $code = Invoke-Winget $a }   # "not found": also what it says while its list is being renewed
    $code
}

function Clear-AppxCache { $script:Cache.Remove('Appx'); $script:Cache.Remove('Prov'); $script:Cache.Remove('Links') }

# A shortcut on the desktop to a Store app that is gone does nothing, and from the next restart Windows draws it as a blank page.
# Such a shortcut goes with its app, its content goes to the journal, and undo writes it again. Both with the person's own rights.
function Get-AppLink([string]$sid) {
    # A shortcut to a Store app has the family name of the app and a "!" inside. Read as bytes: nothing in it is opened or followed
    if ($null -eq $script:Cache.Links) {
        $home0 = Get-UserProfile $sid; $desk = (Read-UserValue $sid 'Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders' 'Desktop') -replace '(?i)%USERPROFILE%', $home0.Replace('$', '$$')
        $files = @(if ($desk -match '^[A-Za-z]:\\') { try { (New-Object IO.DirectoryInfo $desk).GetFiles('*.lnk') } catch { } })   # not on the network: this may be another account, an administrator
        $script:Cache.Links = @(foreach ($f in $files) {
            if ($f.Length -lt 2 -or $f.Length -gt 8KB -or [int]$f.Attributes -band 0x441000) { continue }   # 8 KB: it has to fit in a command line, twice encoded. 0x441000: only in the cloud
            try {
                if ($f.Attributes -band [IO.FileAttributes]::ReparsePoint -and (Get-Item -LiteralPath $f.FullName -Force).LinkType) { continue }   # OneDrive marks its files this way too, and those are not links
                $b = [IO.File]::ReadAllBytes($f.FullName)
                [pscustomobject]@{ path = $f.FullName; data = [Convert]::ToBase64String($b); text = [Text.Encoding]::Unicode.GetString($b) + [Text.Encoding]::Unicode.GetString($b, 1, $b.Length - 1) }   # the name may start at an odd byte
            } catch { }
        })
    }
    $script:Cache.Links
}
function ConvertTo-Quoted([string]$s) { "'$([Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent($s))'" }   # PowerShell also takes typographic quotes as the end of a text
function Remove-AppLink($links, [string]$sid) {
    if (-not @($links | Where-Object { $_ }).Count) { return }
    foreach ($l in $links) { try { Invoke-AsUser "[IO.File]::Delete($(ConvertTo-Quoted $l.path))" $sid } catch { Add-Note 'Its shortcut stays on the desktop' } }
    $script:Cache.Remove('Links')
}
function Restore-AppLink($links, [string]$sid) {
    $bad = $null
    foreach ($l in @($links | Where-Object { $_ })) { try { Invoke-AsUser "`$f = $(ConvertTo-Quoted $l.path); if (-not [IO.File]::Exists(`$f)) { [IO.File]::WriteAllBytes(`$f, [Convert]::FromBase64String($(ConvertTo-Quoted $l.data))) }" $sid } catch { $bad = $_ } }
    $script:Cache.Remove('Links'); if ($bad) { throw $bad }   # after trying them all
}

function Remove-SystemApp($p) {
    # Windows refuses to remove its own apps unless the package is marked as at the end of its life for that user.
    # The marks are removed again afterwards: the removal stays.
    $keys = @($p.Users) + 'S-1-5-18' | Select-Object -Unique | ForEach-Object { "$AppxStore\EndOfLife\$_\$($p.Full)" }
    foreach ($k in $keys) { (Open-RegKey ([pscustomobject]@{ Hive = [Microsoft.Win32.Registry]::LocalMachine; Sub = $k }) $true).Close() }
    try { Remove-AppxPackage -Package $p.Full -AllUsers }
    finally { foreach ($k in $keys) { try { [Microsoft.Win32.Registry]::LocalMachine.DeleteSubKeyTree($k, $false) } catch { Add-Note "left behind: HKLM\$k" } } }
}

$AppxType = @{
    Read = {
        param($a, $sid)
        $c = Get-AppxCache
        $apps = @($c.Appx | Where-Object { $_.Name -like $a.name -and @($_.Users).Count })
        $prov = @($c.Prov | Where-Object { $_.Name -like $a.name })
        [pscustomobject]@{
            core     = [pscustomobject][ordered]@{ apps = @($apps | ForEach-Object { $_.Family } | Sort-Object -Unique); provisioned = @($prov | ForEach-Object { $_.Name } | Sort-Object -Unique) }
            packages = $apps; prov = $prov
            links = @(if ($apps) { foreach ($l in Get-AppLink $sid) { if (@($apps | Where-Object { $l.text.IndexOf("$($_.Family)!", [StringComparison]::OrdinalIgnoreCase) -ge 0 }).Count) { [pscustomobject]@{ path = $l.path; data = $l.data } } } })
        }
    }
    Test = { param($a, $s) if (@($s.core.apps).Count + @($s.core.provisioned).Count) { 'off' } else { 'on' } }
    Set  = {
        param($a, $s, $sid)
        try {
            foreach ($p in $s.prov) { Remove-AppxProvisionedPackage -Online -PackageName $p.Full | Out-Null }
            foreach ($p in $s.packages) { if ($p.Kept -and $a.system) { Remove-SystemApp $p } else { Remove-AppxPackage -Package $p.Full -AllUsers } }
        } finally { Clear-AppxCache }
        if (-not @((Get-AppxCache).Appx | Where-Object { $_.Family -in $s.core.apps -and @($_.Users).Count }).Count) { Remove-AppLink $s.links $sid }
    }
    Undo = {
        param($a, $s, $sid)
        $left = @()   # what only the person can do; said at the end, so one app does not keep the others from coming back
        try { Restore-AppLink $s.links $sid } catch { $left += 'Its shortcut could not be put back on the desktop' }   # first: it works again once the app is there, whoever installs it
        $here = @((Get-AppxCache).Appx | Where-Object { @($_.Users).Count } | ForEach-Object { $_.Family })
        if (-not (Get-WinshearContext).SameUser -and @($s.packages | Where-Object { $_.Family -notin $here }).Count) { throw 'Apps can only be put back from the account that uses them: sign in with it, or reinstall them from the Store.' }
        $link = if ($a.storeId) { "https://apps.microsoft.com/detail/$($a.storeId)" } else { 'the Store' }
        try {
            foreach ($p in $s.packages) {
                try { [Microsoft.Win32.Registry]::LocalMachine.DeleteSubKeyTree("$AppxStore\Deprovisioned\$($p.Family)", $false) } catch { Add-Note "$($p.Name): Windows still remembers it as removed" }
                foreach ($u in @($p.Users) + 'S-1-5-18') { try { [Microsoft.Win32.Registry]::LocalMachine.DeleteSubKeyTree("$AppxStore\EndOfLife\$u\$($p.Full)", $false) } catch { } }
                if ($p.Family -in $here) { continue }
                $manifest = if ($p.Location) { Join-Path $p.Location 'AppxManifest.xml' }
                if ($manifest -and (Test-Path -LiteralPath $manifest)) { Add-AppxPackage -Register $manifest -DisableDevelopmentMode; continue }
                if (-not $a.storeId) { $left += "$($p.Name): its files are gone and it is not in the Store. It comes back with a Windows repair install."; continue }
                if (-not (Get-Winget)) { $left += "$($p.Name): install it by hand from $link"; continue }
                $code = Install-StoreApp $a.storeId
                if ($code) { $left += "$($p.Name): the Store could not install it (code $code). Link: $link" }
                else { $end = [DateTime]::UtcNow.AddSeconds(90); while (-not @(Get-AppxPackage $p.Name).Count -and [DateTime]::UtcNow -lt $end) { Start-Sleep 3 } }   # some, like Teams, arrive a little after their installer ends
            }
            if (@($s.prov).Count) { Add-Note 'Installed again for this user only; new users will not get it' }
            $me = (Get-WinshearContext).UserSid
            if (@($s.packages | Where-Object { @($_.Users | Where-Object { $_ -ne $me }).Count }).Count) { $left += "$($a.name): other accounts on this PC had it too. Each has to install it from $link" }
            if ($left) { Stop-Manual ($left -join "`n") }
        } finally { Clear-AppxCache }
    }
    Back = { param($a, $s, $now) -not @($s.core.apps | Where-Object { $_ -notin $now.core.apps }).Count }
}

# ---------- Windows capabilities and optional features ----------

function Add-Capability([string[]]$names) {
    # In one request: Windows plans, downloads and patches per request, and that is what takes minutes
    $a = @('/Online', '/English', '/NoRestart', '/Quiet', '/Add-Capability') + @($names | ForEach-Object { "/CapabilityName:$_" }); $dism = "$env:SystemRoot\System32\Dism.exe"
    try { $code = Invoke-Program $dism $a 10800 0, 3010 } catch {
        # Windows Update keeps believing it is blocked for a while after the policy is gone: starting it again can be enough
        Restart-Service wuauserv -Force -ErrorAction SilentlyContinue; Start-Sleep 5
        try { $code = Invoke-Program $dism $a 10800 0, 3010 } catch { throw "Windows Update did not give it back. Restart the PC and undo again: it stays in the list. $($_.Exception.Message)" }
    }
    if ($code -eq 3010) { foreach ($n in $names) { Add-Note "$n`: finishes after a restart" } }
}

$CapabilityType = @{
    Read = {
        param($a)
        if (-not (Get-WinshearContext).Elevated) { return [pscustomobject]@{ core = $null } }
        if (-not $script:Cache.Caps) { $script:Cache.Caps = @(Get-WindowsCapability -Online -LimitAccess | ForEach-Object { [pscustomobject]@{ Name = $_.Name; State = [string]$_.State } }) }
        $items = @($script:Cache.Caps | Where-Object { $_.Name -like "$($a.name)~*" -and $_.State -in 'Installed', 'InstallPending' } | ForEach-Object { $_.Name } | Sort-Object)
        [pscustomobject]@{ core = [pscustomobject][ordered]@{ installed = $items } }
    }
    Test = { param($a, $s) if (-not $s.core) { 'unknown' } elseif (@($s.core.installed).Count) { 'off' } else { 'on' } }
    Set  = {
        param($a, $s)
        try { foreach ($n in $s.core.installed) { if ((Remove-WindowsCapability -Online -Name $n).RestartNeeded) { Add-Note "$n`: finishes after a restart" } } } finally { $script:Cache.Remove('Caps'); $script:Cache.Remove('Feats') }   # some features live inside a capability
    }
    Undo = {
        param($a, $s)
        $own = @($s.core.installed); if (-not $own.Count) { return }
        $all = @($own + $script:Together | Where-Object { $_ } | Select-Object -Unique); $script:Together = @()
        try { try { Add-Capability $all } catch { if ($all.Count -eq $own.Count) { throw }; Add-Capability $own } } finally { $script:Cache.Remove('Caps'); $script:Cache.Remove('Feats') }   # some features live inside a capability
    }
}

$FeatureType = @{
    Read = {
        param($a)
        if ((Get-WinshearContext).Elevated) {
            if (-not $script:Cache.Feats) { $h = @{}; Get-WindowsOptionalFeature -Online | ForEach-Object { $h[$_.FeatureName] = [string]$_.State }; $script:Cache.Feats = $h }
            $s = $script:Cache.Feats[$a.name]
        } else {
            if (-not $script:Cache.FeatsCim) { $h = @{}; Get-CimInstance Win32_OptionalFeature | ForEach-Object { $h[$_.Name] = @{ 1 = 'Enabled'; 2 = 'Disabled' }[[int]$_.InstallState] }; $script:Cache.FeatsCim = $h }
            $s = $script:Cache.FeatsCim[$a.name]
        }
        # Pending counts as done: it completes at the next restart.
        $s = if ($s -like 'Enable*') { 'enabled' } elseif ($s -like 'Disable*') { 'disabled' } else { $null }
        $parts = @(if ($script:Cache.Feats) { $script:Cache.Feats.Keys | Where-Object { $_ -like "$($a.name)-*" -and $script:Cache.Feats[$_] -like 'Enable*' } | Sort-Object })   # its own sub-features
        [pscustomobject]@{ core = [pscustomobject][ordered]@{ state = $s; parts = $parts } }
    }
    Test = {
        param($a, $s)
        if (-not $s.core.state) { 'absent' } elseif ($s.core.state -eq $a.state) { 'on' } else { 'off' }
    }
    Set  = { param($a, $s) Set-Feature $a.name $a.state }
    Undo = { param($a, $s) Set-Feature $a.name $s.core.state; foreach ($p in $s.core.parts) { Set-Feature $p 'enabled' } }
}

function Set-Feature([string]$name, [string]$state) {
    try {
        $r = if ($state -eq 'enabled') { Enable-WindowsOptionalFeature -Online -FeatureName $name -All -NoRestart -WarningAction SilentlyContinue }
             else { Disable-WindowsOptionalFeature -Online -FeatureName $name -NoRestart -WarningAction SilentlyContinue }
        if ($r.RestartNeeded) { Add-Note "$name`: finishes after a restart" }
    } finally { $script:Cache.Remove('Feats') }
}

# ---------- procedures ----------

$script:Procedures = @{}
. ([scriptblock]::Create([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'procedures.ps1'))))   # not by path: brackets in a folder name would be read as a pattern
. ([scriptblock]::Create([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'disk.ps1'))))
. ([scriptblock]::Create([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'usage.ps1'))))

function Get-Procedure($a) { $p = $script:Procedures[[string]$a.name]; if (-not $p) { throw "Unknown procedure '$($a.name)'" }; $p }

$ProcedureType = @{
    Read = { param($a, $sid) & (Get-Procedure $a).Read $a.args $sid }
    Test = { param($a, $s) & (Get-Procedure $a).Test $a.args $s }
    Set  = { param($a, $s, $sid) & (Get-Procedure $a).Set $a.args $s $sid }
    Undo = { param($a, $s, $sid) & (Get-Procedure $a).Undo $a.args $s $sid }
    Back = { param($a, $s, $now) $p = Get-Procedure $a; if ($p.Back) { & $p.Back $a.args $s $now } else { Test-SameState $s $now } }
}

$script:Types = @{ registry = $RegistryType; service = $ServiceType; task = $TaskType; appx = $AppxType; capability = $CapabilityType; feature = $FeatureType; procedure = $ProcedureType }

# ---------- state helpers ----------

function ConvertTo-Stable($o) { (ConvertTo-Json $o -Depth 60 -Compress | ConvertFrom-Json) | ConvertTo-Json -Depth 60 -Compress }
function Test-SameState($x, $y) { (ConvertTo-Stable $x.core) -ceq (ConvertTo-Stable $y.core) }

function Test-PerUser($a) { ($a.type -eq 'registry' -and $a.path -like 'HKCU\*') -or ($a.type -eq 'procedure' -and (Get-Procedure $a).PerUser) }

function Get-TargetKey($a, [string]$sid) {
    $who = if (Test-PerUser $a) { $sid } else { '' }
    $what = switch ($a.type) {
        'registry' { "$($a.path)|$(if ($a.op -eq 'deleteKey') { '\' } else { $a.name })" }
        'task' { "$($a.path)$($a.name)" }
        'procedure' { "$($a.name)|$($a.args | ConvertTo-Json -Compress -Depth 9)" }
        default { $a.name }
    }
    "$($a.type)|$who|$what".ToLowerInvariant()
}

# ---------- journal ----------
# %ProgramData%\winshear\journal.jsonl, one JSON object per line, only ever appended to:
#   {"seq":7,"run":"...","time":"...","entry":"...","key":"...","sid":"...","action":{...},"before":{...}}   written before the change
#   {"ref":7,"is":"done"}  the change took      {"ref":7,"is":"closed"}  nothing left to undo
# A line that never got an "is" (power cut) is still undoable.

function Test-Protected($item) {
    # Owned by administrators or SYSTEM, inheriting nothing, and nobody else may write.
    $trusted = 'S-1-5-32-544', 'S-1-5-18'
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { return $false }
    $acl = $item.GetAccessControl('Owner,Access'); $id = [Security.Principal.SecurityIdentifier]
    if ($acl.GetOwner($id).Value -notin $trusted -or -not $acl.AreAccessRulesProtected) { return $false }
    $write = [Security.AccessControl.FileSystemRights]'Write,Delete,DeleteSubdirectoriesAndFiles,ChangePermissions,TakeOwnership'
    -not @($acl.GetAccessRules($true, $true, $id) | Where-Object { $_.AccessControlType -eq 'Allow' -and $_.IdentityReference.Value -notin $trusted -and ($_.FileSystemRights -band $write) }).Count
}

function Initialize-StateDir {
    # Undo runs as administrator and trusts these files, so nobody else may write them.
    $dir = (Get-WinshearContext).StateDir
    $admins = [Security.Principal.SecurityIdentifier]'S-1-5-32-544'; $system = [Security.Principal.SecurityIdentifier]'S-1-5-18'; $users = [Security.Principal.SecurityIdentifier]'S-1-5-32-545'
    $item = Get-Item -LiteralPath $dir -Force -ErrorAction SilentlyContinue
    if ($item) {
        if (Test-Protected $item) { return $dir }
        $aside = "winshear.untrusted-$([DateTime]::Now.ToString('yyyyMMddHHmmss'))"
        Rename-Item -LiteralPath $dir $aside
        Write-Warning "$dir could be written by others, so its history is not used. It was set aside as $aside."
    }
    $acl = New-Object Security.AccessControl.DirectorySecurity
    $acl.SetAccessRuleProtection($true, $false); $acl.SetOwner($admins)
    foreach ($r in @($admins, 'FullControl'), @($system, 'FullControl'), @($users, 'ReadAndExecute')) {
        $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule($r[0], $r[1], 'ContainerInherit,ObjectInherit', 'None', 'Allow')))
    }
    [void][IO.Directory]::CreateDirectory($dir, $acl)
    if (-not (Test-Protected (Get-Item -LiteralPath $dir -Force))) { throw "$dir could not be created safely." }   # someone else was faster
    $dir
}

function Read-Journal {
    $file = Join-Path (Get-WinshearContext).StateDir 'journal.jsonl'
    $list = New-Object Collections.ArrayList; $by = @{}
    if (Test-Path -LiteralPath $file) {
        foreach ($line in [IO.File]::ReadAllLines($file)) {
            if (-not $line.Trim()) { continue }
            try { $o = $line | ConvertFrom-Json } catch { continue }   # half-written line: its change never started
            if ($o.seq) { $o | Add-Member is 'open'; [void]$list.Add($o); $by[[int]$o.seq] = $o }
            elseif ($o.ref -and $by[[int]$o.ref]) { $by[[int]$o.ref].is = $o.is }
        }
    }
    $list
}

function Write-Journal($record) {
    $file = Join-Path (Get-WinshearContext).StateDir 'journal.jsonl'
    $fs = New-Object IO.FileStream($file, [IO.FileMode]::Append, [IO.FileAccess]::Write, [IO.FileShare]::Read, 4096, [IO.FileOptions]::WriteThrough)
    try {
        $b = [Text.Encoding]::UTF8.GetBytes("`n" + (ConvertTo-Json $record -Depth 60 -Compress))   # newline first: a torn line cannot swallow this one
        $fs.Write($b, 0, $b.Length); $fs.Flush($true)
    } finally { $fs.Close() }
}

function Get-WinshearHistory {
    <# Runs that still have something to undo, newest first. #>
    Read-Journal | Where-Object { $_.is -ne 'closed' } | Group-Object run | ForEach-Object {
        [pscustomobject]@{ Run = $_.Name; Time = $_.Group[0].time; Changes = $_.Count; Entries = @($_.Group | ForEach-Object { $_.entry } | Select-Object -Unique) }
    } | Sort-Object Run -Descending
}

# ---------- catalogue ----------

function Get-WinshearCatalog {
    param([string]$Dir = (Join-Path $script:Root 'catalog'))
    foreach ($f in Get-ChildItem -LiteralPath $Dir -Filter *.json | Sort-Object Name) {
        $doc = [IO.File]::ReadAllText($f.FullName) | ConvertFrom-Json
        foreach ($e in $doc.entries) { $e | Add-Member area $doc.area; $e | Add-Member areaTitle $doc.title; $e }
    }
}

$script:Levels = 'safe', 'balanced', 'strong', 'extreme'

function Select-WinshearEntry {
    <# Picks entries by preset and/or by id. Ids may use *, but entries that lower security or cannot be undone only come by their exact id. #>
    param([Parameter(Mandatory)]$Catalog, [string]$Preset, [string[]]$Only, [string[]]$Skip)
    $levels = if ($Preset) { $n = $script:Levels.IndexOf($Preset); if ($n -lt 0) { throw "Unknown preset '$Preset'. Presets: $($script:Levels -join ', ')" }; $script:Levels[0..$n] } else { @() }
    foreach ($o in $Only) { if (-not @($Catalog | Where-Object { $_.id -like $o }).Count) { throw "No entry matches '$o'" } }
    $Catalog | Where-Object {
        $e = $_
        ($e.level -in $levels -or @($Only | Where-Object { $_ -and ($e.id -eq $_ -or (-not $e.security -and $e.undo -ne 'none' -and $e.id -like $_)) }).Count) -and -not @($Skip | Where-Object { $_ -and $e.id -like $_ }).Count
    }
}

function Test-Applies($o) {
    # builds and editions limits of an entry or an action
    $c = Get-WinshearContext
    if ($o.builds) {
        if ($o.builds.min -and $c.Build -lt $o.builds.min) { return $false }
        if ($o.builds.max -and $c.Build -gt $o.builds.max) { return $false }
    }
    if ($o.editions) { return [bool]@($o.editions | Where-Object { $c.Edition -like "*$_*" }).Count }
    $true
}

function Get-WinshearStatus {
    <# State of each entry on this PC. Reads only.
       applied | partial | available | absent (nothing here to change) | unsupported (other build or edition) | unknown #>
    param([Parameter(Mandatory, ValueFromPipeline)]$Entry)
    process {
        $sid = (Get-WinshearContext).UserSid
        $details = @(); $status = 'unsupported'
        if (Test-Applies $Entry) {
            $details = @(foreach ($a in $Entry.actions) {
                if (-not (Test-Applies $a)) { continue }
                $t = $script:Types[[string]$a.type]
                try { [pscustomobject]@{ Action = $a; State = & $t.Test $a (& $t.Read $a $sid); Error = $null } }
                catch { [pscustomobject]@{ Action = $a; State = 'unknown'; Error = $_.Exception.Message } }
            })
            $s = @($details | ForEach-Object { $_.State })
            $status = if (-not $s.Count) { 'unsupported' }
                elseif ('off' -in $s) { if ('on' -in $s) { 'partial' } else { 'available' } }
                elseif ('unknown' -in $s) { 'unknown' }
                elseif ('on' -in $s) { 'applied' } else { 'absent' }
        }
        [pscustomobject]@{ Id = $Entry.id; Status = $status; Entry = $Entry; Details = $details }
    }
}

# ---------- disk space ----------

function Get-FolderSize([string]$path, [int]$olderThanDays = 0) {
    # Bytes under a folder. Links are not followed. Files that share their data are counted each time, so it is an approximation.
    # Remembered until something is changed: the state and the space of an entry ask for the same folders.
    if (-not $script:Cache.Sizes) { $script:Cache.Sizes = @{} }
    $known = $script:Cache.Sizes["$path|$olderThanDays"]; if ($null -ne $known) { return $known }
    $sum = [long]0; $limit = [DateTime]::UtcNow.AddDays(-$olderThanDays); $todo = New-Object Collections.Generic.Stack[string]; $todo.Push($path)
    while ($todo.Count) {
        try {
            foreach ($i in (New-Object IO.DirectoryInfo $todo.Pop()).EnumerateFileSystemInfos()) {
                if ($i.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
                if ($i -is [IO.DirectoryInfo]) { $todo.Push($i.FullName) }
                elseif (-not $olderThanDays -or ($i.LastWriteTimeUtc -lt $limit -and $i.CreationTimeUtc -lt $limit)) { $sum += $i.Length }
            }
        } catch { }   # no permission, or gone meanwhile
    }
    $script:Cache.Sizes["$path|$olderThanDays"] = $sum
    $sum
}

function Get-WinshearSpace {
    <# About how many bytes an entry would free on this PC now; 0 when it frees none or it cannot be told. Reads only. #>
    param([Parameter(Mandatory, ValueFromPipeline)]$Entry)
    process {
        $sum = [long]0
        if (Test-Applies $Entry) {
            foreach ($a in $Entry.actions) {
                if (-not (Test-Applies $a)) { continue }
                if ($a.type -eq 'appx') {
                    # Windows' own protected apps leave their files behind
                    foreach ($p in (Get-AppxCache).Appx) { if ($p.Name -like $a.name -and @($p.Users).Count -and -not $p.Kept -and $p.Location) { $sum += Get-FolderSize $p.Location } }
                } elseif ($a.type -eq 'procedure') { $x = Get-Procedure $a; if ($x.Space) { try { $sum += [long](& $x.Space $a.args (Get-WinshearContext).UserSid) } catch { } } }
            }
        }
        $sum
    }
}

# ---------- apply ----------

function Enter-Exclusive {
    $m = New-Object Threading.Mutex($false, 'Global\winshear')
    try { $ok = $m.WaitOne(0) } catch [Threading.AbandonedMutexException] { $ok = $true }
    if (-not $ok) { $m.Dispose(); throw 'winshear is already making changes in another window.' }
    # The window may have been open for hours: what was read then is not what there is now
    foreach ($k in @($script:Cache.Keys)) { if ($k -ne 'Scheduler') { $script:Cache.Remove($k) } }
    $m
}

function Set-CreatedKey($before, [string]$sub, $run) {
    # A key may exist, or have a parent, only because an earlier change of ours created it: whichever is undone last must remove it,
    # so every one of them remembers the highest key we created on its path.
    foreach ($o in $run.Open) {
        foreach ($c in @($o.before.created) + @($o.before.group | ForEach-Object { $_.before.created })) {
            if ($c -and "$sub\".StartsWith("$c\", 'OrdinalIgnoreCase') -and (-not $before.created -or $c.Length -lt $before.created.Length)) { $before | Add-Member created $c -Force }
        }
    }
}

function Invoke-Action($entry, $a, $run) {
    # -> state (on | already | absent | failed), error, notes
    $sid = (Get-WinshearContext).UserSid; $t = $script:Types[[string]$a.type]
    $script:Notes = New-Object Collections.Generic.List[string]
    $r = [pscustomobject]@{ Action = $a; State = 'failed'; Error = $null; Notes = $script:Notes }
    $seq = 0; $before = $null; $oneWay = $false
    try {
        $before = & $t.Read $a $sid
        $state = & $t.Test $a $before
        if ($state -eq 'on') { $r.State = 'already'; return $r }
        if ($state -eq 'absent') { $r.State = 'absent'; return $r }
        if ($state -ne 'off') { throw 'Its current state cannot be read, so it is left alone.' }
        if ($a.type -eq 'registry' -and -not $before.core.present) { Set-CreatedKey $before (Resolve-RegPath $a.path $sid).Sub $run }
        foreach ($g in $before.group) { if (-not $g.before.core.present) { Set-CreatedKey $g.before (Resolve-RegPath $g.action.path $sid).Sub $run } }
        $run.Seq++; $seq = $run.Seq
        $record = [pscustomobject][ordered]@{ v = 1; seq = $seq; run = $run.Id; time = [DateTime]::Now.ToString('s'); entry = $entry.id; key = Get-TargetKey $a $sid; sid = $sid; action = $a; before = $before }
        $oneWay = $a.type -eq 'procedure' -and (Get-Procedure $a).OneWay
        if (-not $oneWay) {
            $saved = [Text.Encoding]::UTF8.GetString([Text.Encoding]::UTF8.GetBytes((ConvertTo-Json $record -Depth 60 -Compress))) | ConvertFrom-Json
            if (-not (Test-SameState $saved.before $before)) { $oneWay = $true; throw 'Its current value cannot be saved exactly, so it is left alone.' }
            Write-Journal $record; [void]$run.Open.Add($record)
        }
        try { & $t.Set $a $before $sid | Out-Null } finally { $script:Cache.Remove('Sizes') }
        if ((& $t.Test $a (& $t.Read $a $sid)) -notin 'on', 'absent') { throw 'The change did not take: Windows or another program keeps the previous value.' }
        if (-not $oneWay) { Write-Journal @{ ref = $seq; is = 'done' } }
        $r.State = 'on'
    } catch {
        $r.Error = $_.Exception.Message
        if ($seq -and -not $oneWay) {
            # Nothing changed after all: there is nothing to undo.
            $same = $false; try { $same = Test-SameState $before (& $t.Read $a $sid) } catch { }
            if ($same) { try { Write-Journal @{ ref = $seq; is = 'closed' } } catch { $r.Notes.Add($_.Exception.Message) } }
        }
    } finally { $script:Notes = $null }
    $r
}

function New-RestorePoint([string]$name) {
    # A second safety net besides our own undo. Off on many PCs, and Windows allows one a day.
    # That there is one already comes as a warning, not an error. Returns why there is no new one, or nothing.
    try { Checkpoint-Computer -Description $name -RestorePointType MODIFY_SETTINGS -WarningAction SilentlyContinue -WarningVariable said; "$said" } catch { $_.Exception.Message }
}

function Invoke-WinshearApply {
    <# Applies entries one by one. A failure is recorded and the rest goes on. Returns one result per entry.
       Status: applied | already | partial | failed | absent | unsupported #>
    param([Parameter(Mandatory)]$Entries, [switch]$RestorePoint, [scriptblock]$OnProgress)
    Assert-MayChange
    $lock = Enter-Exclusive
    try {
        [void](Initialize-StateDir)
        $j = Read-Journal
        $run = @{ Id = [DateTime]::Now.ToString('yyyyMMdd-HHmmss'); Seq = [int]($j | ForEach-Object { $_.seq } | Measure-Object -Maximum).Maximum; Open = New-Object Collections.ArrayList }
        foreach ($o in $j) { if ($o.is -ne 'closed') { [void]$run.Open.Add($o) } }
        $all = @($Entries); $n = 0
        $root = Get-TaskFolder '\'; foreach ($t in @($root.GetTasks(1))) { if ($t.Name -match '^winshear-[0-9a-f]{32}$') { $root.DeleteTask($t.Name, 0) } }   # left by a power cut
        if ($RestorePoint) {
            if ($OnProgress) { & $OnProgress 0 $all.Count $null $null }
            $e = New-RestorePoint "winshear $($run.Id)"; if ($e) { Write-Warning "No restore point: $e" }
        }
        # Removals first, so nothing is switched off while a removal still needs it. Services before registry: some write their own settings as they stop (DiagTrack, its AutoLogger).
        $rank = @{ appx = 0; procedure = 1; capability = 2; feature = 3; task = 4; service = 5; registry = 6 }
        $results = foreach ($e in ($all | Sort-Object { ($_.actions | ForEach-Object { $rank[[string]$_.type] } | Measure-Object -Maximum).Maximum }, id)) {
            $n++
            if ($OnProgress) { & $OnProgress $n $all.Count $e $null | Out-Null }   # starting; the call with a result follows
            $done = @(if (Test-Applies $e) { foreach ($a in @($e.actions | Sort-Object { $rank[[string]$_.type] })) { if (Test-Applies $a) { Invoke-Action $e $a $run } } })
            $s = @($done | ForEach-Object { $_.State })
            $bad = @($s -eq 'failed').Count
            $status = if (-not $s.Count) { 'unsupported' }
                elseif ($bad) { if ($bad -lt @($s -ne 'absent').Count) { 'partial' } else { 'failed' } }
                elseif ('on' -in $s) { 'applied' } elseif ('already' -in $s) { 'already' } else { 'absent' }
            $res = [pscustomobject]@{
                Id = $e.id; Status = $status; Entry = $e; Run = $run.Id; Details = $done
                Errors = @($done | Where-Object { $_.Error } | ForEach-Object { "$(Get-ActionText $_.Action): $($_.Error)" }); Notes = @($done | ForEach-Object { $_.Notes })
                Restart = $(if ('on' -in $s) { $e.restart } else { 'none' })
            }
            if ($OnProgress) { & $OnProgress $n $all.Count $e $res | Out-Null }
            $res
        }
        Write-RunLog $run.Id 'apply' $results
        $results
    } finally { $lock.ReleaseMutex(); $lock.Dispose() }
}

# ---------- undo ----------

function Invoke-WinshearUndo {
    <# Puts back the values recorded before our changes: everything, some entries, or back to before a given run.
       A value that something else changed after us is left alone unless -Force. -Force also closes what only the person can do.
       Status per change: restored | already | changed-since | manual (only the person can, Error says how) | failed #>
    param([string[]]$Only, [string]$Run, [switch]$Force, [scriptblock]$OnProgress)
    Assert-MayChange
    $lock = Enter-Exclusive
    try {
        [void](Initialize-StateDir)
        $open = @(Read-Journal | Where-Object { $_.is -ne 'closed' })
        if ($Run) {   # and every later run
            $from = ($open | Where-Object { $_.run -eq $Run } | ForEach-Object { [int]$_.seq } | Measure-Object -Minimum).Minimum
            if (-not $from) { throw "Nothing to undo from run '$Run'" }
            $open = @($open | Where-Object { [int]$_.seq -ge $from })
        }
        if ($Only) {
            # by target, not by entry: the same target may have been changed again under another name
            $keys = @($open | Where-Object { $e = $_.entry; @($Only | Where-Object { $e -like $_ }).Count } | ForEach-Object { $_.key } | Select-Object -Unique)
            if (-not $keys) { throw "Nothing to undo for '$($Only -join ', ')'" }
            $open = @($open | Where-Object { $_.key -in $keys })
        }
        $me = (Get-WinshearContext).UserSid
        $groups = @($open | Group-Object key | Sort-Object { ($_.Group | ForEach-Object { [int]$_.seq } | Measure-Object -Maximum).Maximum } -Descending)
        # The first capability of the list brings back all of them (Add-Capability)
        $script:Together = @($groups | ForEach-Object { $_.Group } | Where-Object { $_.action.type -eq 'capability' } | ForEach-Object { $_.before.core.installed } | Where-Object { $_ } | Select-Object -Unique); $asked = $false
        $n = 0
        $results = foreach ($g in $groups) {
            $n++
            $list = @($g.Group | Sort-Object { [int]$_.seq } -Descending); $last = $list[0]; $a = $last.action; $sid = $last.sid   # newest first
            if ($OnProgress) { & $OnProgress $n $groups.Count $null $last.entry | Out-Null }   # starting; the call with a result follows
            $script:Notes = New-Object Collections.Generic.List[string]
            $r = [pscustomobject]@{ Entry = $last.entry; Action = $a; Status = 'failed'; Error = $null; Notes = $script:Notes }
            try {
                $t = $script:Types[[string]$a.type]; if (-not $t) { throw "Unknown action type '$($a.type)'" }
                if (Test-PerUser $a) {
                    if (-not (Test-Path -LiteralPath "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\$sid") -and $sid -ne $me) { $gone = $true } else { $gone = $false }
                    if ($a.type -eq 'procedure' -and $sid -ne $me -and -not $gone) { Stop-Manual 'It belongs to another account: undo it from there.' }
                } else { $gone = $false }
                $now = if (-not $gone) { & $t.Read $a $sid }
                $oldest = $list[-1].before
                $links = @($list | ForEach-Object { $_.before.links } | Where-Object { $_ -and -not [IO.File]::Exists($_.path) }).Count   # the person installed the app again, but not its shortcut
                if ($gone -or ((Test-SameState $oldest $now) -and -not $links) -or ($t.Drift -and (& $t.Test $a $now) -eq 'absent')) { $r.Status = if ($asked -and $a.type -eq 'capability') { 'restored' } else { 'already' } }   # back, or the thing itself is gone
                elseif ($t.Drift -and -not $Force -and $last.is -eq 'done' -and (& $t.Test $a $now) -eq 'off') {
                    $r.Status = 'changed-since'; $r.Error = 'Something else changed it after winshear did, so it is left alone.'
                } else {
                    if ($a.type -eq 'capability') { $asked = $true }
                    # One value: straight to the oldest record. A set of things (apps, tasks): each record knows about its own, newest first.
                    foreach ($x in $(if ($t.Drift) { , $list[-1] } else { $list })) {
                        & $t.Undo $x.action $x.before $sid | Out-Null
                        $now = & $t.Read $x.action $sid
                        $back = if ($t.Back) { & $t.Back $x.action $x.before $now } else { Test-SameState $x.before $now }
                        if (-not $back) { throw 'The previous value did not come back: Windows or another program keeps the current one.' }
                    }
                    $r.Status = 'restored'
                }
            } catch {
                $r.Error = $_.Exception.Message
                if ($_.Exception.Data['manual']) { $r.Status = 'manual' }
            } finally { $script:Notes = $null }
            # -Force also stops asking about what only the person can do
            if ($r.Status -in 'restored', 'already' -or ($Force -and $r.Status -eq 'manual')) { foreach ($x in $list) { Write-Journal @{ ref = [int]$x.seq; is = 'closed' } } }
            if ($OnProgress) { & $OnProgress $n $groups.Count $r | Out-Null }
            $r
        }
        Write-RunLog ([DateTime]::Now.ToString('yyyyMMdd-HHmmss')) 'undo' $results
        $results
    } finally { $lock.ReleaseMutex(); $lock.Dispose() }
}

# ---------- text and reports ----------

function Get-ActionText($a) {
    <# One technical line saying exactly what an action does. #>
    switch ($a.type) {
        'registry' {
            if ($a.op -eq 'deleteKey') { "registry: delete key $($a.path)" }
            elseif ($a.op -eq 'delete') { "registry: delete $($a.path) > $($a.name)" }
            else { "registry: $($a.path) > $(if ($a.name) { $a.name } else { '(Default)' }) = $($a.value -join ' ') ($($a.kind))" }
        }
        'service' { "service: $($a.name) > $($a.startup)" }
        'task' { "task: $($a.path)$($a.name) > disabled" }
        'appx' { "app: $($a.name) > removed" }
        'capability' { "capability: $($a.name) > removed" }
        'feature' { "feature: $($a.name) > $($a.state)" }
        'procedure' { "procedure: $($a.name) $(if ($a.args) { $a.args | ConvertTo-Json -Compress -Depth 9 })".Trim() }
    }
}

function Write-RunLog([string]$id, [string]$verb, $results) {
    $dir = Join-Path (Get-WinshearContext).StateDir 'logs'
    [void][IO.Directory]::CreateDirectory($dir)
    $lines = foreach ($r in $results) {
        if ($verb -eq 'undo') { "{0,-14} {1}  {2}  {3}" -f $r.Status, $r.Entry, (Get-ActionText $r.Action), $r.Error; continue }
        "{0,-12} {1}" -f $r.Status, $r.Id
        foreach ($d in $r.Details) { "    {0,-8} {1}  {2}" -f $d.State, (Get-ActionText $d.Action), $d.Error; foreach ($n in $d.Notes) { "             note: $n" } }
    }
    [IO.File]::WriteAllLines((Join-Path $dir "$id-$verb.log"), [string[]]@($lines), [Text.Encoding]::UTF8)
}

function Get-WinshearMeasure {
    <# Numbers for a before/after comparison. Reads only. #>
    $os = Get-CimInstance Win32_OperatingSystem
    $perf = Get-CimInstance Win32_PerfFormattedData_PerfOS_Memory -ErrorAction SilentlyContinue
    $svc = @(Get-CimInstance Win32_Service)
    $disk = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$env:SystemDrive'"
    $tasks = @(Get-ScheduledTask)
    [pscustomobject][ordered]@{
        processes        = @(Get-Process).Count
        servicesRunning  = @($svc | Where-Object { $_.State -eq 'Running' }).Count
        servicesAuto     = @($svc | Where-Object { $_.StartMode -eq 'Auto' }).Count
        servicesDisabled = @($svc | Where-Object { $_.StartMode -eq 'Disabled' }).Count
        tasksEnabled     = @($tasks | Where-Object { [string]$_.State -ne 'Disabled' }).Count
        ramUsedMB        = [int](($os.TotalVisibleMemorySize - $os.FreePhysicalMemory) / 1KB)
        committedMB      = $(if ($perf) { [int]($perf.CommittedBytes / 1MB) })
        diskUsedMB       = [int](($disk.Size - $disk.FreeSpace) / 1MB)
        storeApps        = @(Get-AppxPackage | Where-Object { -not $_.IsFramework }).Count
    }
}

Export-ModuleMember -Function Get-WinshearContext, Get-WinshearCatalog, Select-WinshearEntry, Get-WinshearStatus, Get-WinshearSpace, Invoke-WinshearApply, Invoke-WinshearUndo, Get-WinshearHistory, Get-WinshearMeasure, Get-WinshearDisk, Get-WinshearUsage, Test-WinshearVolume, Start-WinshearScan, Get-WinshearLeftover, Start-WinshearTwins, Start-WinshearPress, Start-WinshearPressing, Send-WinshearToBin, Get-ActionText
