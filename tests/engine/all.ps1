# Runs the engine tests one after another in one sandbox (they share the journal, so not in parallel).
$n = 0; foreach ($t in 'engine', 'policy', 'extras', 'procedures', 'temp', 'disk') { "== $t"; & powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$PSScriptRoot\$t.tests.ps1"; $n += $LASTEXITCODE }; exit $n
