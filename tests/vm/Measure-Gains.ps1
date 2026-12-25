<#
.SYNOPSIS
What a level gains on a full Windows: numbers and pictures before, and after applying it and restarting. Results in out\gains\<level>.
.EXAMPLE
pwsh tests/vm/Measure-Gains.ps1 -Set balanced,strong,extreme
#>
#Requires -Version 7
param([string[]]$Set = @('balanced', 'strong', 'extreme'), [string]$Name = 'winshear-test', [int]$IdleSec = 300, [switch]$NoPictures)   # five minutes: right after a start Windows is still busy and memory says nothing
$ErrorActionPreference = 'Stop'; $repo = (Resolve-Path "$PSScriptRoot\..\..").Path; Import-Module "$PSScriptRoot\Vm.psm1"; $clock = [Diagnostics.Stopwatch]::StartNew()
function Say($t) { '{0,5:n0}s  {1}' -f $clock.Elapsed.TotalSeconds, $t }
function Save-Pictures($dir, $when) {
    Send-VmKey 0x1B -Name $Name; Start-Sleep 1; Save-VmScreen "$dir\$when-desktop.png" -Name $Name
    Send-VmKey 0x5B -Name $Name; Start-Sleep 6; Save-VmScreen "$dir\$when-start.png" -Name $Name   # Windows key
    foreach ($k in [byte[]][char[]]'EDGE') { Send-VmKey $k -Name $Name; Start-Sleep -Milliseconds 300 }; Start-Sleep 8; Save-VmScreen "$dir\$when-search.png" -Name $Name
    Send-VmKey 0x1B -Name $Name; Start-Sleep 1; Send-VmKey 0x1B -Name $Name
}
foreach ($s in $Set -split ',') {
    $dir = (New-Item -ItemType Directory -Force "$repo\out\gains\$s").FullName; Say "== $s"
    Reset-TestVm -Name $Name; Restart-TestVm -Name $Name   # the first start of a copy still sets hardware up
    $r = Invoke-TestVm -Name $Name -Script "$repo\tests\presets\restart-step.ps1" -Arguments '-Step', 'before', '-Set', $s, '-IdleSec', $IdleSec -OutDir $dir -Minutes 40; Copy-Item $r.Log "$dir\before.log"; Say "before and apply: $($r.ExitCode)"; Get-Content $r.Log | Select-Object -Last 1
    Restart-TestVm -Name $Name
    $r = Invoke-TestVm -Name $Name -Script "$repo\tests\presets\restart-step.ps1" -Arguments '-Step', 'after', '-Set', $s, '-NoUndo', '-IdleSec', $IdleSec -OutDir $dir -Minutes 15 -Keep; Copy-Item $r.Log "$dir\after.log"; Say "after: $($r.ExitCode)"; Get-Content $r.Log
    if (-not $NoPictures) { Save-Pictures $dir 'after' }
}
if (-not $NoPictures) { Reset-TestVm -Name $Name; Start-Sleep 60; Save-Pictures (Join-Path $repo 'out\gains') 'before' }; Say 'done'
