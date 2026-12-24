# Store apps for real: the sandbox has none, so it installs winget (from Microsoft's GitHub, signature checked by Windows) and with it
# real apps, removes them with their catalogue entries, and undoes that. Needs network. Sandbox only, -As User.
$ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue'
if (-not (Test-Path 'C:\repo') -or $env:WINSHEAR_NO_APPLY -or [Security.Principal.WindowsIdentity]::GetCurrent().User.Value -notmatch '-504$') { 'Refusing: this only runs inside the sandbox.'; exit 99 }
Import-Module C:\repo\engine\winshear.psm1
$fail = 0; $clock = [Diagnostics.Stopwatch]::StartNew()
function Check($name, $ok, $more) { "{0} {1,4:n0}s  {2}  {3}" -f $(if ($ok) { 'ok  ' } else { $script:fail++; 'FAIL' }), $clock.Elapsed.TotalSeconds, $name, $more }
$d = "$env:TEMP\winget"; New-Item -ItemType Directory -Force $d | Out-Null
[Net.ServicePointManager]::SecurityProtocol = 'Tls12'; $web = New-Object Net.WebClient; $base = 'https://github.com/microsoft/winget-cli/releases/latest/download'
$web.DownloadFile("$base/DesktopAppInstaller_Dependencies.zip", "$d\deps.zip"); $web.DownloadFile("$base/Microsoft.DesktopAppInstaller_8wekyb3d8bbwe.msixbundle", "$d\winget.msixbundle")
Expand-Archive "$d\deps.zip" "$d\deps" -Force
Add-AppxPackage "$d\winget.msixbundle" -DependencyPath @(Get-ChildItem "$d\deps\x64" -File | ForEach-Object FullName)
$winget = Join-Path (Get-AppxPackage Microsoft.DesktopAppInstaller).InstallLocation 'winget.exe'
Check 'winget is there' (Test-Path $winget) (& $winget --version)
Set-WinHomeLocation 217   # the Store asks for a region, and the sandbox has none
$catalog = @(Get-WinshearCatalog)
function Install-App($id, $source) { & $winget install --id $id --source $source --accept-package-agreements --accept-source-agreements --silent | Out-Null; $LASTEXITCODE }
$store = (Install-App '9WZDNCRFHVN5' 'msstore') -eq 0   # Calculator
if (-not $store) { 'note  winget cannot reach the Store from this sandbox: the way back through the Store is not tested, only what is said when it fails' }
Check 'an app is installed' ((Install-App 'Microsoft.WindowsTerminal' 'winget') -eq 0)
foreach ($c in @(, @('apps.terminal', $store)) + @(if ($store) { , @('apps.calculator', $true) })) {
    $e = $catalog | Where-Object id -eq $c[0]; $n = $e.actions[0].name
    $r = Invoke-WinshearApply $e; Check "$($c[0]) removed" ($r.Status -eq 'applied' -and -not (Get-AppxPackage $n)) "$($r.Errors)"
    $u = @(Invoke-WinshearUndo)
    if ($c[1]) { Check "$($c[0]) back from the Store" ($u.Status -eq 'restored' -and (Get-AppxPackage $n)) "$($u.Error)" }
    else {
        Check "$($c[0]) reported as something only you can do, with its link, and still listed" ($u.Status -eq 'manual' -and $u.Error -match 'https://apps.microsoft.com/detail/' -and @(Get-WinshearHistory).Count -eq 1) "$($u.Error)"
        [void](Install-App 'Microsoft.WindowsTerminal' 'winget'); $u = @(Invoke-WinshearUndo); Check 'once you put it back, undo closes it' ($u.Status -eq 'already' -and -not @(Get-WinshearHistory).Count) $u.Status
    }
}
# Windows' own, protected apps: ten together, then back
$sys = @($catalog | Where-Object { $_.id -like 'components.system-*' -and @($_ | Get-WinshearStatus).Status -eq 'available' })
$r = @(Invoke-WinshearApply $sys); Check "protected system apps removed ($($sys.Count))" ($sys.Count -and -not @($r | Where-Object Status -ne 'applied').Count) "$($r | Where-Object Status -ne 'applied' | ForEach-Object { "$($_.Id) $($_.Errors)" })"
Check 'no end-of-life marks left' (-not @(Get-ChildItem 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Appx\AppxAllUserStore\EndOfLife\*\*' -ErrorAction SilentlyContinue | Where-Object { $n = $_.PSChildName; $r.Details.Action.name | Where-Object { $n -like "$_*" } }).Count)
$u = @(Invoke-WinshearUndo); Check 'protected system apps back' (-not @($u | Where-Object Status -ne 'restored').Count) "$($u | Where-Object Status -ne 'restored' | ForEach-Object { "$($_.Entry)=$($_.Status) $($_.Error)" })"
"$fail failures"; exit $fail
