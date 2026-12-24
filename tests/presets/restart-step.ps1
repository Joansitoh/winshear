# One step of tests/sandbox/Test-Restart.ps1 or tests/vm/Measure-Gains.ps1, inside the machine. Results go to C:\out.
param([ValidateSet('before', 'after', 'restored')][string]$Step, [string]$Set = 'extreme', [string[]]$Skip = @(), [int]$IdleSec = 75, [switch]$NoUndo)
. "$PSScriptRoot\common.ps1"
# Same conditions every time: signed in, nothing of ours running, the same number of seconds after the start of Windows.
do { Start-Sleep 2; $up = ((Get-Date) - (Get-CimInstance Win32_OperatingSystem).LastBootUpTime).TotalSeconds } while ($up -lt $IdleSec)
$samples = 1..3 | ForEach-Object { Get-WinshearMeasure; Start-Sleep 2 }
$m = [ordered]@{ uptime = [int]$up }; foreach ($p in $samples[0].PSObject.Properties.Name) { $m[$p] = ($samples | ForEach-Object { $_.$p } | Sort-Object)[1] }   # median
$svc = @(Get-CimInstance Win32_Service -Filter "State='Running'"); $h = Health; $pic = Picture
[ordered]@{ step = $Step; measure = $m; health = $h; private = @(Get-CimInstance Win32_PerfFormattedData_PerfProc_Process | Where-Object { $_.IDProcess -and $_.Name -ne '_Total' } | Sort-Object WorkingSetPrivate -Descending | ForEach-Object { $id = $_.IDProcess; [ordered]@{ name = $_.Name -replace '#\d+$'; mb = [Math]::Round($_.WorkingSetPrivate / 1MB, 1); services = @($svc | Where-Object ProcessId -eq $id | ForEach-Object { $_.Name }) } }); processes = @(Get-Process | Group-Object Name | Sort-Object Name | ForEach-Object { "$($_.Name) $($_.Count)" }) } | ConvertTo-Json -Depth 5 | Set-Content "C:\out\$Step.json" -Encoding utf8
Say "$Step`: $($m | ConvertTo-Json -Compress)"; Say "health: $(($h.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join ' ')"
if ($Step -eq 'before') {
    $pic | ConvertTo-Json -Depth 4 | Set-Content C:\out\picture.json -Encoding utf8
    $r = @(Invoke-WinshearApply $picked); Say "applied: $(($r | Group-Object Status | ForEach-Object { "$($_.Count) $($_.Name)" }) -join ', ')"
    @($r | Where-Object { $_.Status -eq 'applied' } | ForEach-Object { $_.Id }) | ConvertTo-Json | Set-Content C:\out\applied.json -Encoding utf8
} elseif ($Step -eq 'after') {
    $ids = @(Get-Content C:\out\applied.json -Raw | ConvertFrom-Json | ForEach-Object { $_ })
    $back = @($catalog | Where-Object { $_.id -in $ids } | Get-WinshearStatus | Where-Object { $_.Status -notin 'applied', 'absent' })
    if ($back) { Say "changed back by Windows after the restart: $($back.Id -join ', ')"; $back.Details | Where-Object { $_.State -eq 'off' } | ForEach-Object { "       $(Get-ActionText $_.Action)" } } else { Say "all $($ids.Count) applied entries survived the restart" }
    $lost = @($h.Keys | Where-Object { -not $h[$_] }); if ($lost) { $fail++; Say "FAIL: not working: $($lost -join ', ')" }
    if ($NoUndo) { exit $fail }
    $u = @(Invoke-WinshearUndo); Say "undone: $(($u | Group-Object Status | ForEach-Object { "$($_.Count) $($_.Name)" }) -join ', ')"
    $u | Where-Object { $_.Status -notin 'restored', 'already' } | ForEach-Object { "       $($_.Status) $($_.Entry) $(Get-ActionText $_.Action): $($_.Error)" }
} else {
    $was = @{}; (Get-Content C:\out\picture.json -Raw | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $was[$_.Name] = $_.Value }
    $diff = @(@($was.Keys) + @($pic.Keys) | Select-Object -Unique | Where-Object { [string]$was[$_] -cne [string]$pic[$_] })
    if ($diff) { $fail++; Say "FAIL: $($diff.Count) targets differ after undo and restart"; $diff | Select-Object -First 25 | ForEach-Object { "       $_`: [$($was[$_] -replace '\s+', ' ')] -> [$($pic[$_] -replace '\s+', ' ')]" } } else { Say "identical after undo and restart: all $($was.Count) targets" }
}
exit $fail
