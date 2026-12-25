# Applies a whole preset (or every optional entry), checks it, undoes it and compares with what was there, asking Windows' own tools
# (reg, sc, schtasks) instead of the engine. Writes C:\out\<Set>.json. Sandbox only, -As User. Called by the small scripts next to it.
param([Parameter(Mandatory)][string]$Set, [string[]]$Skip = @())
. "$PSScriptRoot\common.ps1"
Say "$Set`: $($picked.Count) entries, build $($ctx.Build) $($ctx.Edition)"
$was = Picture; $h0 = Health; $m0 = Get-WinshearMeasure
Say "before: $($was.Count) targets"
$mark = @{ t = 0 }
$r = @(Invoke-WinshearApply $picked -OnProgress { param($n, $of, $e, $res) if (-not $res) { $mark.t = $clock.Elapsed.TotalSeconds; if ($e) { $mark.id = $e.id; Set-Content C:\out\now.txt "$n/$of $($e.id)" } } elseif ($clock.Elapsed.TotalSeconds - $mark.t -gt 3) { Write-Host ("       slow: {0} {1:n0} s" -f $e.id, ($clock.Elapsed.TotalSeconds - $mark.t)) } })
$count = $r | Group-Object Status | ForEach-Object { "$($_.Count) $($_.Name)" }
Say "applied: $($count -join ', ')"
$r | Where-Object { $_.Status -in 'failed', 'partial' } | ForEach-Object { "       $($_.Status) $($_.Id): $($_.Errors -join ' | ')" }
$st = @($r | Where-Object { $_.Status -in 'applied', 'already' } | ForEach-Object { $_.Entry } | Get-WinshearStatus | Where-Object { $_.Status -notin 'applied', 'absent' })
if ($st) { $fail++; Say "FAIL: reported as applied but not detected: $($st.Id -join ', ')" }
$again = @(Invoke-WinshearApply @($r | Where-Object { $_.Status -eq 'applied' -and -not ($_.Entry.actions | Where-Object { $_.name -in 'component-cleanup', 'disk-cleanup' }) } | ForEach-Object { $_.Entry }) | Where-Object { $_.Status -notin 'already', 'absent' })
if ($again) { $fail++; Say "FAIL: a second run changed something: $($again.Id -join ', ')" } else { Say 'second run changes nothing' }
Start-Sleep 5; $h1 = Health; $m1 = Get-WinshearMeasure
Say "health after: $(($h1.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join ' ')"
$lost = @($h0.Keys | Where-Object { $h0[$_] -and -not $h1[$_] }); if ($lost) { $(if ($Set -ne 'optional') { $fail++; 'FAIL' } else { 'note' }) + ": lost $($lost -join ', ')" }
$made = @(Get-Content "$env:ProgramData\winshear\journal.jsonl" -Encoding UTF8 | ForEach-Object { ConvertFrom-Json $_ } | Where-Object { $_.before } | ForEach-Object { $_.before.created; $_.before.group | ForEach-Object { $_.before.created } } | Where-Object { $_ } | Select-Object -Unique)
if (-not $made) { $fail++; Say 'FAIL: the journal does not say which keys were made' }
$u = @(Invoke-WinshearUndo)
Say "undone: $(($u | Group-Object Status | ForEach-Object { "$($_.Count) $($_.Name)" }) -join ', ')"
$u | Where-Object { $_.Status -notin 'restored', 'already' } | ForEach-Object { "       $($_.Status) $($_.Entry) $(Get-ActionText $_.Action): $($_.Error)" }
$now = Picture; $diff = @($was.Keys + $now.Keys | Select-Object -Unique | Where-Object { [string]$was[$_] -cne [string]$now[$_] -and $_ -notlike '*|LegacyDefaultPrinterMode' -and $_ -notlike '*\Software\Classes\ms-gamebar*' -and $_ -notin 'key|HKLM\SOFTWARE\Policies\Microsoft\Windows Defender', 'key|HKLM\SOFTWARE\Policies\Microsoft\Dsh' })   # The Game Bar that comes back is newer and registers ms-gamebar itself; Windows itself turns LegacyDefaultPrinterMode from -1 into 0, the same thing; Defender adds a "Policy Manager" key to the first; UCPD does not let the second go, empty
# Windows makes keys of its own meanwhile, some of them empty. The journal says whose a key is: before each change the engine writes there which ones it has to make.
# One that it did not make, or that has values inside (ours are looked at one by one), is not something left behind
$theirs = @($diff | Where-Object { $_ -like 'key|*' -and [string]$was[$_] -eq 'False' -and [string]$now[$_] -eq 'True' } | Where-Object {
    $sub = $_ -replace '^key\|[^\\]+\\'; $ours = @($made | Where-Object { "$sub\".StartsWith("$_\", 'OrdinalIgnoreCase') }).Count
    $k = Get-Item -LiteralPath "Registry::$($_.Substring(4) -replace '^HKU\\', 'HKEY_USERS\' -replace '^HKLM\\', 'HKEY_LOCAL_MACHINE\')" -ErrorAction SilentlyContinue
    $in = @(@($k) + @(if ($k) { Get-ChildItem -LiteralPath $k.PSPath -Recurse -ErrorAction SilentlyContinue }) | Where-Object { $_.ValueCount } | ForEach-Object { "$($_.PSChildName): $($_.Property -join ', ')" })
    Write-Host (Say "note: new key $_, made by $(if ($ours) { 'winshear' } else { 'Windows' }), values: $(if ($in) { $in[0..4] -join '; ' } else { 'none' })"); -not $ours -or $in })
$diff = @($diff | Where-Object { $_ -notin $theirs })
if ($diff) { $fail++; Say "FAIL: $($diff.Count) targets differ after undo"; $diff | Select-Object -First 25 | ForEach-Object { "       $_`: [$($was[$_] -replace '\s+', ' ')] -> [$($now[$_] -replace '\s+', ' ')]" } } else { Say "identical after undo: all $($was.Count) targets" }
$h2 = Health; $lost = @($h0.Keys | Where-Object { $h0[$_] -and -not $h2[$_] }); if ($lost) { $fail++; Say "FAIL: after undo still lost $($lost -join ', ')" }
[ordered]@{ set = $Set; build = "$($ctx.Build).$($ctx.Revision)"; edition = $ctx.Edition; skipped = $Skip; targets = $was.Count; differences = $diff; before = $m0; after = $m1; health = $h1
    entries = @($r | ForEach-Object { $id = $_.Id; [ordered]@{ id = $id; apply = $_.Status; errors = @($_.Errors); undo = @($u | Where-Object Entry -eq $id | ForEach-Object { $_.Status } | Select-Object -Unique) } }) } |
    ConvertTo-Json -Depth 8 | Set-Content "C:\out\$Set.json" -Encoding utf8
Say "$fail failures"; exit $fail
