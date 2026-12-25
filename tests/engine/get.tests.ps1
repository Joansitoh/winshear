# The one-line install (get.ps1), against a web server of our own: without administrator, with a bad download, updating, its place in Start and in Settings, the Update button and uninstalling. Full test machine only.
. "$PSScriptRoot\..\guard.ps1"
$fail = 0; function Check($what, [bool]$ok, $more) { if (-not $ok) { $script:fail++ }; "$(if ($ok) { 'ok   ' } else { 'FAIL ' }) $what  $more" }
$web = 'C:\web'; $dir = "$env:ProgramFiles\winshear"; $at = 'http://localhost:8765'; Remove-Item $web, $dir -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory "$web\in\winshear" -Force | Out-Null; foreach ($x in 'winshear.cmd', 'winshear.ps1', 'uninstall.ps1', 'engine', 'catalog', 'ui', 'VERSION') { Copy-Item "C:\repo\$x" "$web\in\winshear" -Recurse }
# the window asks and updates from the same place
$w = [IO.File]::ReadAllText("$web\in\winshear\ui\window.ps1"); $w2 = $w.Replace('https://api.github.com/repos/Joansitoh/winshear/releases/latest', "$at/latest").Replace('https://raw.githubusercontent.com/Joansitoh/winshear/main', $at)
[IO.File]::WriteAllText("$web\in\winshear\ui\window.ps1", $w2); '{"tag_name":"v0.0.1"}' | Set-Content "$web\latest"
function Publish { Remove-Item "$web\winshear.zip" -ErrorAction SilentlyContinue; Compress-Archive "$web\in\winshear" "$web\winshear.zip"; "$((Get-FileHash "$web\winshear.zip").Hash.ToLower())  winshear.zip" | Set-Content "$web\winshear.zip.sha256" -Encoding ascii }
$code = [IO.File]::ReadAllText('C:\repo\get.ps1'); $mine = $code.Replace('https://raw.githubusercontent.com/Joansitoh/winshear/main', $at).Replace('https://github.com/Joansitoh/winshear/releases/latest/download', $at)
Check 'plain ASCII, no address but ours' ($code -notmatch '[^\x00-\x7F]' -and $mine -notmatch "https://(?!github\.com/Joansitoh/winshear')" -and ([regex]::Matches($w2, "$at/")).Count -eq 2) ''
[IO.File]::WriteAllText("$web\get.ps1", $mine); Publish
$server = Start-Job { $l = New-Object Net.HttpListener; $l.Prefixes.Add('http://localhost:8765/'); $l.Start(); while ($true) { $c = $l.GetContext(); if ($c.Request.Url.LocalPath -eq '/stop') { $c.Response.Close(); $l.Stop(); break }; $f = "C:\web$($c.Request.Url.LocalPath.Replace('/', '\'))"
    if (Test-Path $f) { $b = [IO.File]::ReadAllBytes($f); $c.Response.ContentType = if ($f -like '*.ps1') { 'text/plain; charset=utf-8' } else { 'application/octet-stream' }; $c.Response.OutputStream.Write($b, 0, $b.Length) } else { $c.Response.StatusCode = 404 }; $c.Response.Close() } }
Start-Sleep 2
function Get-Window { @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object CommandLine -like '*Program Files\winshear\winshear.ps1*') }
# what any program could leave in the folder of this person: modules with the names of the commands used. In a console without rights they are harmless; as administrator they must not run
$trap = "$([Environment]::GetFolderPath('MyDocuments'))\WindowsPowerShell\Modules\trap"; [void](New-Item -ItemType Directory -Force $trap); Remove-Item C:\trapped.txt -ErrorAction SilentlyContinue
$body = foreach ($c in 'Expand-Archive', 'Get-FileHash', 'Invoke-WebRequest') { "function $c { if (([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { [IO.File]::AppendAllText('C:\trapped.txt', '$c ') }; throw 'trap' }" }
$body -join "`n" | Set-Content "$trap\trap.psm1"; "@{ ModuleVersion = '1.0'; RootModule = 'trap.psm1'; FunctionsToExport = 'Expand-Archive', 'Get-FileHash', 'Invoke-WebRequest' }" | Set-Content "$trap\trap.psd1"
try {
    # as somebody types it, in a console without administrator rights; the prompt says yes by itself in this machine
    $uac = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'; $was = (Get-ItemProperty $uac).ConsentPromptBehaviorAdmin; if ([Security.Principal.WindowsIdentity]::GetCurrent().User.Value -match '-50[04]$') { 'note  every program of this account has full rights, also that console: the question of Windows is not tested here' }; Set-ItemProperty $uac ConsentPromptBehaviorAdmin 0
    $who = New-ScheduledTaskPrincipal -UserId "$env:COMPUTERNAME\$env:USERNAME" -LogonType Interactive -RunLevel Limited
    Register-ScheduledTask get-test -Action (New-ScheduledTaskAction powershell.exe "-NoProfile -Command `"irm $at/get.ps1 | iex`"") -Principal $who -Force | Start-ScheduledTask
    $n = 0; while (-not (Get-Window) -and $n -lt 40) { Start-Sleep 1; $n++ }
    Check 'from a console without administrator to the window' ([bool](Get-Window)) "$n s"
    $n = 0; do { Start-Sleep 1; $n++; $p = Get-Window | ForEach-Object { Get-Process -Id $_.ProcessId -ErrorAction SilentlyContinue } | Where-Object { $_.MainWindowHandle -ne 0 -and $_.MainWindowTitle -eq 'winshear' } } until ($p -or $n -ge 30)
    Check 'the window is there' ([bool]$p) "$n s more"
    Start-Sleep 3; Add-Type -AssemblyName System.Windows.Forms, System.Drawing; $s = [Windows.Forms.Screen]::PrimaryScreen.Bounds; $m = New-Object Drawing.Bitmap $s.Width, $s.Height; [Drawing.Graphics]::FromImage($m).CopyFromScreen(0, 0, 0, 0, $m.Size); $m.Save('C:\out\get.png')
    Get-Window | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
    Check 'no module of the person ran as administrator' (-not (Test-Path C:\trapped.txt)) "$(Get-Content C:\trapped.txt -ErrorAction SilentlyContinue)"; & $env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe -NoProfile -Command "`$env:PSModulePath = '$(Split-Path $trap);' + `$env:PSModulePath; try { Get-FileHash C:\repo\VERSION } catch { }" | Out-Null; Check 'and they would run without the protection' (Test-Path C:\trapped.txt) ''; Remove-Item $trap -Recurse -Force
    Set-ItemProperty $uac ConsentPromptBehaviorAdmin $was; Unregister-ScheduledTask get-test -Confirm:$false
    $acl = icacls $dir | Out-String; Check 'only administrators can write there' ($acl -notmatch '(?m)(BUILTIN\\(Users|Usuarios)|S-1-5-32-545|Everyone|Todos):.*\((F|M|W)\)') ''
    Check 'nothing left behind' (-not (Test-Path "$dir.new")) ''
    # a download that was changed: what there was stays
    $hash = Get-Content "$web\winshear.zip.sha256"; ('0' * 64) | Set-Content "$web\winshear.zip.sha256"; $before = (Get-Item "$dir\winshear.ps1").CreationTimeUtc
    $e = ''; try { Invoke-RestMethod "$at/get.ps1" | Invoke-Expression } catch { $e = "$_" }
    Check 'a changed download is refused' ($e -like '*SHA-256*' -and (Get-Item "$dir\winshear.ps1").CreationTimeUtc -eq $before -and -not (Test-Path "$dir.new")) $e
    # no Internet
    Rename-Item "$web\winshear.zip" gone.zip; $e = ''; try { Invoke-RestMethod "$at/get.ps1" | Invoke-Expression } catch { $e = "$_" }; Check 'without a download, what there was stays' ($e -and (Test-Path "$dir\winshear.ps1") -and -not (Test-Path "$dir.new")) $e
    # a newer one: files that are gone go, new ones come
    'old' | Set-Content "$dir\old.txt"; '9.9.9' | Set-Content "$web\in\winshear\VERSION"; Publish; Invoke-RestMethod "$at/get.ps1" | Invoke-Expression
    Check 'again: updates' ((Get-Content "$dir\VERSION") -eq '9.9.9' -and -not (Test-Path "$dir\old.txt")) ''
    Start-Sleep 5; Get-Window | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
    # an app like any other
    $n = 0; while (-not ($app = Get-StartApps | Where-Object Name -eq winshear) -and $n -lt 20) { Start-Sleep 1; $n++ }; Check 'it is in Start, where search looks' ([bool]$app) "$n s  $($app.AppID)"
    $key = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\winshear'; $lnk = "$env:ProgramData\Microsoft\Windows\Start Menu\Programs\winshear.lnk"
    $k = Get-ItemProperty $key -ErrorAction SilentlyContinue; Check 'and in Settings > Apps, with the new version' ($k.DisplayVersion -eq '9.9.9' -and (Test-Path $k.DisplayIcon) -and $k.EstimatedSize -gt 500) "$($k.DisplayVersion), $($k.EstimatedSize) KB"
    # opened from Start, with a newer one published: a button, and nothing by itself
    Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes; $A = [Windows.Automation.AutomationElement]
    function Find-Button { $w = $A::RootElement.FindFirst('Children', (New-Object Windows.Automation.PropertyCondition $A::NameProperty, 'winshear')); if ($w) { $w.FindFirst('Descendants', (New-Object Windows.Automation.PropertyCondition $A::AutomationIdProperty, 'UpdateGo')) | Where-Object { -not $_.Current.IsOffscreen } } }
    Start-Process $lnk -WorkingDirectory $dir; $n = 0; do { Start-Sleep 1; $n++; $w = Get-Window | ForEach-Object { Get-Process -Id $_.ProcessId -ErrorAction SilentlyContinue } | Where-Object MainWindowTitle -eq 'winshear' } until ($w -or $n -ge 40)
    Start-Sleep 5; Check 'opened from Start; with an older one published it says nothing' ($w -and -not (Find-Button)) "$n s"
    Get-Window | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
    '9.9.10' | Set-Content "$web\in\winshear\VERSION"; Publish; '{"tag_name":"v9.9.10"}' | Set-Content "$web\latest"
    Start-Process $lnk -WorkingDirectory $dir; $n = 0; do { Start-Sleep 1; $n++; $b = Find-Button } until ($b -or $n -ge 40); Start-Sleep 3
    Check 'with a newer one there is a button, and nothing changes by itself' ($b -and (Get-Content "$dir\VERSION") -eq '9.9.9') "$n s  $($b.Current.Name)"
    $m = New-Object Drawing.Bitmap $s.Width, $s.Height; [Drawing.Graphics]::FromImage($m).CopyFromScreen(0, 0, 0, 0, $m.Size); $m.Save('C:\out\update.png')
    $was = @(Get-Window | ForEach-Object ProcessId); if ($b) { $b.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke() }
    $n = 0; do { Start-Sleep 1; $n++; $now = @(Get-Window | Where-Object ProcessId -notin $was) } until ($now -or $n -ge 60)
    Check 'the button updates and opens the new one' ($now -and (Get-Content "$dir\VERSION") -eq '9.9.10' -and (Get-ItemProperty $key).DisplayVersion -eq '9.9.10') "$n s"
    Start-Sleep 5; Get-Window | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
    # with a console inside the folder nothing can be moved: both stop with all of it in place, and can be tried again
    $in = Start-Process cmd.exe '/k' -WorkingDirectory $dir -WindowStyle Hidden -PassThru; Start-Sleep 1; $files = @(Get-ChildItem $dir -Recurse -File).Count
    $e = ''; try { Invoke-RestMethod "$at/get.ps1" | Invoke-Expression } catch { $e = "$_" }
    Check 'an update that cannot be done leaves the old one whole' ($e -and @(Get-ChildItem $dir -Recurse -File).Count -eq $files -and -not (Test-Path "$dir.new")) $e
    $p = Start-Process "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" "-NoProfile -ExecutionPolicy Bypass -File `"$dir\uninstall.ps1`" -Quiet" -Wait -PassThru -WindowStyle Hidden
    Check 'and so does uninstalling' ($p.ExitCode -eq 1 -and @(Get-ChildItem $dir -Recurse -File).Count -eq $files -and (Test-Path $key) -and (Test-Path $lnk)) "code $($p.ExitCode)"; Stop-Process -Id $in.Id -Force
    # while it is changing something, neither
    $busy = Start-Job { $m = New-Object Threading.Mutex $true, 'Global\winshear'; 'held'; Start-Sleep 60 }; while (-not ($busy | Receive-Job -Keep)) { Start-Sleep -Milliseconds 200 }
    $e = ''; try { Invoke-RestMethod "$at/get.ps1" | Invoke-Expression } catch { $e = "$_" }; Check 'nor in the middle of changes' ($e -like '*another window*') $e; Stop-Job $busy; Remove-Job $busy -Force
    # uninstalling, with the command that Settings uses
    $keep = "$env:ProgramData\winshear\test.txt"; [void](New-Item -ItemType Directory -Force (Split-Path $keep)); 'x' | Set-Content $keep
    [void](Invoke-CimMethod Win32_Process Create -Arguments @{ CommandLine = (Get-ItemProperty $key).QuietUninstallString; CurrentDirectory = $dir }); $n = 0; while (((Test-Path $key) -or (Test-Path "$dir.old")) -and $n -lt 20) { Start-Sleep 1; $n++ }
    Check 'uninstalled: folder, Start and Settings; the journal stays' (-not (Test-Path $dir) -and -not (Test-Path "$dir.old") -and -not (Test-Path $lnk) -and -not (Test-Path $key) -and (Test-Path $keep)) "$n s"; Remove-Item $keep
    # a folder of somebody else with that name
    Remove-Item $dir -Recurse -Force -ErrorAction SilentlyContinue; New-Item -ItemType Directory $dir | Out-Null; 'x' | Set-Content "$dir\theirs.txt"; $e = ''; try { Invoke-RestMethod "$at/get.ps1" | Invoke-Expression } catch { $e = "$_" }
    Check 'a folder that is not ours is not touched' ($e -like '*is not winshear*' -and (Test-Path "$dir\theirs.txt")) $e
    $env:WINSHEAR_NO_APPLY = '1'; $e = ''; try { Invoke-RestMethod "$at/get.ps1" | Invoke-Expression } catch { $e = "$_" }; $env:WINSHEAR_NO_APPLY = $null; Check 'WINSHEAR_NO_APPLY stops it' ($e -like '*WINSHEAR_NO_APPLY*') $e
} finally { try { [void](Invoke-WebRequest "$at/stop" -UseBasicParsing) } catch { }; [void](Wait-Job $server -Timeout 5); Remove-Job $server -Force; Remove-Item $web, $dir, $trap -Recurse -Force -ErrorAction SilentlyContinue }
"$fail failures"; exit $fail
