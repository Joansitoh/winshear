# The scanner from the file table, leftovers, duplicates, compression and the recycle bin. Sandbox or test machine only.
. "$PSScriptRoot\..\guard.ps1"
Import-Module C:\repo\engine\winshear.psm1
$fail = 0; function Check($name, $ok, $more) { if ($ok) { "ok    $name  $more" } else { "FAIL  $name  $more"; $script:fail++ } }
function Wait-Done($x, [int]$seconds = 120) { $w = [Diagnostics.Stopwatch]::StartNew(); while (-not $x.Done -and $w.Elapsed.TotalSeconds -lt $seconds) { Start-Sleep -Milliseconds 50 }; $w.Elapsed.TotalSeconds }
function Find-Folder($root, [string]$path) { $f = $root; foreach ($n in $path.Split('\') | Select-Object -Skip 1) { $f = $f.Folders | Where-Object Name -eq $n; if (-not $f) { return } }; $f }
$me = 'C:\Users\tester'; if (-not (Test-Path $me)) { New-Item -ItemType Directory $me | Out-Null }
$rnd = New-Object Random 7; function New-Noise([int]$n) { $b = New-Object byte[] $n; $rnd.NextBytes($b); , $b }

# things to find: a project, a cache, folders that only look like leftovers
$r = "$me\work"; if (Test-Path $r) { Remove-Item -LiteralPath $r -Recurse -Force }; New-Item -ItemType Directory -Force "$r\web\node_modules\x", "$r\rust\target\debug", "$r\plain\target", "$r\plain\node_modules", "$me\AppData\Local\npm-cache\_cacache", "$r\photos\copy", "$r\text", "$r\it's [odd]\node_modules" | Out-Null
Set-Content "$r\web\package.json", "$r\rust\Cargo.toml", "$r\it's [odd]\package.json" '{}' -ErrorAction SilentlyContinue; [IO.File]::WriteAllText("$r\it's [odd]\package.json", '{}')
foreach ($f in "$r\web\node_modules\x\a.js", "$r\rust\target\debug\a.exe", "$r\plain\target\mine.bin", "$r\plain\node_modules\mine.bin", "$me\AppData\Local\npm-cache\_cacache\a", "$r\it's [odd]\node_modules\b.js") { [IO.File]::WriteAllBytes($f, (New-Noise 22MB)) }
# a portable program with its data twice, and a project that keeps a copy in its build output
New-Item -ItemType Directory -Force "$r\tool\data\old", "$r\rust\assets" | Out-Null; Set-Content "$r\tool\tool.exe" 'x'; $p = New-Noise 2MB; foreach ($f in "$r\tool\data\a.pak", "$r\tool\data\old\a.pak", "$r\rust\assets\big.dat", "$r\rust\target\big.dat") { [IO.File]::WriteAllBytes($f, $p) }
# an extension of an editor looks just like a project
New-Item -ItemType Directory -Force "$me\.vscode\extensions\one\node_modules" | Out-Null; Set-Content "$me\.vscode\extensions\one\package.json" '{}'; [IO.File]::WriteAllBytes("$me\.vscode\extensions\one\node_modules\c.js", (New-Noise 12MB))
# the same twice, another name of one file, one that differs only in the middle
$b = New-Noise 3MB; [IO.File]::WriteAllBytes("$r\photos\one.jpg", $b); [IO.File]::WriteAllBytes("$r\photos\copy\one.jpg", $b); cmd /c mklink /H "$r\photos\same-file.jpg" "$r\photos\one.jpg" | Out-Null
$b[1500000] = $b[1500000] -bxor 1; [IO.File]::WriteAllBytes("$r\photos\nearly.jpg", $b)
# compressible, not compressible, tiny, one that hates it
$line = [Text.Encoding]::ASCII.GetBytes(((1..4000 | ForEach-Object { "entry $_ = $($rnd.Next(100000)); " }) -join "`r`n")); $t = New-Object IO.MemoryStream; while ($t.Length -lt 24MB) { $t.Write($line, 0, $line.Length) }
[IO.File]::WriteAllBytes("$r\text\big.txt", $t.ToArray()); [IO.File]::WriteAllBytes("$r\text\noise.bin", (New-Noise 8MB)); Set-Content "$r\text\tiny.txt" 'x'; [IO.File]::WriteAllBytes("$r\text\disk.vhdx", $t.ToArray())
# with holes: 500 MB long, nearly nothing on the disk
$h = "$r\holes.bin"; [IO.File]::WriteAllBytes($h, (New-Object byte[] 10)); fsutil sparse setflag $h | Out-Null; fsutil file seteof $h 524288000 | Out-Null
(Get-Item "$r\text\big.txt").LastWriteTime = [DateTime]'2020-01-02'
fsutil volume flush C: 2>$null | Out-Null; [void](Write-VolumeCache C -ErrorAction SilentlyContinue)

# --- both ways of scanning
$s = Start-WinshearScan C:\; $a = Wait-Done $s; $v = Get-Volume C; $used = $v.Size - $v.SizeRemaining - $s.Reserved
$o = Start-WinshearScan C:\ -NoTable; $c = Wait-Done $o 60; $whole = $o.Done; $o.Stop(); [void](Wait-Done $o 20)   # a million files takes minutes this way: then only the first level is compared
"note  table: $($s.FromTable), $([math]::Round($a, 1)) s, $($s.Files) files, $([math]::Round($s.Bytes / 1GB, 2)) GB; folder by folder$(if (-not $whole) { ' (stopped)' }): $([math]::Round($c, 1)) s, $($o.Files) files, $([math]::Round($o.Bytes / 1GB, 2)) GB, $($o.Denied) closed; Windows says $([math]::Round($used / 1GB, 2)) GB in use, and $([math]::Round($s.Reserved / 1GB, 2)) GB reserved"
Check 'read from the file table' ($s.FromTable -and -not $s.Error) $s.Error
Check 'its total is what Windows says is in use' ([math]::Abs($s.Root.Size - $used) -lt $used * 0.005 -and -not @($s.Root.Folders | Where-Object Name -eq '?')) "$($s.Root.Size) $used"
Check 'the bytes shown while scanning end in the total' ([math]::Abs($s.Bytes - $s.Root.Size) -lt 4MB) "$($s.Bytes) $($s.Root.Size)"
Check 'both ways find the same names' (@(Compare-Object @($s.Root.Folders | ForEach-Object Name) @($o.Root.Folders | ForEach-Object Name) | Where-Object SideIndicator -eq '=>').Count -eq 0) (($s.Root.Folders | Select-Object -First 5 | ForEach-Object { "$($_.Name)=$([int]($_.Size / 1MB))" }) -join ' ')
$x = Find-Folder $s.Root $r; $t = Start-WinshearScan $r -NoTable; [void](Wait-Done $t); $y = $t.Root
Check 'a known tree measures the same' ($x -and $y -and $x.Files -eq $y.Files - 1 -and [math]::Abs($x.Size - $y.Size) -lt 4MB) "$($x.Files) $($x.Size) / $($y.Files) $($y.Size)"   # the file with two names counts once
Check 'a file with holes counts what it takes' (-not ($s.Large | Where-Object Path -eq $h)) ''
$g = $s.Large | Where-Object Path -eq "$r\text\big.txt"; Check 'large files carry length and date' ($g.Length -ge 24MB -and $g.Changed.Year -eq 2020) "$($g.Length) $($g.Changed)"
$x = Start-WinshearScan C:\; $x.Stop(); [void](Wait-Done $x 20); Check 'can be stopped' ($x.Done -and -not $x.Error) $x.Error

# --- leftovers: with proof only
$l = @(Get-WinshearLeftover $s 10MB); $p = @($l | ForEach-Object { $_.Folder.Path })
Check 'finds what comes back by itself' ("$r\web\node_modules" -in $p -and "$r\rust\target" -in $p -and "$me\AppData\Local\npm-cache" -in $p -and "$r\it's [odd]\node_modules" -in $p) ($l | ForEach-Object { "$($_.Rule)" })
Check 'and nothing that only looks like it' (-not ($p -like "$r\plain\*") -and -not ($p -like '*.vscode*')) ''

# --- the same twice
$t = Start-WinshearTwins $s; [void](Wait-Done $t); $q = @($t.Groups | Where-Object { @($_.Files.Path -like "$r\photos\*").Count })
Check 'copies inside a program or a leftover are not offered' (-not @($t.Groups | Where-Object { @($_.Files.Path -match '\\(tool|target)\\').Count })) ''
Check 'finds the pair, not the near one nor the second name' ($q.Count -eq 1 -and $q[0].Files.Count -eq 2 -and $q[0].Spare -eq 3MB) (($q | ForEach-Object { $_.Files.Path }) -join ' | ')

# --- compression
$sum = { (Get-ChildItem "$r\text" -File | Get-FileHash).Hash -join '' }; $before = & $sum; $date = (Get-Item "$r\text\big.txt").LastWriteTime
$k = Start-WinshearPress "$r\text"; [void](Wait-Done $k); "note  $($k.Files) files, $($k.Worth) worth it, from $([math]::Round($k.Now / 1MB, 1)) to about $([math]::Round($k.After / 1MB, 1)) MB"
Check 'only what is worth it' ($k.Worth -eq 1 -and -not $k.Already) $k.Error
$guess = $k.Now - $k.After; Start-WinshearPressing $k; $w = Wait-Done $k; $n = Start-WinshearPress "$r\text"; [void](Wait-Done $n); $won = $k.Now - $n.Now
Check 'compressed' ($n.Already -eq 1 -and -not $k.Failed -and $won -gt 5MB) "$([math]::Round($won / 1MB, 1)) MB in $([math]::Round($w, 1)) s $($k.Error)"
Check 'the estimate was right' ([math]::Abs($won - $guess) -lt $won * 0.1) "$guess $won"
Check 'same content and date' ((& $sum) -eq $before -and (Get-Item "$r\text\big.txt").LastWriteTime -eq $date) ''
$z = Start-WinshearScan C:\; [void](Wait-Done $z); $m = $z.Large | Where-Object Path -eq "$r\text\big.txt"; Check 'the scan sees the smaller size' ($m -and $m.Size -lt $m.Length * 0.8) "$($m.Size) of $($m.Length)"
Start-WinshearPressing $n -Undo; [void](Wait-Done $n); $e = Start-WinshearPress "$r\text"; [void](Wait-Done $e)
Check 'and back as it was' (-not $e.Already -and $e.Now -eq $k.Now -and (& $sum) -eq $before) "$($n.Error) $($e.Now) $($k.Now)"
New-Item "$r\text\dstorage.dll" -ItemType File | Out-Null; $e = Start-WinshearPress "$r\text"; [void](Wait-Done $e); try { Start-WinshearPressing $e; $no = '' } catch { $no = "$_" }; Check 'DirectStorage is left alone' ($no -like '*DirectStorage*') $no
foreach ($q in 'C:\', $env:SystemRoot, "$env:SystemRoot\System32") { try { [void](Start-WinshearPress $q); $no = '' } catch { $no = "$_" }; Check "not $q" ([bool]$no) '' }

# --- the recycle bin, in the folder of the signed-in person
$m = "$env:USERPROFILE\it's mine"; Clear-RecycleBin -Force -ErrorAction SilentlyContinue; New-Item -ItemType Directory -Force "$m\node_modules\a" | Out-Null; [IO.File]::WriteAllBytes("$m\node_modules\a\f.bin", (New-Noise 100000)); Set-Content "$m\keep.txt" 'x'
$left = @(Send-WinshearToBin "$m\node_modules"); $bin = @((New-Object -ComObject Shell.Application).Namespace(10).Items() | Where-Object { $_.ExtendedProperty('System.Recycle.DeletedFrom') -like "*it's mine*" })
Check 'goes to the bin and nothing else does' (-not $left -and -not (Test-Path "$m\node_modules") -and (Test-Path "$m\keep.txt") -and $bin.Count -eq 1) "$left in bin: $($bin.Count)"
# names that are code or quotes for PowerShell, and files that look like another
$odd = "$m\x$([char]0x2019)+(Set-Content C:\pwned x)+$([char]0x2019)y.bin".Replace('C:\pwned', 'pwned'), "$m\Don$([char]0x2019)t `$(1) ``n.bin"; foreach ($f in $odd) { [IO.File]::WriteAllText($f, 'x') }
$left = @(Send-WinshearToBin $odd); Check 'odd names are names, not code' (-not $left -and -not (Test-Path "$env:USERPROFILE\pwned") -and -not (Test-Path "$env:SystemRoot\System32\pwned")) "$left"
foreach ($f in 'a', 'b', 'c') { [IO.File]::WriteAllText("$m\$f.bin", 'same') }; [IO.File]::WriteAllText("$m\c.bin", 'edit')
$left = @(Send-WinshearToBin "$m\a.bin", "$m\c.bin" -Twin "$m\b.bin", "$m\b.bin"); Check 'a copy goes only while the other is there and equal' ($left.Count -eq 1 -and $left[0] -eq "$m\c.bin" -and -not (Test-Path "$m\a.bin")) "$left"
$left = @(Send-WinshearToBin "$m\b.bin" -Twin "$m\a.bin"); Check 'and the last one never does' ($left.Count -eq 1 -and (Test-Path "$m\b.bin")) ''
# without administrator rights: the person's own things, as the person
$full = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value -match $(if ((Get-ItemProperty HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System).FilterAdministratorToken -eq 1) { '-504$' } else { '-50[04]$' })   # Windows' own Administrator and the sandbox's account have no lesser rights to give
if ($full) { 'note  every program of this account has full rights: the next one only says that it works in another process' }
$sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value; Set-Content "$m\mine.txt" 'x'
& (Get-Module winshear) { param($c, $s) Invoke-AsUser $c $s 60 } "Set-ExecutionPolicy Bypass Process; Import-Module C:\repo\engine\winshear.psm1; if ((Get-WinshearContext).Elevated -and -not `$$full) { exit 3 }; if (Send-WinshearToBin (Join-Path `$env:USERPROFILE ('it' + [char]39 + 's mine\mine.txt'))) { exit 4 }" $sid
Check 'also without administrator' (-not (Test-Path "$m\mine.txt")) ''
# a bin that keeps nothing: the older way of Windows deletes for good here without a word (seen 2026-12-25), so nothing may be touched
$k = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\BitBucket\Volume\' + ((Get-Volume C).UniqueId -replace '.*(\{.+\}).*', '$1'); New-Item $k -Force | Out-Null
Set-ItemProperty $k MaxCapacity 1000 -Type DWord; Set-ItemProperty $k NukeOnDelete 1 -Type DWord; New-Item -ItemType Directory "$m\full" | Out-Null; Set-Content "$m\full\in.txt" 'x'; Set-Content "$m\gone.txt" 'x'
$left = @(Send-WinshearToBin "$m\gone.txt", "$m\full"); Check 'with the bin turned off nothing is lost' ((Test-Path "$m\gone.txt") -and (Test-Path "$m\full\in.txt") -and $left.Count -eq 2) "$left"
Set-ItemProperty $k NukeOnDelete 0 -Type DWord; $left = @(Send-WinshearToBin "$m\gone.txt", "$m\full"); Check 'and with it on again they go' (-not $left -and -not (Test-Path "$m\full")) "$left"
# a link to Windows is still Windows
cmd /c mklink /J "$r\link" $env:SystemRoot | Out-Null; $e = Start-WinshearPress "$r\link"; [void](Wait-Done $e); Check 'a link into Windows is not compressed' ($e.Error -like '*cannot be compressed*') $e.Error; cmd /c rmdir "$r\link"
foreach ($q in "$m\keep.txt.", "$m\keep.txt ", 'C:\', 'C:\Windows\Temp', 'C:\Program Files\x', "$m\..\..\..\Windows", "$m\*", 'C:\ProgramData', '\\server\x') { try { [void](Send-WinshearToBin $q); $no = '' } catch { $no = "$_" }; Check "never $q" ([bool]$no) '' }
"$fail failures"; exit $fail
