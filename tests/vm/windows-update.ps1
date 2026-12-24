# Does Windows still update after a preset? Installs what Windows Update offers and says how it went. Test machine only.
# Restart-TestVm and run it again until it says "nothing left to install".
. "$PSScriptRoot\..\guard.ps1"
$clock = [Diagnostics.Stopwatch]::StartNew(); function Say($t) { '{0,5:n0}s  {1}' -f $clock.Elapsed.TotalSeconds, $t }
$v = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'; Say "build $($v.CurrentBuild).$($v.UBR) $($v.DisplayVersion) $($v.EditionID)"
$session = New-Object -ComObject Microsoft.Update.Session
$found = $session.CreateUpdateSearcher().Search("IsInstalled=0 and Type='Software' and IsHidden=0").Updates
if (-not $found.Count) { Say 'nothing left to install'; Say '0 failures'; exit 0 }
$todo = New-Object -ComObject Microsoft.Update.UpdateColl
foreach ($u in $found) { Say "offered: $($u.Title)"; if (-not $u.EulaAccepted) { $u.AcceptEula() }; [void]$todo.Add($u) }
$d = $session.CreateUpdateDownloader(); $d.Updates = $todo; Say "downloaded: result $($d.Download().ResultCode)"
$i = $session.CreateUpdateInstaller(); $i.Updates = $todo; $r = $i.Install(); $fail = 0
for ($n = 0; $n -lt $todo.Count; $n++) { $x = $r.GetUpdateResult($n); $ok = $x.ResultCode -in 2, 3; if (-not $ok) { $fail++ }; Say ('{0}  {1}  0x{2:X8}' -f $(if ($ok) { 'ok   ' } else { 'FAIL ' }), $todo.Item($n).Title, $x.HResult) }
Say "needs a restart: $($r.RebootRequired)"; Say "$fail failures"; exit $fail
