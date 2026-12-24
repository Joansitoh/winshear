# Makes the test machine look as if it had been set up in another country, for what depends on it (Edge). Windows protects that value with a driver,
# so: run it, Restart-TestVm, run it again. Test machine only. -Geo: https://learn.microsoft.com/en-us/windows/win32/intl/table-of-geographical-locations (244 USA, 217 Spain)
param([int]$Geo = 244)
. "$PSScriptRoot\..\guard.ps1"
Set-ItemProperty HKLM:\SYSTEM\CurrentControlSet\Services\UCPD Start 4
$k = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Control Panel\DeviceRegion'
try { Set-ItemProperty $k DeviceRegion $Geo; Set-WinHomeLocation $Geo } catch { }
$ok = (Get-ItemProperty $k).DeviceRegion -eq $Geo; if ($ok) { "region is $Geo" } else { 'restart the machine and run this again' }; exit [int](-not $ok)
