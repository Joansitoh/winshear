# Procedures that can run in the sandbox: apply, verify, undo. Sandbox only, -As User.
$ErrorActionPreference = 'Stop'
if (-not (Test-Path 'C:\repo') -or $env:WINSHEAR_NO_APPLY -or [Security.Principal.WindowsIdentity]::GetCurrent().User.Value -notmatch '-504$') {   # 504: the sandbox's own account
    'Refusing: this only runs inside the sandbox.'; exit 99 }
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
"$fail failures"; exit $fail
