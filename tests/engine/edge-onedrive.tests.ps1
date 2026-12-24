# Edge, WebView2 and OneDrive: uninstall, verify, reinstall with undo. Needs network. Sandbox only, -As User.
$ErrorActionPreference = 'Stop'
if (-not (Test-Path 'C:\repo') -or $env:WINSHEAR_NO_APPLY -or [Security.Principal.WindowsIdentity]::GetCurrent().User.Value -notmatch '-504$') {   # 504: the sandbox's own account
    'Refusing: this only runs inside the sandbox.'; exit 99 }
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
$r = Invoke-WinshearApply $e; Check 'Edge removed' ($r.Status -eq 'applied' -and -not (Test-Path $edge)) "$($r.Errors)"
Check 'nothing of ours left behind' (-not (Test-Path 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdateDev') -and -not (Test-Path "$env:SystemRoot\SystemApps\Microsoft.MicrosoftEdge_8wekyb3d8bbwe\MicrosoftEdge.exe"))
Check 'WebView2 still there' ((Get-WinshearStatus (Act 'webview2-uninstall')).Status -eq 'available')
$u = Invoke-WinshearUndo; Check 'Edge back' ($u.Status -eq 'restored' -and (Test-Path $edge)) "$($u.Error)"
$e = Act 'webview2-uninstall'; $r = Invoke-WinshearApply $e; Check 'WebView2 removed' ($r.Status -eq 'applied') "$($r.Errors)"
$u = Invoke-WinshearUndo; Check 'WebView2 back' ($u.Status -eq 'restored') "$($u.Error)"
"$fail failures"; exit $fail
