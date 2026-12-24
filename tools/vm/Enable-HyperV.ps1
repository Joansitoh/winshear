<#
Prepara este PC para probar winshear en una máquina virtual completa. Léelo antes: son cuatro pasos.

  1. Activa Hyper-V, que ya viene con Windows 11 Pro (ahora solo está activo el Sandbox).
  2. Añade TU usuario al grupo "Administradores de Hyper-V", para manejar máquinas virtuales sin ser administrador.
     Ojo: quien está en ese grupo puede, en la práctica, llegar a controlar el PC. Se quita con -Undo.
  3. Crea la carpeta de las máquinas (C:\winshear-vm por defecto), donde solo escribes tú.
  4. Te avisa de que reinicies. No reinicia solo.

No descarga nada, no toca tus archivos ni ningún otro ajuste.
Uso: clic derecho en Inicio > Terminal (Administrador), y pega:
  powershell -ExecutionPolicy Bypass -File <carpeta del proyecto>\tools\vm\Enable-HyperV.ps1
Para dejarlo como estaba: el mismo comando con -Undo al final (la carpeta se queda; bórrala tú si quieres).
#>
param([string]$User = "$env:USERDOMAIN\$env:USERNAME", [string]$Folder = 'C:\winshear-vm', [switch]$Undo)
$ErrorActionPreference = 'Stop'
if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Ábrelo desde una terminal de administrador.' }
$group = Get-LocalGroup -SID 'S-1-5-32-578'   # por SID: el nombre cambia con el idioma
$sid = (New-Object Security.Principal.NTAccount $User).Translate([Security.Principal.SecurityIdentifier]).Value
$member = @(Get-LocalGroupMember -SID $group.SID | Where-Object { $_.SID.Value -eq $sid }).Count -gt 0

if ($Undo) {
    if ($member) { Remove-LocalGroupMember -SID $group.SID -Member $sid }
    Disable-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V-All -NoRestart | Out-Null
    'Hecho. Reinicia cuando puedas para terminar de quitar Hyper-V.'
    return
}
Enable-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V-All -All -NoRestart | Out-Null
if (-not $member) { Add-LocalGroupMember -SID $group.SID -Member $sid }
New-Item -ItemType Directory -Force $Folder | Out-Null
icacls.exe $Folder /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' "*${sid}:(OI)(CI)F" | Out-Null
"Hyper-V: $((Get-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V-All).State)"
"$User está en '$($group.Name)'. Carpeta: $Folder"
'Falta un reinicio. Hazlo cuando te venga bien.'
