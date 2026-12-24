<#
.SYNOPSIS
Applies the extreme preset in a sandbox, restarts it, checks and measures, undoes, restarts and compares.
.DESCRIPTION
Takes about 8 minutes: three starts of Windows and an equal idle time before each measurement. Results in out\restart-*.
#>
#Requires -Version 7
param([string]$Set = 'extreme')
$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path "$PSScriptRoot\..\..").Path; $out = (New-Item -ItemType Directory -Force "$repo\out\restart-$(Get-Date -f yyyyMMdd-HHmmss)").FullName
$mutex = [Threading.Mutex]::new($false, 'winshear-sandbox'); try { [void]$mutex.WaitOne() } catch [Threading.AbandonedMutexException] { }
$id = $null
function Exec([string]$command, [string]$login = 'ExistingLogin') { if ((wsb exec --id $id -r $login -c $command --raw 2>&1 | Out-String) -match '"ExitCode":\s*(-?\d+)') { [int]$Matches[1] } else { $null } }
function Wait-Login { $end = (Get-Date).AddSeconds(120); do { if ((Get-Date) -gt $end) { throw 'Nobody is signed in after 120 s: Windows did not start properly' }; Start-Sleep 3 } until ((Exec 'cmd /c exit 0') -eq 0) }
function Restart-Guest { [void](Exec 'cmd /c shutdown /r /t 0' 'System'); Start-Sleep 12; Wait-Login; "restarted $(Get-Date -f T)" }
try {
    for ($i = 0; -not $id; $i++) { try { $id = (wsb start --raw 2>&1 | Out-String | ConvertFrom-Json).Id } catch { if ($i -ge 180) { throw }; Start-Sleep 10 } }   # another program may have one open
    wsb share --id $id -f $repo -s C:\repo --raw | Out-Null; wsb share --id $id -f $out -s C:\out --allow-write --raw | Out-Null
    Start-Process wsb -ArgumentList "connect --id $id" -WindowStyle Minimized; Wait-Login
    $bad = 0
    foreach ($step in 'before', 'after', 'restored') {
        Restart-Guest
        $code = Exec "cmd /c powershell -NoProfile -ExecutionPolicy Bypass -File C:\repo\tests\presets\restart-step.ps1 -Step $step -Set $Set > C:\out\$step.log 2>&1"
        "== $step (exit $code)"; Get-Content "$out\$step.log"; if ($code) { $bad++ }
    }
    "$bad failures. $out"
} finally { if ($id) { wsb stop --id $id --raw | Out-Null }; $mutex.ReleaseMutex() }
exit $bad
