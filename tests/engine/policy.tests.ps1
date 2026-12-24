# Policies that Windows only lets itself write (UCPD, from build 26300) and go through the local policy file; entries whose parts affect each other. -As User.
. "$PSScriptRoot\..\guard.ps1"
Import-Module C:\repo\engine\winshear.psm1
$fail = 0; $cat = @(Get-WinshearCatalog)
function Check($name, $ok, $more) { if ($ok) { "ok    $name  $more" } else { "FAIL  $name  $more"; $script:fail++ } }
function Dump($key) { (cmd /c "reg query ""$key"" /s 2>nul" | Out-String).Trim() }
$dsh = 'HKLM\SOFTWARE\Policies\Microsoft\Dsh'; $pol = "$env:SystemRoot\System32\GroupPolicy\Machine\Registry.pol"
# a policy somebody already had in the file must survive all of it
& (Get-Module winshear) { Set-LocalPolicy 'SOFTWARE\Policies\winshear-test' 'mine' 7 }
Check 'a policy arrives through the file' ((Get-ItemProperty HKLM:\SOFTWARE\Policies\winshear-test -ErrorAction SilentlyContinue).mine -eq 7)
$was = Dump $dsh
$direct = $true; try { New-Item "HKLM:\SOFTWARE\Policies\Microsoft\Dsh" -Force -ErrorAction Stop | New-ItemProperty -Name AllowNewsAndInterests -Value 1 -PropertyType DWord -ErrorAction Stop | Out-Null; Remove-Item "HKLM:\SOFTWARE\Policies\Microsoft\Dsh" -Recurse } catch { $direct = $false }
"note  this Windows $(if ($direct) { 'lets' } else { 'does not let' }) a program write the widgets policy"
$both = @($cat | Where-Object id -in 'shell.widgets', 'shell.lockscreen-widgets')
$r = @(Invoke-WinshearApply $both); Check 'widgets policies applied' (-not @($r | Where-Object Status -ne 'applied').Count) "$($r.Status) $($r.Errors)"
Check 'Windows shows it' ((Dump $dsh) -match 'AllowNewsAndInterests\s+REG_DWORD\s+0x0')
Check 'a second run changes nothing' (-not @(Invoke-WinshearApply $both | Where-Object Status -ne 'already').Count)
$u = @(Invoke-WinshearUndo); Check 'undone' (-not @($u | Where-Object Status -ne 'restored').Count) "$($u.Status) $($u.Error)"
$now = Dump $dsh; Check 'as it was' ($now -replace '\s' -eq ($was -replace '\s')) "[$was] -> [$now]"
$file = @(& (Get-Module winshear) { param($p) Read-PolicyFile $p } $pol)
Check 'only the other policy is left in the file' ($file.Count -eq 1 -and $file[0].name -eq 'mine' -and (Get-ItemProperty HKLM:\SOFTWARE\Policies\winshear-test).mine -eq 7) "$($file.name)"
& (Get-Module winshear) { Set-LocalPolicy 'SOFTWARE\Policies\winshear-test' 'mine' $null }; Check 'and it can go too' (-not (Get-ItemProperty HKLM:\SOFTWARE\Policies\winshear-test -ErrorAction SilentlyContinue).mine)
# the telemetry service writes its AutoLogger again as it stops
$e = $cat | Where-Object id -eq 'telemetry.diagtrack-service'; $r = Invoke-WinshearApply $e; Start-Sleep 5
Check 'telemetry service and its log stay off' ($r.Status -eq 'applied' -and (Get-WinshearStatus $e).Status -eq 'applied') "$($r.Status) $((Get-WinshearStatus $e).Status)"
$u = @(Invoke-WinshearUndo); Check 'and come back' (-not @($u | Where-Object Status -ne 'restored').Count -and (Get-WinshearStatus $e).Status -eq 'available') "$($u.Status) $($u.Error)"
"$fail failures"; exit $fail
