# Edge and OneDrive: uninstall, verify, reinstall with undo. Needs network and the test machine; the sandbox can only do the OneDrive part.
. "$PSScriptRoot\..\guard.ps1"
Import-Module C:\repo\engine\winshear.psm1
$ctx = Get-WinshearContext; $fail = 0
function Check($name, $ok, $more) { if ($ok) { "ok    $name  $more" } else { "FAIL  $name  $more"; $script:fail++ } }
function Act($n) { [pscustomobject]@{ id = "test.$n"; level = 'safe'; restart = 'none'; actions = @([pscustomobject]@{ type = 'procedure'; name = $n; args = $null }) } }
$edge = "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe"
# OneDrive first: the sandbox has only its installer
"OneDrive installed at start: $(Get-WinshearStatus (Act 'onedrive-uninstall') | ForEach-Object Status)"
$p = Start-Process "$env:SystemRoot\System32\OneDriveSetup.exe" '/silent' -PassThru; [void]$p.WaitForExit(120000)
$e = Act 'onedrive-uninstall'
if ((Get-WinshearStatus $e).Status -eq 'available') {
    $od = "$env:USERPROFILE\OneDrive"; New-Item -ItemType Directory -Force $od | Out-Null; 'mine' | Set-Content "$od\file.txt"
    $sf = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders'; $was = (Get-Item $sf).GetValue('Personal', $null, 'DoNotExpandEnvironmentNames')
    Set-ItemProperty $sf Personal "$od\Documents" ; $r = Invoke-WinshearApply $e; Set-ItemProperty $sf Personal $was -Type ExpandString
    Check 'refuses while Documents is inside OneDrive' ($r.Status -eq 'failed' -and (Get-WinshearStatus $e).Status -eq 'available') $r.Errors
    [IO.File]::SetAttributes("$od\file.txt", 'Offline'); $r = Invoke-WinshearApply $e; [IO.File]::SetAttributes("$od\file.txt", 'Normal')
    Check 'refuses with cloud-only files' ($r.Status -eq 'failed' -and (Get-WinshearStatus $e).Status -eq 'available') $r.Errors
    $r = Invoke-WinshearApply $e; Check 'OneDrive removed, files kept' ($r.Status -eq 'applied' -and (Test-Path "$od\file.txt")) "$($r.Errors)"
    $u = Invoke-WinshearUndo; Check 'OneDrive back' ($u.Status -eq 'restored' -and (Get-WinshearStatus $e).Status -eq 'available') "$($u.Error)"
} else { Check 'OneDrive could be installed for the test' $false }
$e = Act 'edge-uninstall'; "Edge: $((Get-Item $edge).VersionInfo.ProductVersion)"
$r = Invoke-WinshearApply $e; Check 'Edge refuses when it is the only browser' ($r.Status -eq 'failed' -and (Test-Path $edge)) $r.Errors
New-Item 'HKLM:\SOFTWARE\Clients\StartMenuInternet\TestBrowser' -Force | Out-Null
Start-Process $edge 'about:blank'; Start-Sleep 5
# What Edge allows depends on the region the PC was set up in: docs/research/edge-removal.md. Both have to be tried.
$region = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Control Panel\DeviceRegion' -ErrorAction SilentlyContinue).DeviceRegion; $us = $region -eq 244; "region $region"
$r = Invoke-WinshearApply $e
if ($us) {
    Check 'Edge removed, also while open' ($r.Status -eq 'applied' -and -not (Test-Path $edge)) "$($r.Errors)"
    $u = Invoke-WinshearUndo; Check 'Edge back' ($u.Status -eq 'restored' -and (Test-Path $edge)) "$($u.Status) $($u.Error)"
} else {
    Check 'in Europe it sends the person to Settings' ($r.Status -eq 'failed' -and "$($r.Errors)" -match 'Windows Settings' -and (Get-Process SystemSettings -ErrorAction SilentlyContinue)) "$($r.Errors)"
    Check 'and leaves Edge open and working' ((Test-Path $edge) -and (Get-Process msedge -ErrorAction SilentlyContinue))
}
Check 'nothing of ours left behind' (-not (Test-Path "$env:SystemRoot\SystemApps\Microsoft.MicrosoftEdge_8wekyb3d8bbwe\MicrosoftEdge.exe"))
"$fail failures"; exit $fail
