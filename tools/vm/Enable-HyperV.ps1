<#
Gets a PC ready to try winshear in a full virtual machine. Read it first: four steps.

  1. Turns on Hyper-V, which comes with Windows 11 Pro, Enterprise and Education.
  2. Adds YOUR account to the group "Hyper-V Administrators", to handle virtual machines without being administrator.
     Mind: whoever is in that group can, in practice, take control of the PC. -Undo takes it out.
  3. Makes the folder for the machines (C:\winshear-vm unless you say another), where only you write.
  4. Tells you to restart. It does not restart by itself.

It downloads nothing and touches neither your files nor any other setting.
Use: right click on Start > Terminal (Admin), and paste:
  powershell -ExecutionPolicy Bypass -File <folder of the project>\tools\vm\Enable-HyperV.ps1
To go back: the same with -Undo at the end (the folder stays; delete it yourself if you want).
#>
param([string]$User = "$env:USERDOMAIN\$env:USERNAME", [string]$Folder = 'C:\winshear-vm', [switch]$Undo)
$ErrorActionPreference = 'Stop'
if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Open it from a terminal as administrator.' }
$group = Get-LocalGroup -SID 'S-1-5-32-578'   # by SID: the name changes with the language
$sid = (New-Object Security.Principal.NTAccount $User).Translate([Security.Principal.SecurityIdentifier]).Value
$member = @(Get-LocalGroupMember -SID $group.SID | Where-Object { $_.SID.Value -eq $sid }).Count -gt 0

if ($Undo) {
    if ($member) { Remove-LocalGroupMember -SID $group.SID -Member $sid }
    Disable-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V-All -NoRestart | Out-Null
    'Done. Restart when you can, to finish removing Hyper-V.'
    return
}
Enable-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V-All -All -NoRestart | Out-Null
if (-not $member) { Add-LocalGroupMember -SID $group.SID -Member $sid }
New-Item -ItemType Directory -Force $Folder | Out-Null
icacls.exe $Folder /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' "*${sid}:(OI)(CI)F" | Out-Null
"Hyper-V: $((Get-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V-All).State)"
"$User is in '$($group.Name)'. Folder: $Folder"
'It needs a restart. Do it when it suits you.'
