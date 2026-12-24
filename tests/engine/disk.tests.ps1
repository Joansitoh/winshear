# Disk health, scanner, and the clean-ups that can run in the sandbox. Sandbox only, -As User.
$ErrorActionPreference = 'Stop'
if (-not (Test-Path 'C:\repo') -or $env:WINSHEAR_NO_APPLY -or [Security.Principal.WindowsIdentity]::GetCurrent().User.Value -notmatch '-504$') { 'Refusing: this only runs inside the sandbox.'; exit 99 }
Import-Module C:\repo\engine\winshear.psm1
$fail = 0; function Check($name, $ok, $more) { if ($ok) { "ok    $name  $more" } else { "FAIL  $name  $more"; $script:fail++ } }
$cat = @(Get-WinshearCatalog); function Run($id) { Invoke-WinshearApply ($cat | Where-Object id -eq $id) }
# scanner: known tree, a junction, a long path, an empty folder
$r = 'C:\scan'; $b = New-Object byte[] (3MB); New-Item -ItemType Directory -Force "$r\a\deep", "$r\b", "$r\empty" | Out-Null
[IO.File]::WriteAllBytes("$r\a\one.bin", $b); [IO.File]::WriteAllBytes("$r\a\deep\two.bin", $b); [IO.File]::WriteAllBytes("$r\b\small.bin", (New-Object byte[] 1000)); [IO.File]::WriteAllBytes("$r\root.bin", $b)
cmd /c mklink /J "$r\b\loop" $r | Out-Null
$long = "\\?\$r\b"; 1..6 | ForEach-Object { $long += '\' + ('x' * 60) }; cmd /c "mkdir ""$long"" & copy ""$r\root.bin"" ""$long\far.bin"" >nul" 
$s = Start-WinshearScan $r 3; $w = [Diagnostics.Stopwatch]::StartNew(); while (-not $s.Done -and $w.Elapsed.TotalSeconds -lt 20) { Start-Sleep -Milliseconds 50 }
Check 'scan finishes' ($s.Done -and -not $s.Error) $s.Error
Check 'sizes add up, link not followed' ($s.Root.Size -eq 12MB + 1000 - 0 -and $s.Root.Files -eq 5) "$($s.Root.Size) $($s.Root.Files)"
Check 'largest folder first' (($s.Root.Folders | ForEach-Object Name) -join ',' -eq 'a,b,empty') (($s.Root.Folders | ForEach-Object { "$($_.Name)=$($_.Size)" }) -join ' ')
Check 'biggest files' ($s.Biggest.Count -eq 3 -and $s.Biggest[0].Size -eq 3MB)
$x = Start-WinshearScan C:\; Start-Sleep -Milliseconds 300; $x.Stop(); $w.Restart(); while (-not $x.Done -and $w.Elapsed.TotalSeconds -lt 10) { Start-Sleep -Milliseconds 50 }; Check 'can be stopped' $x.Done
$d = @(Get-WinshearDisk); Check 'health answers' ($null -ne $d) "$($d | ForEach-Object { "$($_.Name) $($_.Verdict) wear=$($_.Wear) t=$($_.Temperature) h=$($_.Hours)" })"
try { "note  file system check: $(Test-WinshearVolume C)" } catch { "note  file system check: $($_.Exception.Message)" }
# recycle bin
Set-Content C:\bye.txt ('x' * 5000); $sh = New-Object -ComObject Shell.Application; $sh.Namespace(0).ParseName('C:\bye.txt').InvokeVerb('delete'); Start-Sleep 2
$n = $cat | Where-Object id -eq 'disk.recycle-bin' | Get-WinshearSpace
if ($n) { $q = Run 'disk.recycle-bin'; Check 'recycle bin emptied' ($q.Status -eq 'applied' -and -not ($cat | Where-Object id -eq 'disk.recycle-bin' | Get-WinshearSpace)) "$n bytes $($q.Errors)" } else { 'note  nothing could be put in the recycle bin here' }
# browsers: caches of every profile go, the rest stays; an open browser is said
$u = "$env:LOCALAPPDATA\Google\Chrome\User Data"; foreach ($p in 'Default\Cache\Cache_Data', 'Profile 1\Code Cache\js', 'Default\Network') { New-Item -ItemType Directory -Force "$u\$p" | Out-Null; [IO.File]::WriteAllBytes("$u\$p\f.bin", (New-Object byte[] (15MB))) }
Get-Process msedge -ErrorAction SilentlyContinue | Stop-Process -Force
$q = Run 'disk.browser-cache'; Check 'browser caches' ($q.Status -eq 'applied' -and -not (Test-Path "$u\Default\Cache\Cache_Data\f.bin") -and -not (Test-Path "$u\Profile 1\Code Cache\js\f.bin") -and (Test-Path "$u\Default\Network\f.bin")) "$($q.Errors)"
foreach ($i in 'disk.delivery-cache', 'disk.optimize') { $q = Run $i; "note  $i $($q.Status) $($q.Errors)" }
"$fail failures"; exit $fail
