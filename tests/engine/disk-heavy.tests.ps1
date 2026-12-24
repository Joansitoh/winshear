# The clean-ups the sandbox cannot do: Windows' own cleaner, old drivers, Windows files compressed, old update files. Test machine only.
param([string[]]$Only = @('disk-cleanup', 'old-drivers', 'compact-os', 'component-cleanup', 'component-cleanup-deep'))
. "$PSScriptRoot\..\guard.ps1"
Import-Module C:\repo\engine\winshear.psm1
$fail = 0; $clock = [Diagnostics.Stopwatch]::StartNew(); $cat = @(Get-WinshearCatalog)
function Check($name, $ok, $more) { '{0,5:n0}s  {1}  {2}  {3}' -f $clock.Elapsed.TotalSeconds, $(if ($ok) { 'ok   ' } else { $script:fail++; 'FAIL ' }), $name, $more }
function Health { $t = dism.exe /Online /English /Cleanup-Image /CheckHealth | Out-String; if ($t -match 'No component store corruption') { 'healthy' } elseif ($t -match 'repairable') { 'repairable' } else { $t.Trim() } }
function Free { (New-Object IO.DriveInfo C).AvailableFreeSpace }
$h0 = Health; Check 'Windows files at the start' $true $h0
foreach ($n in $Only -split ',') {
    $e = $cat | Where-Object id -eq "disk.$n"; if (-not $e) { Check "$n exists" $false; continue }
    if ($n -eq 'compact-os' -and (Get-WinshearStatus $e).Status -eq 'applied') { 'note  Windows came compressed: expanded first'; compact.exe /CompactOS:never | Out-Null }   # setup does it on small disks
    $before = Free; $r = Invoke-WinshearApply $e; $freed = (Free) - $before
    Check "$n runs" ($r.Status -in 'applied', 'already') ('{0} {1:n0} MB freed {2}' -f $r.Status, ($freed / 1MB), ($r.Errors -join ' | '))
    Check "$n is detected afterwards" ((Get-WinshearStatus $e).Status -eq 'applied') (Get-WinshearStatus $e).Status
    if ($n -eq 'disk-cleanup') {
        $left = @(Get-ChildItem 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\VolumeCaches' | Where-Object { $_.GetValue('StateFlags0777') }); Check 'its marks are gone' (-not $left)
        Check 'cleaner closed' (-not (Get-Process cleanmgr -ErrorAction SilentlyContinue))
    }
    if ($n -eq 'compact-os') {
        $u = Invoke-WinshearUndo; Check 'compact-os undone' ($u.Status -eq 'restored' -and (Get-WinshearStatus $e).Status -eq 'available') "$($u.Status) $($u.Error)"
    }
    $h = Health; Check "Windows files no worse after $n" ($h -eq $h0 -or $h -eq 'healthy') $h
}
"$fail failures"; exit $fail
