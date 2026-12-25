<#
.SYNOPSIS
Every check that needs no test machine, at once. Changes nothing in Windows. Run it before every commit; GitHub runs it on every push.
.DESCRIPTION
Rewrites the generated docs (docs/TESTED.md, docs/GAINS.md) and fails if they were out of date: commit them then.
Exit code: number of checks that failed.
#>
#Requires -Version 7
$ErrorActionPreference = 'Stop'; $root = (Resolve-Path "$PSScriptRoot\..").Path; Set-Location $root
$env:WINSHEAR_NO_APPLY = '1'; $env:PYTHONIOENCODING = 'utf-8'
$checks = [ordered]@{
    'catalogue follows docs/SCHEMA.md' = { pwsh -NoProfile -File tools/Test-Catalog.ps1; $LASTEXITCODE }
    'every engine message has words in both languages' = { powershell.exe -NoProfile -ExecutionPolicy Bypass -File tests/ui/messages.ps1; $LASTEXITCODE }
    'generated docs are up to date' = {
        $docs = 'docs/TESTED.md', 'docs/GAINS.md', 'README.md', 'README.es.md'; $bad = 0
        $was = $docs | ForEach-Object { [IO.File]::ReadAllText("$PWD/$_") -replace "`r" }
        foreach ($p in 'tested', 'gains') { $o = python "tools/data/$p.py" 2>&1; if ($LASTEXITCODE) { $bad++; $o } }
        for ($i = 0; $i -lt $docs.Count; $i++) { if (([IO.File]::ReadAllText("$PWD/$($docs[$i])") -replace "`r") -cne $was[$i]) { $bad++; "$($docs[$i]) was out of date; it is rewritten now, commit it" } }
        $n = @(Get-ChildItem catalog/*.json | ForEach-Object { (Get-Content $_ -Raw | ConvertFrom-Json).entries }).Count   # the figure written by hand in the headers
        foreach ($f in 'README.md', 'README.es.md', 'CHANGELOG.md') { if ((Get-Content $f -Raw) -notmatch "\b$n (changes|cambios|entries)") { $bad++; "$f does not say $n entries" } }
        $bad
    }
    'CHANGELOG.md says what is new in VERSION' = {
        $v = (Get-Content VERSION -Raw).Trim(); if ($v -match '^\d+\.\d+\.\d+$' -and (Get-Content CHANGELOG.md) -match "^## $([regex]::Escape($v))( |$)") { 0 } else { "there is no section '## $v'"; 1 }
    }
    'scripts parse in Windows PowerShell, and those with accents have a BOM' = {
        powershell.exe -NoProfile -Command {
            $bad = 0
            $all = @(git ls-files -co --exclude-standard '*.ps1' '*.psm1'); if ($all.Count -lt 20) { 'git gives no list of files'; return 1 }
            foreach ($f in $all) {
                $e = $null; $b = [IO.File]::ReadAllBytes("$PWD\$f"); $seven = [Text.Encoding]::UTF8.GetString($b) -match '#Requires -Version 7|PowerShell 7 module'
                if (-not $seven) { [void][Management.Automation.Language.Parser]::ParseFile("$PWD\$f", [ref]$null, [ref]$e); foreach ($x in $e) { $bad++; "$f`:$($x.Extent.StartLineNumber) $($x.Message)" } }
                if (-not $seven -and ($b | Where-Object { $_ -gt 127 } | Select-Object -First 1) -and -not ($b[0] -eq 0xEF -and $b[1] -eq 0xBB)) { $bad++; "$f has accents or symbols and no UTF-8 BOM" }
            }
            $bad
        }
    }
    'every test starts with the guard' = {
        # Read, never run: a test whose guard is broken must not find that out on somebody's PC
        $bad = 0
        # These change nothing where they run: they start machines, read files, or only call tests that have the guard
        $free = 'tests/guard.ps1', 'tests/ui/messages.ps1', 'tests/sandbox/Invoke-Sandbox.ps1', 'tests/sandbox/Test-Restart.ps1', 'tests/sandbox/selftest/pass.ps1', 'tests/sandbox/selftest/fail.ps1', 'tests/vm/Measure-Gains.ps1', 'tests/engine/all.ps1', 'tests/presets/extreme.ps1', 'tests/presets/optional.ps1'
        $all = @(git ls-files -co --exclude-standard 'tests/*.ps1'); if ($all.Count -lt 15) { 'git gives no list of tests'; $bad++ }
        foreach ($f in $all | Where-Object { $_ -notin $free }) {
            $ast = [Management.Automation.Language.Parser]::ParseFile("$PWD/$f", [ref]$null, [ref]$null)
            $first = [string]$ast.EndBlock.Statements[0].Extent.Text; $to = if ($first -match '^\. "\$PSScriptRoot\\([\w.\\]+)"$') { [IO.Path]::GetFullPath((Join-Path (Split-Path "$PWD/$f") $Matches[1])) }
            if ($to -notin "$PWD\tests\guard.ps1", "$PWD\tests\presets\common.ps1") { $bad++; "$f must start with the guard: . `"`$PSScriptRoot\..\guard.ps1`"" }
        }
        # without the variable that makes it refuse for another reason; this process runs nothing else
        $r = powershell.exe -NoProfile -ExecutionPolicy Bypass -Command '[Environment]::SetEnvironmentVariable("WINSHEAR_NO_APPLY", $null); . ./tests/guard.ps1; "went on"' 2>&1 | Out-String
        if ($r -match 'went on' -or $r -notmatch 'Refusing') { $bad++; 'guard.ps1 does not stop this PC' }
        $bad
    }
    'nothing running as administrator is opened through the registry of the person' = {
        # Start-Process looks there for how to open even an .exe. Asking for administrator needs it, and there nothing is elevated yet
        $hits = @(git grep -nE --untracked 'Start-Process|Invoke-Item' -- engine ui get.ps1 uninstall.ps1 | Where-Object { $_ -notmatch '-Verb RunAs|:\s*#' }); if ($LASTEXITCODE -notin 0, 1) { 'git could not look'; return 1 }
        $hits; $hits.Count
    }
    'no personal data in the files' = {
        $hits = @(git grep -nIiE --untracked 'C:[\\/]+Users[\\/]+[a-z0-9._-]+|[a-z0-9._%+-]+@(gmail|outlook|hotmail|yahoo|live|icloud)\.[a-z]+|S-1-5-21-[0-9]{6,}|gh[pousr]_[A-Za-z0-9]{20,}|BEGIN [A-Z ]*PRIVATE KEY' -- . | Where-Object { $_ -notmatch 'Users[\\/]+(Public|Default|tester|you)\b' -and $_ -notmatch '^tools/Check\.ps1' })
        if ($LASTEXITCODE -notin 0, 1) { 'git could not look'; return 1 }
        $hits; $hits.Count
    }
    'documents are for anyone, not notes about one PC' = {
        $hits = @(git grep -nIiE --untracked "\bthe owner|\bthis host\b|\bthe host\b|\bon this PC\b|this session|orchestrator or|notes/" -- '*.md'); if ($LASTEXITCODE -notin 0, 1) { 'git could not look'; return 1 }
        $hits += @(git grep -nIiP --untracked '[\x{00E1}\x{00E9}\x{00ED}\x{00F3}\x{00FA}\x{00F1}\x{00BF}\x{00A1}]' -- tools .github '*.md' ':!README*.md' ':!docs/SCHEMA.md' ':!tools/Check.ps1'); if ($LASTEXITCODE -notin 0, 1) { 'git could not look'; return 1 }   # Spanish is for what the user reads
        $hits; $hits.Count
    }
}
$clock = [Diagnostics.Stopwatch]::StartNew()
$jobs = foreach ($n in $checks.Keys) { [pscustomobject]@{ Name = $n; Job = Start-ThreadJob -ThrottleLimit 8 -ArgumentList $root, ([string]$checks[$n]) { param($r, $code) $ErrorActionPreference = 'Continue'; Set-Location $r; & ([scriptblock]::Create($code)) } } }
$fail = 0
foreach ($j in $jobs) {
    $out = @(Receive-Job $j.Job -Wait 2>&1); $code = "$($out | Select-Object -Last 1)"; $ok = $code -eq '0'   # a check ends with its number of problems; anything else is a crash
    if (-not $ok) { $fail++ }
    "$(if ($ok) { 'ok   ' } else { 'FAIL ' }) $($j.Name)"; if (-not $ok) { $out | Select-Object -Last 40 | ForEach-Object { "        $_" } }
}
"$fail failures, $([int]$clock.Elapsed.TotalSeconds) s"; exit $fail
