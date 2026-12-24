# Installs from the Store the apps a normal Windows 11 comes with, measures each on disk, and removes them with their catalogue entries.
# It also proves that every storeId leads to the package its entry removes. About 8 minutes. Sandbox only, -As User. Writes C:\out\apps.json.
$ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue'
if (-not (Test-Path 'C:\repo') -or $env:WINSHEAR_NO_APPLY -or [Security.Principal.WindowsIdentity]::GetCurrent().User.Value -notmatch '-504$') { 'Refusing: this only runs inside the sandbox.'; exit 99 }
Import-Module C:\repo\engine\winshear.psm1
$clock = [Diagnostics.Stopwatch]::StartNew(); $d = "$env:TEMP\winget"; New-Item -ItemType Directory -Force $d | Out-Null
[Net.ServicePointManager]::SecurityProtocol = 'Tls12'; $web = New-Object Net.WebClient; $base = 'https://github.com/microsoft/winget-cli/releases/latest/download'
$web.DownloadFile("$base/DesktopAppInstaller_Dependencies.zip", "$d\deps.zip"); $web.DownloadFile("$base/Microsoft.DesktopAppInstaller_8wekyb3d8bbwe.msixbundle", "$d\winget.msixbundle")
Expand-Archive "$d\deps.zip" "$d\deps" -Force
Add-AppxPackage "$d\winget.msixbundle" -DependencyPath @(Get-ChildItem "$d\deps\x64" -File | ForEach-Object FullName)
$winget = Join-Path (Get-AppxPackage Microsoft.DesktopAppInstaller).InstallLocation 'winget.exe'; Set-WinHomeLocation 217
$want = 'ai.copilot-app', 'apps.office-hub', 'apps.teams', 'apps.outlook-new', 'apps.clipchamp', 'apps.solitaire', 'apps.news', 'apps.weather', 'apps.todo', 'apps.sticky-notes', 'apps.feedback-hub', 'apps.phone-link', 'apps.power-automate',
    'apps.get-help', 'apps.quick-assist', 'apps.xbox-app', 'apps.game-bar', 'apps.bing-search', 'apps.widgets', 'apps.dev-home', 'apps.family', 'apps.movies-tv', 'apps.media-player', 'apps.camera', 'apps.sound-recorder', 'apps.clock',
    'apps.paint', 'apps.photos', 'apps.calculator', 'apps.notepad', 'apps.snipping-tool', 'apps.terminal'
$entries = @(Get-WinshearCatalog | Where-Object { $_.id -in $want })
$rows = foreach ($e in $entries) {
    foreach ($a in $e.actions | Where-Object { $_.storeId }) {
        $p = Start-Process $winget "install --id $($a.storeId) --source msstore --accept-package-agreements --accept-source-agreements --silent" -WindowStyle Hidden -PassThru
        if (-not $p.WaitForExit(75000)) { $p.Kill() }
        $x = @(Get-AppxPackage $a.name)
        $mb = [Math]::Round((($x | ForEach-Object { Get-ChildItem -LiteralPath $_.InstallLocation -Recurse -File -Force -ErrorAction SilentlyContinue } | Measure-Object Length -Sum).Sum / 1MB), 1)
        "{0,4:n0}s {1,-22} {2,-45} {3,7} MB" -f $clock.Elapsed.TotalSeconds, $e.id, $a.name, $mb | Out-Host
        [pscustomobject]@{ id = $e.id; level = $e.level; package = $a.name; storeId = $a.storeId; installed = [bool]$x; mb = $mb }
    }
}
$in = @($rows | Where-Object installed | ForEach-Object { $_.id } | Select-Object -Unique)
$r = @(Invoke-WinshearApply @($entries | Where-Object { $_.id -in $in }))
$left = @($rows | Where-Object { $_.installed -and (Get-AppxPackage $_.package) }); $gone = @($r | Where-Object Status -eq 'applied').Count
foreach ($x in $rows) { $x | Add-Member removed ([bool]($x.installed -and -not (Get-AppxPackage $x.package))) }
@{ apps = $rows; edgeMB = [int]((Get-ChildItem "${env:ProgramFiles(x86)}\Microsoft\Edge" -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum / 1MB) } | ConvertTo-Json -Depth 4 | Set-Content C:\out\apps.json -Encoding utf8
"$($in.Count) entries installed, $gone removed, $([int]($rows | Where-Object removed | Measure-Object mb -Sum).Sum) MB"; $r | Where-Object Status -ne 'applied' | ForEach-Object { "$($_.Status) $($_.Id): $($_.Errors)" }; $rows | Where-Object { -not $_.installed } | ForEach-Object { "not installed: $($_.id) $($_.package) $($_.storeId)" }
"$($left.Count) failures"; exit $left.Count
