# Runs the engine tests one after another in one sandbox (they share the journal, so not in parallel). -Only 'policy,temp' for some of them.
param([string]$Only = 'engine,policy,extras,procedures,values,temp,disk')
$n = 0; $clock = [Diagnostics.Stopwatch]::StartNew()
foreach ($t in $Only.Split(',')) { "== $t, at $([int]$clock.Elapsed.TotalSeconds) s"; & powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$PSScriptRoot\$t.tests.ps1"; $n += $LASTEXITCODE }; exit $n
