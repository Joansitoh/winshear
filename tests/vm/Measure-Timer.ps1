# What GlobalTimerResolutionRequests does: how long Sleep(1) really takes in a program that asks for nothing, alone and while another one holds the timer at 1 ms.
# Run it, apply gaming.global-timer-resolution, restart, run it again. Test machine only.
. "$PSScriptRoot\..\guard.ps1"
$code = @'
using System; using System.Diagnostics; using System.Runtime.InteropServices;
public static class Timer1 {
  [DllImport("kernel32")] static extern void Sleep(uint ms);
  [DllImport("winmm")] public static extern uint timeBeginPeriod(uint ms);
  public static double Average(int n) { var w = Stopwatch.StartNew(); for (int i = 0; i < n; i++) Sleep(1); return w.Elapsed.TotalMilliseconds / n; }
}
'@
Add-Type $code
$value = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\kernel').GlobalTimerResolutionRequests
$alone = 1..3 | ForEach-Object { [Timer1]::Average(200) }
$hold = "Add-Type @'`n$code`n'@; [void][Timer1]::timeBeginPeriod(1); 'own: {0:n2} ms' -f [Timer1]::Average(200) | Set-Content C:\out\holder.txt; Start-Sleep 60"
Remove-Item C:\out\holder.txt -ErrorAction SilentlyContinue
$p = Start-Process powershell.exe "-NoProfile -EncodedCommand $([Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($hold)))" -PassThru
$n = 0; while (-not (Test-Path C:\out\holder.txt) -and $n++ -lt 40) { Start-Sleep -Milliseconds 500 }; Start-Sleep 1
$with = 1..3 | ForEach-Object { [Timer1]::Average(200) }
$own = Get-Content C:\out\holder.txt -ErrorAction SilentlyContinue; Stop-Process $p -Force
"build $([Environment]::OSVersion.Version.Build), GlobalTimerResolutionRequests = $(if ($null -eq $value) { 'not there' } else { $value })"
"Sleep(1) alone: $(($alone | ForEach-Object { $_.ToString('n2') }) -join ', ') ms"
"Sleep(1) while another program holds 1 ms ($own): $(($with | ForEach-Object { $_.ToString('n2') }) -join ', ') ms"
exit $(if ($own) { 0 } else { 1 })
