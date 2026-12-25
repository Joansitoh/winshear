# Takes winshear itself off this PC: its folder and its place in Start and in Settings > Apps, which is what calls this.
# What it changed in Windows stays as it is, and so does the journal in %ProgramData%\winshear: install it again and Undo still works.
param([switch]$Quiet)
. ([scriptblock]::Create([IO.File]::ReadAllText("$PSScriptRoot\engine\env.ps1")))   # first of all: see that file
$ErrorActionPreference = 'Stop'; $dir = "$env:ProgramFiles\winshear"; $es = (Get-UICulture).TwoLetterISOLanguageName -in 'es', 'ca', 'gl', 'eu'
Add-Type -AssemblyName System.Windows.Forms
try {
    if ($env:WINSHEAR_NO_APPLY) { throw 'WINSHEAR_NO_APPLY is set: nothing is changed on this PC.' }
    if ($PSScriptRoot -ne $dir) { throw $(if ($es) { "Esta copia no está instalada: para quitarla, borra su carpeta, $PSScriptRoot" } else { "This copy is not installed: to remove it, delete its folder, $PSScriptRoot" }) }
    if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        Start-Process "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -Verb RunAs -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" $(if ($Quiet) { '-Quiet' })"
        exit
    }
    $ask = if ($es) { "¿Quitar winshear de este PC?`n`nLo que cambiaste en Windows se queda como está. Si quieres recuperarlo, responde No, abre winshear y usa Deshacer. También podrás hacerlo si lo instalas otra vez." }
        else { "Remove winshear from this PC?`n`nWhat you changed in Windows stays as it is. To put it back, answer No, open winshear and use Undo. You can also do that if you install it again." }
    if (-not $Quiet -and [Windows.Forms.MessageBox]::Show($ask, 'winshear', 'YesNo', 'Question', 'Button2') -ne 'Yes') { exit }
    # The same lock as when it changes Windows: not in the middle of that
    $one = New-Object Threading.Mutex $false, 'Global\winshear'; try { $mine = $one.WaitOne(0) } catch [Threading.AbandonedMutexException] { $mine = $true }
    if (-not $mine) { throw $(if ($es) { 'winshear está haciendo cambios en otra ventana: espera a que termine.' } else { 'winshear is making changes in another window: wait for it to finish.' }) }
    # Renamed first, which is all or nothing: if a console is inside, this stops here and it can be tried again
    Set-Location $env:SystemRoot; [Environment]::CurrentDirectory = $env:SystemRoot; $old = "$dir.old"
    if (Test-Path $old) { Remove-Item $old -Recurse -Force }; Move-Item $dir $old
    Remove-Item "$([Environment]::GetFolderPath('CommonPrograms'))\winshear.lnk" -Force -ErrorAction SilentlyContinue
    Remove-Item 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\winshear' -Recurse -ErrorAction SilentlyContinue
    Remove-Item $old -Recurse -Force
} catch { if (-not $Quiet) { [void][Windows.Forms.MessageBox]::Show("$_", 'winshear', 'OK', 'Error') }; exit 1 }
