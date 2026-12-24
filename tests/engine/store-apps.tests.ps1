# Store apps for real: the sandbox has none, so it installs winget (from Microsoft's GitHub, signature checked by Windows) and with it
# two apps from the Store, removes them with their catalogue entries, and brings them back with undo. Needs network. Sandbox only, -As User.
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
$entries = @(Get-WinshearCatalog | Where-Object { $_.id -in 'apps.calculator', 'apps.todo' })
foreach ($e in $entries) { & $winget install --id $e.actions[0].storeId --source msstore --accept-package-agreements --accept-source-agreements --silent | Select-Object -Last 1 }
$st = @($entries | Get-WinshearStatus); $have = @($st | Where-Object Status -eq 'available' | ForEach-Object Entry)
Check 'installed from the Store' ($have.Count -gt 0) "$($st | ForEach-Object { "$($_.Id)=$($_.Status)" })"
if ($have) {
    $r = @(Invoke-WinshearApply $have); Check 'removed' (-not @($r | Where-Object Status -ne 'applied').Count) "$($r | ForEach-Object { "$($_.Id)=$($_.Status) $($_.Errors)" })"
    Check 'really gone' (-not @($have | ForEach-Object { Get-AppxPackage $_.actions[0].name }).Count)
    $u = @(Invoke-WinshearUndo); Check 'back after undo' (-not @($u | Where-Object Status -ne 'restored').Count) "$($u | ForEach-Object { "$($_.Entry)=$($_.Status) $($_.Error)" })"
    Check 'really back' (@($have | ForEach-Object { Get-AppxPackage $_.actions[0].name }).Count -eq $have.Count)
}
# Windows' own, protected apps: ten together, then back
$sys = @(Get-WinshearCatalog | Where-Object { $_.id -like 'components.system-*' -and @($_ | Get-WinshearStatus).Status -eq 'available' })
$r = @(Invoke-WinshearApply $sys); Check "protected system apps removed ($($sys.Count))" ($sys.Count -and -not @($r | Where-Object Status -ne 'applied').Count) "$($r | Where-Object Status -ne 'applied' | ForEach-Object { "$($_.Id) $($_.Errors)" })"
Check 'no end-of-life marks left' (-not @(Get-ChildItem 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Appx\AppxAllUserStore\EndOfLife\*\*' -ErrorAction SilentlyContinue | Where-Object { $n = $_.PSChildName; $r.Details.Action.name | Where-Object { $n -like "$_*" } }).Count)
$u = @(Invoke-WinshearUndo); Check 'protected system apps back' (-not @($u | Where-Object Status -ne 'restored').Count) "$($u | Where-Object Status -ne 'restored' | ForEach-Object { "$($_.Entry)=$($_.Status) $($_.Error)" })"
"$fail failures"; exit $fail
