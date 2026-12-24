# Applies a whole preset (or every optional entry), checks it, undoes it and compares with what was there, asking Windows' own tools
# (reg, sc, schtasks) instead of the engine. Writes C:\out\<Set>.json. Sandbox only, -As User. Called by the small scripts next to it.
param([Parameter(Mandatory)][string]$Set, [string[]]$Skip = @())
$ErrorActionPreference = 'Stop'
if (-not (Test-Path 'C:\repo') -or $env:WINSHEAR_NO_APPLY) { 'Refusing: this only runs inside the sandbox.'; exit 99 }
Import-Module C:\repo\engine\winshear.psm1
$ctx = Get-WinshearContext; $clock = [Diagnostics.Stopwatch]::StartNew(); $fail = 0
function Say($t) { '{0,5:n0}s  {1}' -f $clock.Elapsed.TotalSeconds, $t }
$catalog = @(Get-WinshearCatalog)
$picked = if ($Set -eq 'optional') { @($catalog | Where-Object level -eq 'optional') } else { @(Select-WinshearEntry $catalog -Preset $Set) }
$picked = @($picked | Where-Object { $id = $_.id; -not @($Skip | Where-Object { $id -like $_ }).Count })
Say "$Set`: $($picked.Count) entries, build $($ctx.Build) $($ctx.Edition)"

function Native([string]$line) { (cmd.exe /d /c "$line 2>nul" | Out-String).Trim() }
function Picture {
    # target -> text, read without the engine
    $p = @{}; $tasks = @{}; Get-ScheduledTask | ForEach-Object { $tasks["$($_.TaskPath)$($_.TaskName)"] = [string]$_.State -ne 'Disabled' }
    foreach ($a in $picked | ForEach-Object { $_.actions }) {
        if ($a.type -eq 'registry') {
            $path = $a.path -replace '^HKCU\\', "HKU\$($ctx.UserSid)\"
            $p["reg|$path|$($a.name)"] = if ($a.op -eq 'deleteKey') { Native "reg query ""$path"" /s" } elseif ($a.name) { Native "reg query ""$path"" /v ""$($a.name)""" } else { Native "reg query ""$path"" /ve" }
            $parts = $path.Split('\'); for ($i = 4; $i -le $parts.Count; $i++) { $k = $parts[0..($i - 1)] -join '\'; if (-not $p.ContainsKey("key|$k")) { $p["key|$k"] = [string](Test-Path -LiteralPath "Registry::$($k -replace '^HKLM', 'HKEY_LOCAL_MACHINE' -replace '^HKU', 'HKEY_USERS')") } }
        } elseif ($a.type -eq 'service') { $p["service|$($a.name)"] = ((Native "sc qc $($a.name)") -split "`n" | Where-Object { $_ -match 'START_TYPE|TIPO_INICIO' }) -join '' }
        elseif ($a.type -eq 'task') { foreach ($t in $tasks.Keys) { if ($t -like "$($a.path)$($a.name)") { $p["task|$t"] = [string]$tasks[$t] } } }
    }
    $p
}
function Health {
    [ordered]@{
        explorer = [bool](Get-Process explorer -ErrorAction SilentlyContinue); startMenu = [bool](Get-Process StartMenuExperienceHost -ErrorAction SilentlyContinue)
        dns = $(try { [bool][Net.Dns]::GetHostAddresses('www.microsoft.com') } catch { $false })
        https = $(try { [bool](Invoke-WebRequest 'https://www.microsoft.com' -UseBasicParsing -TimeoutSec 20).StatusCode } catch { $false })
        audio = (Get-Service Audiosrv).Status -eq 'Running'; printing = (Get-Service Spooler).StartType -ne 'Disabled'; firewall = (Get-Service mpssvc).Status -eq 'Running'
        updates = (Get-Service wuauserv).StartType -ne 'Disabled'
    }
}
$was = Picture; $h0 = Health; $m0 = Get-WinshearMeasure
Say "before: $($was.Count) targets"
$r = @(Invoke-WinshearApply $picked)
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
$u = @(Invoke-WinshearUndo)
Say "undone: $(($u | Group-Object Status | ForEach-Object { "$($_.Count) $($_.Name)" }) -join ', ')"
$u | Where-Object { $_.Status -notin 'restored', 'already' } | ForEach-Object { "       $($_.Status) $($_.Entry) $(Get-ActionText $_.Action): $($_.Error)" }
$now = Picture; $diff = @($was.Keys + $now.Keys | Select-Object -Unique | Where-Object { [string]$was[$_] -cne [string]$now[$_] })
if ($diff) { $fail++; Say "FAIL: $($diff.Count) targets differ after undo"; $diff | Select-Object -First 25 | ForEach-Object { "       $_`: [$($was[$_] -replace '\s+', ' ')] -> [$($now[$_] -replace '\s+', ' ')]" } } else { Say "identical after undo: all $($was.Count) targets" }
$h2 = Health; $lost = @($h0.Keys | Where-Object { $h0[$_] -and -not $h2[$_] }); if ($lost) { $fail++; Say "FAIL: after undo still lost $($lost -join ', ')" }
[ordered]@{ set = $Set; build = "$($ctx.Build).$($ctx.Revision)"; edition = $ctx.Edition; skipped = $Skip; targets = $was.Count; differences = $diff; before = $m0; after = $m1; health = $h1
    entries = @($r | ForEach-Object { $id = $_.Id; [ordered]@{ id = $id; apply = $_.Status; errors = @($_.Errors); undo = @($u | Where-Object Entry -eq $id | ForEach-Object { $_.Status } | Select-Object -Unique) } }) } |
    ConvertTo-Json -Depth 8 | Set-Content "C:\out\$Set.json" -Encoding utf8
Say "$fail failures"; exit $fail
