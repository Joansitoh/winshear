<#
.SYNOPSIS
Measures the frames of a game that a person is playing, and says whether a change made a difference. It changes nothing in Windows.
.DESCRIPTION
It listens to what Windows itself reports of each frame, through PresentMon (https://github.com/GameTechDev/PresentMon, console version, MIT licence), which it does not download.
It never touches the game: nothing is drawn over it, no key is pressed. In online games a person plays, always.

A figure alone says nothing: two runs of the same thing already differ. So:
  1. Same scene, same settings, nothing else running. Throw away the first run.
  2. Runs in the order A B B A A B B A..., 60 to 120 seconds each, six pairs or more. A is Windows as it was, B the change.
  3. -Compare pairs them and gives the 95 % interval of the difference. If it includes zero, there is no proof of anything.
  4. Before that, compare A with A: that is the noise of your PC.
.EXAMPLE
pwsh tools/Measure-Game.ps1 -PresentMon C:\tools\PresentMon.exe -Process cs2.exe -Label A -Dir out\cs2
pwsh tools/Measure-Game.ps1 -Compare -Dir out\cs2
pwsh tools/Measure-Game.ps1 -SelfTest
#>
#Requires -Version 7
param([string]$PresentMon, [string]$Process, [ValidateSet('A', 'B')][string]$Label, [int]$Seconds = 90, [int]$Delay = 5, [string]$Dir = '.', [switch]$Compare, [switch]$SelfTest)
$ErrorActionPreference = 'Stop'; $inv = [cultureinfo]::InvariantCulture

# -Filter does not understand [AB]: it finds nothing, and every run would write over the first
function Get-Runs([string]$dir) { Get-ChildItem $dir -Filter '*.csv' | Where-Object Name -match '^\d+-[AB]\.csv$' | Sort-Object { [int]($_.Name -split '-')[0] } }

function Get-RunFigures([string]$csv) {
    $rows = @(Import-Csv $csv)
    $num = { param($name) , [double[]]@(foreach ($r in $rows) { $v = 0.0; if ([double]::TryParse([string]$r.$name, 'Float', $inv, [ref]$v)) { $v } }) }
    $ms = & $num 'FrameTime'; if ($ms.Count -lt 100) { throw "$csv has only $($ms.Count) frames: was the game running and in front?" }
    [array]::Sort($ms); $slow = [Math]::Max(1, [int][Math]::Floor($ms.Count / 100)); $mean = { param($l) if ($l.Count) { ($l | Measure-Object -Average).Average } else { [double]::NaN } }
    [pscustomobject]@{
        Fps = 1000 / (& $mean $ms); Low1 = 1000 / (& $mean $ms[-$slow..-1])   # the slowest 1 % of the frames, averaged by time
        GpuBusy = & $mean (& $num 'GPUBusy'); Display = & $mean (& $num 'DisplayLatency'); Click = & $mean (& $num 'ClickToPhotonLatency')
        Mode = [string]($rows | Group-Object PresentMode | Sort-Object Count -Descending | Select-Object -First 1).Name   # how frames reach the screen: a copy, or straight (flip)
    }
}

function Compare-Pairs([double[]]$a, [double[]]$b) {
    # Student's t of the differences, in % of A. The table is t(0.975) for 2 to 30 degrees of freedom; past it, 2.04 is on the safe side
    $t = 4.303, 3.182, 2.776, 2.571, 2.447, 2.365, 2.306, 2.262, 2.228, 2.201, 2.179, 2.160, 2.145, 2.131, 2.120, 2.110, 2.101, 2.093, 2.086, 2.080, 2.074, 2.069, 2.064, 2.060, 2.056, 2.052, 2.048, 2.045, 2.042
    $n = [Math]::Min($a.Count, $b.Count); if ($n -lt 3) { throw "At least 3 pairs are needed, and 6 to believe it. There are $n." }
    $d = for ($i = 0; $i -lt $n; $i++) { ($b[$i] - $a[$i]) / $a[$i] * 100 }
    $m = $d | Measure-Object -Average -StandardDeviation; $half = $t[[Math]::Min($n - 3, $t.Count - 1)] * $m.StandardDeviation / [Math]::Sqrt($n)
    [pscustomobject]@{ Pairs = $n; Change = $m.Average; From = $m.Average - $half; To = $m.Average + $half; Proof = $m.Average - $half -gt 0 -or $m.Average + $half -lt 0 }
}

if ($SelfTest) {
    $f = New-TemporaryFile; $ok = { param($name, $yes) if (-not $yes) { throw "FAIL $name" }; "ok    $name" }
    try {
        'FrameTime,GPUBusy,DisplayLatency,ClickToPhotonLatency' | Set-Content $f; 1..990 | ForEach-Object { '10.0,5.0,20.0,NA' } | Add-Content $f; 1..10 | ForEach-Object { '50.0,5.0,20.0,30.0' } | Add-Content $f
        $r = Get-RunFigures $f
        & $ok 'average and slowest 1 %' ([Math]::Abs($r.Fps - 1000 / 10.4) -lt .001 -and [Math]::Abs($r.Low1 - 20) -lt .001)
        & $ok 'what is NA does not count' ($r.Click -eq 30 -and $r.Display -eq 20)
    } finally { Remove-Item $f }
    $d = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid()); try { [void](New-Item -ItemType Directory $d); '01-A', '02-B', '100-A', 'other' | ForEach-Object { [void](New-Item (Join-Path $d "$_.csv")) }; & $ok 'the runs of a folder are found, in order' ((@(Get-Runs $d).BaseName -join ' ') -eq '01-A 02-B 100-A') } finally { Remove-Item $d -Recurse }
    & $ok 'a change of 5 % is seen' ((Compare-Pairs @(100, 101, 99, 100, 102, 98) @(105, 106.1, 104, 105, 107, 103)).Proof)
    & $ok 'noise is not' (-not (Compare-Pairs @(100, 104, 97, 101, 103, 98) @(103, 99, 100, 98, 105, 99)).Proof)
    $c = Compare-Pairs @(100, 100, 100) @(101, 102, 103); & $ok 'the interval is the one of the table' ([Math]::Abs($c.To - 4.484) -lt .01)
    exit 0
}

if ($Compare) {
    # Runs are named 01-A.csv, 02-B.csv...: the first A goes with the first B, and so on
    $runs = foreach ($f in Get-Runs $Dir) { Get-RunFigures $f.FullName | Select-Object @{ n = 'Run'; e = { $f.BaseName } }, * }
    $runs | Format-Table Run, @{ n = 'FPS'; e = { '{0:n1}' -f $_.Fps } }, @{ n = 'Slowest 1 %'; e = { '{0:n1}' -f $_.Low1 } }, @{ n = 'GPU busy ms'; e = { '{0:n2}' -f $_.GpuBusy } }, @{ n = 'To screen ms'; e = { '{0:n2}' -f $_.Display } }, @{ n = 'Click to screen ms'; e = { '{0:n1}' -f $_.Click } }, Mode -AutoSize
    foreach ($what in 'Fps', 'Low1', 'Display', 'Click') {
        $a = @($runs | Where-Object Run -like '*-A').$what; $b = @($runs | Where-Object Run -like '*-B').$what; if (@($a + $b) -contains [double]::NaN) { continue }
        $c = Compare-Pairs $a $b; '{0,-8} {1,6:n2} %   95 % between {2:n2} and {3:n2}   {4}' -f $what, $c.Change, $c.From, $c.To, $(if ($c.Proof) { 'there is a difference' } else { 'no proof of a difference' })
    }
    exit 0
}

if (-not ($PresentMon -and $Process -and $Label)) { throw 'Give -PresentMon, -Process and -Label, or -Compare, or -SelfTest.' }
if ((Get-AuthenticodeSignature $PresentMon).Status -ne 'Valid') { throw "$PresentMon has no valid signature: download it again from its GitHub page." }
[void](New-Item -ItemType Directory -Force $Dir); $n = 1 + @(Get-Runs $Dir).Count; $out = Join-Path (Resolve-Path $Dir) ('{0:d2}-{1}.csv' -f $n, $Label)
"Run $n, $Label`: $Seconds seconds of $Process, starting in $Delay"
& $PresentMon --process_name $Process --output_file $out --delay $Delay --timed $Seconds --terminate_after_timed --stop_existing_session --no_console_stats --v2_metrics
if (-not (Test-Path $out)) { throw "Nothing was measured: is $Process running?" }
Get-RunFigures $out | Format-List
