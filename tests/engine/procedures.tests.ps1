# Procedures that can run in the sandbox: apply, verify, undo. Sandbox only, -As User.
. "$PSScriptRoot\..\guard.ps1"
Import-Module C:\repo\engine\winshear.psm1
$ctx = Get-WinshearContext; $fail = 0
function Act($id, $a) { [pscustomobject]@{ id = "test.$id"; level = 'safe'; restart = 'none'; actions = @([pscustomobject]$a) } }
$cases = @(
    @('pin', @{ type = 'procedure'; name = 'pin-feature-version'; args = $null }), @('pause', @{ type = 'procedure'; name = 'pause-updates'; args = [pscustomobject]@{ days = 35 } }),
    @('hibernation', @{ type = 'procedure'; name = 'hibernation'; args = [pscustomobject]@{ state = 'off' } }), @('reserved', @{ type = 'procedure'; name = 'reserved-storage-disabled'; args = $null }),
    @('feature', @{ type = 'feature'; name = 'WorkFolders-Client'; state = 'disabled' }), @('feature-on', @{ type = 'feature'; name = 'TelnetClient'; state = 'enabled' }),
    @('capability', @{ type = 'capability'; name = 'App.StepsRecorder' }), @('program', @{ type = 'procedure'; name = 'uninstall-program'; args = [pscustomobject]@{ displayName = 'No Such Program' } })
)
$dism = $true; try { [void](Get-WindowsOptionalFeature -Online -ErrorAction Stop) } catch { $dism = $false; "skip  features and capabilities: Windows component servicing does not work in this sandbox (needs the full VM)" }
foreach ($c in $cases) {
    if (-not $dism -and $c[1].type -in 'feature', 'capability') { continue }
    $e = Act $c[0] $c[1]; $w = [Diagnostics.Stopwatch]::StartNew()
    $a = (Get-WinshearStatus $e); $r = Invoke-WinshearApply $e; $b = (Get-WinshearStatus $e); $u = @(Invoke-WinshearUndo); $z = (Get-WinshearStatus $e)
    $ok = $a.Status -in 'applied', 'absent' -or ($r.Status -eq 'applied' -and $b.Status -in 'applied', 'absent' -and $u[0].Status -eq 'restored' -and $z.Status -eq $a.Status)
    if (-not $ok) { $fail++ }
    "{0,-5} {1,-12} {2} -> {3} -> {4} -> undo {5} -> {6}  ({7:n1} s) {8} {9} {10}" -f $(if ($ok) { 'ok' } else { 'FAIL' }), $c[0], $a.Status, $r.Status, $b.Status, $u.Status, $z.Status, $w.Elapsed.TotalSeconds, ($r.Errors -join ';'), ($u.Error -join ';'), ($a.Details.Error -join ';')
}
function Check($name, $ok, $more) { "{0,-5} {1}  {2}" -f $(if ($ok) { 'ok' } else { $script:fail++; 'FAIL' }), $name, $more }

# Kinds of text file: a free one, one that says it is text but has no program, and one that another program has
$hk = 'HKLM:\SOFTWARE\Classes'; function Kind($t) { $k = Get-Item "$hk\$t" -ErrorAction SilentlyContinue; if ($k) { "$($k.GetValue(''))/$($k.GetValue('PerceivedType'))" } else { 'none' } }
function Kinds { (Kind .winshear-a), (Kind .winshear-b), (Kind .winshear-c) -join ' ' }
[void](New-Item "$hk\.winshear-b"); Set-ItemProperty "$hk\.winshear-b" PerceivedType text; [void](New-Item "$hk\.winshear-c" -Value other)
# The sandbox has no Notepad, and Windows Server gives .txt to another class: here it looks like a Windows 11
$np = "$env:SystemRoot\System32\notepad.exe"; $made = -not (Test-Path $np); if ($made) { [IO.File]::WriteAllBytes($np, [byte[]]@()) }; $txt = (Get-Item "$hk\.txt").GetValue(''); Set-Item "$hk\.txt" 'txtfilelegacy'
$e = Act 'text' @{ type = 'procedure'; name = 'text-files'; args = [pscustomobject]@{ types = @('.winshear-a', '.winshear-b', '.winshear-c') } }
$r = Invoke-WinshearApply $e; Check 'text files: the free ones go to Notepad' ($r.Status -eq 'applied' -and (Kinds) -eq 'txtfilelegacy/text txtfilelegacy/text other/') "$($r.Status) $(Kinds) $($r.Errors)"
$u = @(Invoke-WinshearUndo); Check 'text files: undone' ($u.Status -eq 'restored' -and (Kinds) -eq 'none /text other/') "$($u.Status) $(Kinds) $($u.Error)"
[void](Invoke-WinshearApply $e); Set-Item "$hk\.winshear-a" 'taken'
Check 'text files: one taken later does not count against it' ((Get-WinshearStatus $e).Status -eq 'applied')
$u = @(Invoke-WinshearUndo); Check 'text files: undo leaves the one taken later' ($u.Status -eq 'restored' -and (Kinds) -eq 'taken/text /text other/') "$($u.Status) $(Kinds) $($u.Error)"
# One that another program had when it was applied, and no longer has when it is undone; and one that is only in a list of programs
[void](New-Item "$hk\winshear-test\shell" -Force); [void](New-Item "$hk\.winshear-b\OpenWithProgids"); Set-ItemProperty "$hk\.winshear-b\OpenWithProgids" winshear-test ''; Remove-Item "$hk\.winshear-a"
$r = Invoke-WinshearApply $e; Check 'text files: one that a program only lists is its own' ($r.Status -eq 'applied' -and (Kinds) -eq 'txtfilelegacy/text /text other/') "$($r.Status) $(Kinds) $($r.Errors)"
Remove-Item "$hk\.winshear-c"; $u = @(Invoke-WinshearUndo); Check 'text files: undo after another program left' ($u.Status -eq 'restored' -and (Kinds) -eq 'none /text none') "$($u.Status) $(Kinds) $($u.Error)"
Remove-Item "$hk\winshear-test" -Recurse
if ($txt) { Set-Item "$hk\.txt" $txt } else { Clear-Item "$hk\.txt" -WhatIf:$false; Set-ItemProperty "$hk\.txt" PerceivedType text }; if ($made) { [IO.File]::Delete($np) }
Remove-Item "$hk\.winshear-b" -Recurse

# Shortcuts of apps on the desktop: names with quotes (the typographic one too), an empty file
$desk = [Environment]::GetFolderPath('Desktop'); $name = "$desk\It's d$([char]0x2019)app `$(1).lnk"; $data = [byte[]](76, 0, 0) + [Text.Encoding]::Unicode.GetBytes('Some.App_abc!App') + [byte[]](0, 0)
[IO.File]::WriteAllBytes($name, $data); [IO.File]::WriteAllBytes("$desk\empty.lnk", [byte[]]@())
$x = & (Get-Module winshear) {
    param($sid, $name)
    Clear-AppxCache; $l = @(Get-AppLink $sid | Where-Object { $_.text.Contains('Some.App_abc!') }); $o = [ordered]@{ found = $l.Count -eq 1 -and $l[0].path -eq $name; empty = @(Get-AppLink $sid | Where-Object path -like '*\empty.lnk').Count }
    Remove-AppLink $l $sid; $o.gone = -not [IO.File]::Exists($name); Restore-AppLink $l $sid; $o.bad = try { Restore-AppLink ([pscustomobject]@{ path = 'C:\no such folder\a.lnk'; data = 'AAA=' }) $sid } catch { 'said' }
    [pscustomobject]$o
} $ctx.UserSid $name
Check 'shortcut: found, deleted and put back the same' ($x.found -and -not $x.empty -and $x.gone -and [IO.File]::Exists($name) -and [Convert]::ToBase64String([IO.File]::ReadAllBytes($name)) -eq [Convert]::ToBase64String($data)) ($x | ConvertTo-Json -Compress)
Check 'shortcut: what could not be put back is said' ($x.bad -eq 'said') "$($x.bad)"
Remove-Item -LiteralPath $name, "$desk\empty.lnk"
"$fail failures"; exit $fail
