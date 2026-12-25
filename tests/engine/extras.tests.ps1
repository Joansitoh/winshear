# What touches a person's own files or Defender's preferences: applied, read with Windows' own tools, undone. Full test machine; the sandbox has no Store.
. "$PSScriptRoot\..\guard.ps1"
Import-Module C:\repo\engine\winshear.psm1
$fail = 0; $cat = @(Get-WinshearCatalog)
function Check($name, $ok, $more) { if ($ok) { "ok    $name  $more" } else { "FAIL  $name  $more"; $script:fail++ } }
function Entry($id) { $cat | Where-Object id -eq $id }
function Trip($id, [scriptblock]$look) {
    $e = Entry $id; $was = [string](& $look); $s = (Get-WinshearStatus $e).Status
    if ($s -in 'absent', 'unsupported') { "note  $id is $s here"; return }
    $r = Invoke-WinshearApply $e; $now = [string](& $look)
    Check "$id applied" ($r.Status -eq 'applied' -and (Get-WinshearStatus $e).Status -eq 'applied' -and $now -ne $was) "$($r.Status) $($r.Errors)"
    Check "$id again changes nothing" ((Invoke-WinshearApply $e).Status -eq 'already')
    $u = @(Invoke-WinshearUndo); $end = [string](& $look)
    Check "$id undone" (-not @($u | Where-Object Status -ne 'restored').Count -and $end -eq $was) "$($u.Status) $($u.Error)"
}
$start = "$env:LOCALAPPDATA\Packages\Microsoft.Windows.StartMenuExperienceHost_cw5n1h2txyewy\LocalState\start2.bin"; $store = "$env:LOCALAPPDATA\Packages\Microsoft.WindowsStore_8wekyb3d8bbwe\LocalState\store.db"
if (Test-Path $start) { $pins = (Get-FileHash $start).Hash }   # Start rewrites its file, so the copy is what can be compared
Trip 'shell.start-unpin-all' { if (Test-Path "$start.winshear") { "emptied, what was there kept: $((Get-FileHash "$start.winshear").Hash -eq $pins)" } else { 'as it was' } }
Check 'no copy of the pins left behind' (-not (Test-Path "$start.winshear"))
if (-not (Test-Path $store)) { 'note  no store.db here (usual in Europe): an example is made to test the permission'; New-Item -ItemType Directory -Force (Split-Path $store) | Out-Null; Set-Content $store 'x' }
Trip 'shell.store-search' { try { [IO.File]::OpenRead($store).Close(); 'open' } catch { 'closed' } }
Trip 'security.defender-light-scans' { $p = try { Get-MpPreference -ErrorAction Stop } catch { $null }; "$($p.DisableCpuThrottleOnIdleScans) $((Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Scan' -ErrorAction SilentlyContinue).AvgCPULoadFactor)" }
foreach ($id in 'telemetry.compat-sampling', 'services.search-index-battery', 'browsers.chrome-ai-features') { $a = (Entry $id).actions; Trip $id { ($a | ForEach-Object { cmd /c "reg query ""$($_.path)"" /v $($_.name) 2>nul" | Where-Object { $_ -match 'REG_' } }) -join ';' } }
# --- three cases of the review before publishing
# a long list of pins: more than fits in a command line
if (Test-Path $start) {
    $real = [IO.File]::ReadAllBytes($start); $long = New-Object byte[] 40000; (New-Object Random 7).NextBytes($long)
    Get-Process StartMenuExperienceHost -ErrorAction SilentlyContinue | Stop-Process -Force; [IO.File]::WriteAllBytes($start, $long); $want = (Get-FileHash $start).Hash
    $r = Invoke-WinshearApply (Entry 'shell.start-unpin-all'); $kept = (Get-FileHash "$start.winshear" -ErrorAction SilentlyContinue).Hash
    $u = @(Invoke-WinshearUndo); Check 'a list of pins of 40 KB is kept and comes back' ($r.Status -eq 'applied' -and $kept -eq $want -and $u[0].Status -eq 'restored') "$($r.Status) $($u.Status) $($u.Error)"
    [IO.File]::WriteAllBytes($start, $real)
}
# the Store's file disappears between applying and undoing
$r = Invoke-WinshearApply (Entry 'shell.store-search'); icacls.exe $store /remove:d '*S-1-1-0' | Out-Null; Remove-Item $store -Force
$u = @(Invoke-WinshearUndo); Check 'undo when the file is gone' ($r.Status -eq 'applied' -and -not @($u | Where-Object Status -notin 'restored', 'already').Count) "$($r.Status) $($u.Status) $($u.Error)"
# a command planted as OneDrive's uninstaller may run, but only with the person's rights
$key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\OneDriveSetup.exe'; $was = (Get-ItemProperty $key -ErrorAction SilentlyContinue).UninstallString; $mark = "$env:PUBLIC\rights.txt"; Remove-Item $mark -ErrorAction SilentlyContinue
New-Item $key -Force | Out-Null; Set-ItemProperty $key UninstallString "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe -NoProfile -Command `"whoami.exe /groups | Set-Content '$mark'; Remove-Item '$key'`""
$null = Invoke-WinshearApply (Entry 'browsers.onedrive-uninstall'); $rights = [string](Get-Content $mark -ErrorAction SilentlyContinue)
# Windows' own Administrator (500) and the sandbox's account (504) have no lesser rights to give
$full = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value -match $(if ((Get-ItemProperty HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System).FilterAdministratorToken -eq 1) { '-504$' } else { '-50[04]$' })
if ($full) { 'note  every program of this account has full rights: the next one only says that it ran'; if ($rights) { $rights = 'ran' } }
Check 'a planted uninstaller gets no administrator rights' ($rights -and $rights -notmatch 'S-1-16-(12288|16384)') "$(if (-not $rights) { 'it did not run' })"
if ($was) { New-Item $key -Force | Out-Null; Set-ItemProperty $key UninstallString $was }
"$fail failures"; exit $fail
