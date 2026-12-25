# Policies that Windows only lets itself write (UCPD, from build 26300) and go through the local policy file; entries whose parts affect each other. -As User.
. "$PSScriptRoot\..\guard.ps1"
Import-Module C:\repo\engine\winshear.psm1
$fail = 0; $cat = @(Get-WinshearCatalog)
function Check($name, $ok, $more) { if ($ok) { "ok    $name  $more" } else { "FAIL  $name  $more"; $script:fail++ } }
function Dump($key) { (cmd /c "reg query ""$key"" /s 2>nul" | Where-Object { $_ -match '\sREG_' } | Out-String).Trim() }   # values only: Windows keeps the empty key
$dsh = 'HKLM\SOFTWARE\Policies\Microsoft\Dsh'; $pol = "$env:SystemRoot\System32\GroupPolicy\Machine\Registry.pol"
# a policy somebody already had in the file must survive all of it
& (Get-Module winshear) { Set-PolicyFile 'SOFTWARE\Policies\winshear-test' 'mine' (New-PolicyEntry 'SOFTWARE\Policies\winshear-test' 'mine' 7); Set-PolicyFile 'SOFTWARE\Policies\Microsoft\Dsh' 'AllowNewsAndInterests' (New-PolicyEntry 'SOFTWARE\Policies\Microsoft\Dsh' 'AllowNewsAndInterests' 1); Update-Policy }   # and one that says the opposite of ours
Check 'a policy arrives through the file' ((Get-ItemProperty HKLM:\SOFTWARE\Policies\winshear-test -ErrorAction SilentlyContinue).mine -eq 7)
$was = Dump $dsh
$both = @($cat | Where-Object id -in 'shell.widgets', 'shell.lockscreen-widgets')
$r = @(Invoke-WinshearApply $both)
Check 'widgets policies applied' (-not @($r | Where-Object Status -ne 'applied').Count) "$($r.Status) $($r.Errors)"
Check 'Windows shows it' ((Dump $dsh) -match 'AllowNewsAndInterests\s+REG_DWORD\s+0x0')
Check 'a second run changes nothing' (-not @(Invoke-WinshearApply $both | Where-Object Status -ne 'already').Count)
$u = @(Invoke-WinshearUndo); Check 'undone' (-not @($u | Where-Object Status -ne 'restored').Count) "$($u.Status) $($u.Error)"
$now = Dump $dsh; Check 'as it was' ($now -replace '\s' -eq ($was -replace '\s')) "[$was] -> [$now]"
$file = @(& (Get-Module winshear) { param($p) Read-PolicyFile $p } $pol)
Check 'the file holds what it held, the opposite one too' ($file.Count -eq 2 -and ($file.name -join ',') -eq 'mine,AllowNewsAndInterests' -and $file[1].bytes[-6] -eq 1 -and (Get-ItemProperty HKLM:\SOFTWARE\Policies\winshear-test).mine -eq 7) "$($file.name)"
Check 'nothing noted once undone' (-not @(& (Get-Module winshear) { Read-PolicyNotes }).Count)
# Windows does not take it: nothing may be left waiting in the file
$before = [Convert]::ToBase64String([IO.File]::ReadAllBytes($pol))
& (Get-Module winshear) { function script:Update-Policy { throw 'no network' } }
$bad = [pscustomobject]@{ id = 'test.late'; level = 'safe'; restart = 'none'; actions = @([pscustomobject]@{ type = 'registry'; path = 'HKLM\SOFTWARE\Policies\winshear-test'; name = 'mine'; kind = 'DWord'; value = 8 }) }
$r = Invoke-WinshearApply $bad
Check 'a policy Windows does not take is said to fail' ($r.Status -eq 'failed') $r.Errors
Check 'and the file is as it was' ([Convert]::ToBase64String([IO.File]::ReadAllBytes($pol)) -eq $before -and -not @(& (Get-Module winshear) { Read-PolicyNotes }).Count)
Import-Module C:\repo\engine\winshear.psm1 -Force
# a damaged file must not stop the undo of what never went through it
$plain = [pscustomobject]@{ id = 'test.plain'; level = 'safe'; restart = 'none'; actions = @([pscustomobject]@{ type = 'registry'; path = 'HKLM\SOFTWARE\Policies\winshear-test'; name = 'other'; kind = 'DWord'; value = 1 }) }
$r = Invoke-WinshearApply $plain; [IO.File]::WriteAllBytes($pol, [byte[]](1, 2, 3)); $u = @(Invoke-WinshearUndo); [IO.File]::WriteAllBytes($pol, [Convert]::FromBase64String($before))
Check 'undo works with a damaged policy file' ($r.Status -eq 'applied' -and $u[0].Status -eq 'restored') "$($u.Error)"
& (Get-Module winshear) { Set-PolicyFile 'SOFTWARE\Policies\winshear-test' 'mine' $null; Set-PolicyFile 'SOFTWARE\Policies\Microsoft\Dsh' 'AllowNewsAndInterests' $null; Update-Policy }; Check 'and they can go too' (-not (Get-ItemProperty HKLM:\SOFTWARE\Policies\winshear-test -ErrorAction SilentlyContinue).mine)
# the telemetry service writes its AutoLogger again as it stops
$e = $cat | Where-Object id -eq 'telemetry.diagtrack-service'; $first = (Get-WinshearStatus $e).Status; $r = Invoke-WinshearApply $e; Start-Sleep 5
Check 'telemetry service and its log stay off' ($r.Status -eq 'applied' -and (Get-WinshearStatus $e).Status -eq 'applied') "$($r.Status) $((Get-WinshearStatus $e).Status)"
$u = @(Invoke-WinshearUndo); Check 'and come back' (-not @($u | Where-Object Status -ne 'restored').Count -and (Get-WinshearStatus $e).Status -eq $first -and $first -ne 'applied') "$first -> applied -> $((Get-WinshearStatus $e).Status) $($u.Status) $($u.Error)"
"$fail failures"; exit $fail
