<#
.SYNOPSIS
Runs scripts from this repo in a throwaway Windows Sandbox and returns one result per script.
.EXAMPLE
pwsh tests/sandbox/Invoke-Sandbox.ps1 -Script tests/a.ps1,tests/b.ps1
Several scripts run in parallel in the same sandbox, so they must not touch the same state.
In the sandbox the repo is C:\repo (read-only) and C:\out is the writable output folder.
#>
#Requires -Version 7
param(
    [Parameter(Mandatory)][string[]]$Script,
    [ValidateSet('System', 'User')][string]$As = 'System',
    [int]$TimeoutSec = 300,
    [string]$OutDir
)
$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path "$PSScriptRoot\..\..").Path
if (-not $OutDir) { $OutDir = Join-Path $repo "out\$(Get-Date -f yyyyMMdd-HHmmss)-$PID" }
$OutDir = (New-Item -ItemType Directory -Force $OutDir).FullName
$jobs = @($Script -split ',' | ForEach-Object {   # "pwsh -File" hands over a,b as one text
    $rel = [IO.Path]::GetRelativePath($repo, (Resolve-Path $_).Path)
    if ($rel.StartsWith('..') -or [IO.Path]::IsPathRooted($rel)) { throw "$_ is outside the repo" }
    [pscustomobject]@{ Rel = $rel; Name = $rel -replace '[\\/ ]', '_'; Proc = $null }
})

# Windows allows a single sandbox at a time, so concurrent callers queue here.
$mutex = [Threading.Mutex]::new($false, 'winshear-sandbox')
try { [void]$mutex.WaitOne() } catch [Threading.AbandonedMutexException] { }
$id = $null
try {
    # The mutex only covers this project. A sandbox opened by anything else on the PC is left alone and waited for.
    $giveUp = (Get-Date).AddMinutes(30)
    while (-not $id) {
        $raw = wsb start --raw 2>&1 | Out-String
        try { $id = ($raw | ConvertFrom-Json).Id } catch {
            if ($raw -notmatch 'APPSINGLEUSE|Cancelled' -or (Get-Date) -gt $giveUp) { throw "Sandbox did not start (is one already open?): $raw" }
            Start-Sleep 10
        }
    }
    foreach ($s in @($repo, 'C:\repo'), @($OutDir, 'C:\out', '--allow-write')) {
        $r = wsb share --id $id -f $s[0] -s $s[1] @($s | Select-Object -Skip 2) --raw 2>&1 | Out-String
        if ($LASTEXITCODE) { throw "Could not share $($s[0]): $r" }
    }
    $login = 'System'
    if ($As -eq 'User') {
        $login = 'ExistingLogin'
        Start-Process wsb -ArgumentList "connect --id $id" -WindowStyle Minimized
        $deadline = (Get-Date).AddSeconds(60)
        do {
            if ((Get-Date) -gt $deadline) { throw 'No user session in the sandbox after 60 s' }
            Start-Sleep 2
            $r = wsb exec --id $id -r ExistingLogin -c 'cmd /c exit 0' --raw 2>&1 | Out-String
        } until ($r -match '"ExitCode"')
    }
    foreach ($j in $jobs) {
        $cmd = "cmd /c powershell -NoProfile -ExecutionPolicy Bypass -File ""C:\repo\$($j.Rel)"" > C:\out\$($j.Name).log 2>&1"
        $psi = [Diagnostics.ProcessStartInfo]::new('wsb')
        $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        foreach ($a in 'exec', '--id', $id, '-r', $login, '-c', $cmd, '--raw') { $psi.ArgumentList.Add($a) }
        $j.Proc = [Diagnostics.Process]::Start($psi)
    }
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    $results = foreach ($j in $jobs) {
        $left = [Math]::Max(0, [int]($deadline - (Get-Date)).TotalMilliseconds)
        $code = if ($j.Proc.WaitForExit($left)) {
            $o = $j.Proc.StandardOutput.ReadToEnd()
            if ($o -match '"ExitCode":\s*(-?\d+)') { [int]$Matches[1] } else { "wsb error: $o$($j.Proc.StandardError.ReadToEnd())" }
        } else { $j.Proc.Kill(); 'timeout' }
        [pscustomobject]@{ Script = $j.Rel; ExitCode = $code; Log = Join-Path $OutDir "$($j.Name).log" }
    }
} finally {
    if ($id) { wsb stop --id $id --raw | Out-Null }
    $mutex.ReleaseMutex()
}
$results
if ($results.Where{ $_.ExitCode -ne 0 }) { exit 1 }
