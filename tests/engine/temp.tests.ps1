# The temporary files cleaner: what must go, what must stay, and links it must not follow. Sandbox only, -As User.
. "$PSScriptRoot\..\guard.ps1"
Import-Module C:\repo\engine\winshear.psm1
$fail = 0; function Check($name, $ok, $more) { if ($ok) { "ok    $name  $more" } else { "FAIL  $name  $more"; $script:fail++ } }
$old = (Get-Date).AddDays(-30); $data = New-Object byte[] (6MB)
function Put($path, [bool]$aged) { [void](New-Item -ItemType Directory -Force (Split-Path $path)); [IO.File]::WriteAllBytes($path, $data); if ($aged) { $f = Get-Item $path; $f.CreationTime = $old; $f.LastWriteTime = $old } }
$t = "$env:LOCALAPPDATA\Temp"; $w = "$env:SystemRoot\Temp"
$e = Get-WinshearCatalog | Where-Object id -eq 'disk.temp-files'; $had = [long]($e | Get-WinshearSpace)   # what this Windows already had
Put "$t\old1.bin" $true; Put "$t\olddir\sub\old2.bin" $true; Put "$t\new.bin" $false; Put "$t\mixed\old3.bin" $true; Put "$t\mixed\new3.bin" $false; Put "$t\locked.bin" $true; Put "$t\readonly.bin" $true; (Get-Item "$t\readonly.bin").IsReadOnly = $true
Put "$t\copied.bin" $false; (Get-Item "$t\copied.bin").LastWriteTime = $old          # unpacked today, dated long ago
Put 'C:\precious\keep.bin' $true; cmd /c mklink /J "$t\link" C:\precious | Out-Null; cmd /c mklink /J "$w\link" C:\precious | Out-Null
Put "$w\oldwin.bin" $true; Put "$w\foreign\old.bin" $true; icacls "$w\foreign" /setowner '*S-1-5-32-545' | Out-Null
(Get-Item "$t\olddir\sub").CreationTime = $old; (Get-Item "$t\olddir").CreationTime = $old
$lock = [IO.File]::Open("$t\locked.bin", 'Open', 'Read', 'None')
# measured anew, and then the engine is left with what it saw before the files came, as a window that has been open for hours
$b = (& (Get-Module winshear) { param($e) $was = $script:Cache.Sizes; $script:Cache.Remove('Sizes'); $e | Get-WinshearSpace; $script:Cache.Sizes = $was } $e) - $had; Check 'says how much' ($b -ge 34MB -and $b -lt 40MB) "$([int]($b / 1MB)) MB more than the $([int]($had / 1MB)) there were"
$r = Invoke-WinshearApply $e; $lock.Close(); Check 'applied' ($r.Status -eq 'applied') "$($r.Errors)"
foreach ($p in "$t\old1.bin", "$t\olddir", "$t\mixed\old3.bin", "$t\readonly.bin", "$w\oldwin.bin") { Check "gone: $(Split-Path $p -Leaf)" (-not (Test-Path $p)) }
foreach ($p in "$t\new.bin", "$t\mixed\new3.bin", "$t\copied.bin", "$t\locked.bin", 'C:\precious\keep.bin', "$t\link", "$w\foreign\old.bin") { Check "stays: $p" (Test-Path $p) }
Check 'nothing left in the undo history' (-not @(Get-WinshearHistory).Count); Check 'no helper task left' (-not @(Get-ScheduledTask | Where-Object TaskName -like 'winshear-*').Count)
"$fail failures"; exit $fail
