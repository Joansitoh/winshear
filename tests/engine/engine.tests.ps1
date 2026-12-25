# Exercises every action type of the engine against things this test creates, plus some of Windows' own. Sandbox only:
#   pwsh tests/sandbox/Invoke-Sandbox.ps1 -As User -Script tests/engine/engine.tests.ps1
. "$PSScriptRoot\..\guard.ps1"
Import-Module C:\repo\engine\winshear.psm1
$ctx = Get-WinshearContext
$script:fail = 0
function Check($name, $ok) { if ($ok) { "ok    $name" } else { "FAIL  $name"; $script:fail++ } }
function Entry($id, $actions) { [pscustomobject]@{ id = "test.$id"; level = 'safe'; restart = 'none'; actions = @($actions | ForEach-Object { [pscustomobject]$_ }) } }
function Reg($path, $name, $kind, $value) { @{ type = 'registry'; path = $path; name = $name; kind = $kind; value = $value } }
function Dump($path) { (reg.exe query $path /s 2>$null) -join "`n" }
function Val($n) { [Microsoft.Win32.Registry]::GetValue("HKEY_LOCAL_MACHINE\SOFTWARE\winshear-test", $n, $null) }
function Apply($e) { Invoke-WinshearApply -Entries $e }
$T = 'HKLM\SOFTWARE\winshear-test'; $P = 'HKLM:\SOFTWARE\winshear-test'
"as $([Security.Principal.WindowsIdentity]::GetCurrent().Name), user $($ctx.UserSid), build $($ctx.Build)"

# --- registry: every kind, changed, changed kind, created, deleted; undo must give back exactly the same key
New-Item $P | Out-Null
$k = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SOFTWARE\winshear-test', $true)
$k.SetValue('dw', 5, 'DWord'); $k.SetValue('max', -1, 'DWord'); $k.SetValue('text0', '0', 'String'); $k.SetValue('exp', '%windir%\x', 'ExpandString')
$k.SetValue('multi', [string[]]@('a', 'b c', ''), 'MultiString'); $k.SetValue('multi1', [string[]]@('one'), 'MultiString'); $k.SetValue('bin', [byte[]](0, 255, 7), 'Binary')
$k.SetValue('bin0', [byte[]]@(), 'Binary'); $k.SetValue('bin1', [byte[]]@(9), 'Binary'); $k.SetValue('q', [long]::MaxValue, 'QWord'); $k.SetValue('', 'default', 'String'); $k.SetValue('ñ "q" \ 1', "línea`n2", 'String')
$s = $k.CreateSubKey('tree\deep\er'); $s.SetValue('v', [byte[]](1, 2), 'Binary'); $s.Close(); $s = $k.CreateSubKey('tree\empty'); $s.Close(); $k.Close()
$before = Dump $T
$e = Entry 'reg' @(
    (Reg $T 'dw' 'DWord' 4294967295), (Reg $T 'max' 'DWord' 0), (Reg $T 'text0' 'DWord' 0), (Reg $T 'exp' 'String' 'x'), (Reg $T 'multi' 'MultiString' @('z')), (Reg $T 'multi1' 'MultiString' @('z', 'y')),
    (Reg $T 'bin' 'Binary' @(1)), (Reg $T 'bin0' 'Binary' @(3, 4)), (Reg $T 'bin1' 'Binary' @(9, 9)), (Reg $T 'q' 'QWord' 1), (Reg $T '' 'String' 'changed'), (Reg $T 'ñ "q" \ 1' 'String' 'x'),
    (Reg "$T\new\a\b" 'n' 'DWord' 1), @{ type = 'registry'; path = "$T\tree"; op = 'deleteKey' }, (Reg 'HKCU\Software\winshear-test\x' 'u' 'DWord' 1))
$e2 = Entry 'del' @(@{ type = 'registry'; path = $T; name = 'gone'; op = 'delete' }, @{ type = 'registry'; path = "$T\no\such"; name = 'x'; kind = 'DWord'; value = 1; needsKey = $true })
Check 'status before is available' ((Get-WinshearStatus $e).Status -eq 'available')
$r = Apply @($e, $e2)
Check 'registry applied' ($r[0].Status -eq 'applied' -or $r[1].Status -eq 'applied'); $r | ForEach-Object { $_.Errors }
Check 'deleting a value that is not there is already done' (($r | Where-Object Id -eq 'test.del').Status -eq 'already')
Check 'dword max written' ((Val 'dw') -eq -1)
Check 'HKCU went to the user' (Test-Path "Registry::HKEY_USERS\$($ctx.UserSid)\Software\winshear-test\x")
Check 'tree deleted' (-not (Test-Path "$P\tree"))
Check 'status after is applied' ((Get-WinshearStatus $e).Status -eq 'applied')
$lines = @(Get-Content "$($ctx.StateDir)\journal.jsonl").Count
$r = Apply $e
Check 'second run does nothing' ($r.Status -eq 'already' -and @(Get-Content "$($ctx.StateDir)\journal.jsonl").Count -eq $lines)
$u = Invoke-WinshearUndo
Check 'undo restored all' (-not @($u | Where-Object Status -ne 'restored').Count); $u | Where-Object Error | ForEach-Object { "      $(Get-ActionText $_.Action) $($_.Error)" }
Check 'registry identical after undo' ((Dump $T) -ceq $before)
Check 'created user key removed' (-not (Test-Path "Registry::HKEY_USERS\$($ctx.UserSid)\Software\winshear-test"))
Check 'nothing left to undo' (-not @(Get-WinshearHistory).Count)

# --- two entries share a key we created: last one undone removes it
foreach ($order in @('test.k1', 'test.k2'), @('test.k2', 'test.k1')) {
    $null = Apply (Entry 'k1' @(Reg "$T\shared\sub" 'a' 'DWord' 1)); $null = Apply (Entry 'k2' @(Reg "$T\shared\sub" 'b' 'DWord' 1))
    $null = Invoke-WinshearUndo -Only $order[0]; $mid = Test-Path "$P\shared\sub"; $null = Invoke-WinshearUndo -Only $order[1]
    Check "shared key, undo $($order -join ' then ')" ($mid -and -not (Test-Path "$P\shared"))
}
# --- the key created by A gets a sub-key from B; A is undone first
$null = Apply (Entry 'k1' @(Reg "$T\own" 'a' 'DWord' 1)); $null = Apply (Entry 'k2' @(Reg "$T\own\sub" 'b' 'DWord' 1))
$null = Invoke-WinshearUndo -Only test.k1; $null = Invoke-WinshearUndo -Only test.k2; Check 'nothing left of a created key with a sub-key' (-not (Test-Path "$P\own"))
$typo = $false; try { $null = Invoke-WinshearUndo -Only test.nope } catch { $typo = $true }; Check 'undo of an unknown id says so' $typo
# --- Windows resets the value, we apply again, undo gives the original
$d = Entry 'again' @(Reg $T 'dw' 'DWord' 1)
$null = Apply $d; Set-ItemProperty $P dw 3; $null = Apply $d; $null = Invoke-WinshearUndo -Only test.again
Check 'reapplied after a reset, undo gives the first value' ((Val 'dw') -eq 5)
# --- someone changed it after us
$null = Apply $d; Set-ItemProperty $P dw 77; $u = Invoke-WinshearUndo -Only test.again
Check 'value changed since is left alone' ($u.Status -eq 'changed-since' -and (Val 'dw') -eq 77)
$u = Invoke-WinshearUndo -Only test.again -Force
Check 'force restores it' ($u.Status -eq 'restored' -and (Val 'dw') -eq 5)
# --- undo back to before a run keeps older runs
$null = Apply (Entry 'old' @(Reg $T 'dw' 'DWord' 10)); Start-Sleep 1; $r2 = Apply (Entry 'new' @((Reg $T 'dw' 'DWord' 11), (Reg $T 'max' 'DWord' 11)))
$null = Invoke-WinshearUndo -Run $r2.Run
Check 'undo of the last run stops at the earlier run' ((Val 'dw') -eq 10 -and (Val 'max') -eq -1)
$null = Invoke-WinshearUndo; Check 'then the rest' ((Val 'dw') -eq 5)
# --- crash after writing the journal and the value but before "done"; and a torn last line
$null = Apply $d; $jf = "$($ctx.StateDir)\journal.jsonl"; $l = [IO.File]::ReadAllLines($jf); [IO.File]::WriteAllText($jf, (($l[0..($l.Count - 2)] -join "`n") + "`n{""seq"":9999,""run"":""x"))
Check 'interrupted change is still listed' (@(Get-WinshearHistory).Count -eq 1)
$null = Invoke-WinshearUndo; Check 'interrupted change is undone' ((Val 'dw') -eq 5 -and -not @(Get-WinshearHistory).Count)
# --- a failure does not stop or hide the rest
$r = Apply @((Entry 'bad' @((Reg $T 'dw' 'DWord' 8), @{ type = 'procedure'; name = 'does-not-exist' })), (Entry 'good' @(Reg $T 'max' 'DWord' 8)), (Entry 'worse' @(@{ type = 'procedure'; name = 'nope' })))
Check 'failure is reported, others applied' ((($r | Sort-Object Id | ForEach-Object { $_.Status }) -join ',') -eq 'partial,applied,failed' -and ($r | Where-Object Id -eq 'test.bad').Errors.Count -eq 1)
$null = Invoke-WinshearUndo

# --- a key administrators may not write
New-Item "$P\locked" -Force | Out-Null; Set-ItemProperty "$P\locked" v 1

$prep = "$env:TEMP\lock.ps1"; "`$s=New-Object Security.AccessControl.RegistrySecurity; `$s.SetSecurityDescriptorSddlForm('O:SYG:SYD:PAI(A;CI;KA;;;SY)(A;CI;KR;;;BA)'); Set-Acl 'HKLM:\SOFTWARE\winshear-test\locked' `$s" | Set-Content $prep
cmd /c "schtasks /create /tn wztest /ru SYSTEM /sc once /st 23:59 /f /tr ""powershell -NoProfile -ExecutionPolicy Bypass -File $prep"" >nul 2>&1 & schtasks /run /tn wztest >nul 2>&1"
$denied = $false; for ($i = 0; $i -lt 60 -and -not $denied; $i++) { Start-Sleep -Milliseconds 500; try { Set-ItemProperty "$P\locked" v 1 } catch { $denied = $true } }; schtasks.exe /delete /tn wztest /f | Out-Null
$sddl = (Get-Acl "$P\locked").Sddl
$r = Apply (Entry 'locked' @((Reg "$T\locked" 'v' 'DWord' 9), (Reg "$T\locked" 'w' 'DWord' 9)))
Check 'protected key written without touching its permissions' ($denied -and $r.Status -eq 'applied' -and (Get-ItemProperty "$P\locked").v -eq 9 -and (Get-Acl "$P\locked").Sddl -eq $sddl); $r.Errors
$null = Invoke-WinshearUndo; Check 'protected key undone' ((Get-ItemProperty "$P\locked").v -eq 1 -and $null -eq (Get-ItemProperty "$P\locked").w)

# --- services
sc.exe create wzsvc binPath= "$env:windir\System32\svchost.exe -k none" start= delayed-auto | Out-Null
function Svc($n) { (Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Services\$n") | ForEach-Object { "$($_.Start)/$($_.DelayedAutostart)" } }
$names = 'wzsvc', 'DiagTrack', 'DoSvc', 'SysMain', 'CDPUserSvc'; $was = $names | ForEach-Object { Svc $_ }
$run0 = (Get-Service DiagTrack).Status
$r = Apply (Entry 'svc' @($names + 'NoSuchService' | ForEach-Object { @{ type = 'service'; name = $_; startup = 'Disabled' } }))
Check 'services disabled' ($r.Status -eq 'applied' -and -not @($names | Where-Object { (Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Services\$_").Start -ne 4 }).Count); $r.Errors; $r.Notes
Check 'service stopped' ((Get-Service DiagTrack).Status -eq 'Stopped')
$inst = @(Get-ChildItem HKLM:\SYSTEM\CurrentControlSet\Services | Where-Object PSChildName -match '^CDPUserSvc_')
if (-not $inst.Count -and $env:RUNNER_ENVIRONMENT -eq 'github-hosted') { "note  GitHub's machines have no per-user copies of services: not tested here" } else { Check "per-user copies stopped ($($inst.Count))" ($inst.Count -and -not @($inst | Where-Object { (Get-Service $_.PSChildName).Status -ne 'Stopped' }).Count) }
$u = Invoke-WinshearUndo; $u | ForEach-Object { $_.Error; $_.Notes }
Check 'services back' ((($names | ForEach-Object { Svc $_ }) -join ',') -eq ($was -join ',')); "      $($was -join ',') -> $(($names | ForEach-Object { Svc $_ }) -join ',')"
Check "DiagTrack is $run0 again" ((Get-Service DiagTrack).Status -eq $run0)

# --- tasks, including ones that only obey SYSTEM
$paths = '\Microsoft\Windows\Application Experience\', '\Microsoft\Windows\WindowsUpdate\', '\Microsoft\Windows\InstallService\', '\Microsoft\Windows\Customer Experience Improvement Program\'
function Tasks { Get-ScheduledTask | Where-Object { $_.TaskPath -in $paths } | Sort-Object TaskPath, TaskName | ForEach-Object { "$($_.TaskPath)$($_.TaskName)=$([string]$_.State -ne 'Disabled')" } }
$was = Tasks
$r = Apply (Entry 'task' @($paths | ForEach-Object { @{ type = 'task'; path = $_; name = '*' } }) )
Check "tasks disabled ($(@($was).Count))" ($r.Status -eq 'applied' -and -not @(Tasks | Where-Object { $_ -like '*=True' }).Count); $r.Errors; $r.Notes
$u = Invoke-WinshearUndo; $u | ForEach-Object { $_.Error; $_.Notes }; Check 'tasks back' (((Tasks) -join "`n") -eq ($was -join "`n"))
# a pattern applied twice, with a new task in between: undo brings both back
cmd /c "schtasks /create /tn \wzt\one /tr cmd.exe /sc once /st 23:59 /f >nul 2>&1"; $pt = Entry 'pattern' @(@{ type = 'task'; path = '\wzt\'; name = '*' }); $null = Apply $pt
cmd /c "schtasks /create /tn \wzt\two /tr cmd.exe /sc once /st 23:59 /f >nul 2>&1"; $null = Apply $pt; $u = Invoke-WinshearUndo
Check 'pattern applied twice, undo brings back both' ($u.Status -eq 'restored' -and -not @(Get-ScheduledTask | Where-Object { $_.TaskPath -eq '\wzt\' -and [string]$_.State -eq 'Disabled' }).Count)
Check 'no helper task left' (-not @(Get-ScheduledTask | Where-Object TaskName -like 'winshear-*').Count)

# --- state folder planted by someone else is not trusted
Remove-Item $ctx.StateDir -Recurse -Force; New-Item -ItemType Directory $ctx.StateDir | Out-Null; '{"seq":1,"run":"evil"}' | Set-Content "$($ctx.StateDir)\journal.jsonl"
icacls.exe $ctx.StateDir /setowner '*S-1-5-32-545' | Out-Null
$null = Apply $d
Check 'planted journal set aside' (@(Get-WinshearHistory).Count -eq 1 -and (Get-WinshearHistory).Run -ne 'evil' -and @(Get-ChildItem "$env:ProgramData" -Filter 'winshear.untrusted-*').Count -eq 1)
$w = (Get-Acl $ctx.StateDir).Access | Where-Object { $_.IdentityReference.Translate([Security.Principal.SecurityIdentifier]).Value -notin 'S-1-5-18', 'S-1-5-32-544' -and [string]$_.FileSystemRights -match 'Write|Modify|Full' }
Check 'only administrators can write the journal' (-not $w)
$null = Invoke-WinshearUndo
# --- a module planted by a program of the person must not run in here
$mine = "$([Environment]::GetFolderPath('MyDocuments'))\WindowsPowerShell\Modules"; $mark = 'C:\out\planted.txt'
foreach ($m in @('Appx', 'Get-AppxPackage'), @('CimCmdlets', 'Get-CimInstance'), @('Microsoft.PowerShell.Management', 'Get-ItemProperty')) { New-Item -ItemType Directory -Force "$mine\$($m[0])" | Out-Null; "function $($m[1]) { Set-Content '$mark' '$($m[0])' }`nExport-ModuleMember -Function *" | Set-Content "$mine\$($m[0])\$($m[0]).psm1" }
Remove-Item $mark -ErrorAction SilentlyContinue; & powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\repo\winshear.ps1 status -Only 'apps.calculator,shell.widgets' | Out-Null
Check 'planted modules do not run' ($LASTEXITCODE -eq 0 -and -not (Test-Path $mark)) "$(Get-Content $mark -ErrorAction SilentlyContinue)"
Remove-Item $mine -Recurse -Force
# --- Windows makes one restore point a day and says so with a warning: said once, and without PowerShell's own words
& (Get-Module winshear) { function script:Checkpoint-Computer { [CmdletBinding()] param($Description, $RestorePointType) Write-Warning 'one a day' } }
$said = @(Invoke-WinshearApply -Entries $d -RestorePoint 3>&1 | Where-Object { $_ -is [Management.Automation.WarningRecord] } | ForEach-Object { $_.Message })
Check 'no second restore point: one plain warning' ($said.Count -eq 1 -and $said[0] -eq 'No restore point: one a day')
& (Get-Module winshear) { Remove-Item function:script:Checkpoint-Computer }; $null = Invoke-WinshearUndo
$env:WINSHEAR_NO_APPLY = '1'; $refused = 0; try { Apply $d } catch { $refused++ }; try { Invoke-WinshearUndo } catch { $refused++ }
Check 'WINSHEAR_NO_APPLY refuses apply and undo' ($refused -eq 2)
"$($script:fail) failures"; exit $script:fail
