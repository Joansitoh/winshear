# Takes winshear itself off this PC: its folder and its place in Start and in Settings > Apps, which is what calls this.
# What it changed in Windows stays as it is, and so does the journal in %ProgramData%\winshear: install it again and Undo still works.
param([switch]$Quiet)
. ([scriptblock]::Create([IO.File]::ReadAllText("$PSScriptRoot\engine\env.ps1")))   # first of all: see that file
$ErrorActionPreference = 'Stop'; $dir = "$env:ProgramFiles\winshear"; $es = (Get-UICulture).TwoLetterISOLanguageName -in 'es', 'ca', 'gl', 'eu'
if ($env:WINSHEAR_NO_APPLY) { throw 'WINSHEAR_NO_APPLY is set: nothing is changed on this PC.' }
if ($PSScriptRoot -ne $dir) { throw "This copy was not installed: to remove it, delete its folder, $PSScriptRoot" }
Add-Type -AssemblyName System.Windows.Forms
try {
    if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        Start-Process "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -Verb RunAs -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" $(if ($Quiet) { '-Quiet' })"
        exit
    }
    $ask = if ($es) { "¿Quitar winshear de este PC?`n`nLo que cambiaste en Windows se queda como está. Si quieres recuperarlo, responde No, abre winshear y usa Deshacer. También podrás hacerlo si lo instalas otra vez." }
        else { "Remove winshear from this PC?`n`nWhat you changed in Windows stays as it is. To put it back, answer No, open winshear and use Undo. You can also do that if you install it again." }
    if (-not $Quiet -and [Windows.Forms.MessageBox]::Show($ask, 'winshear', 'YesNo', 'Question', 'Button2') -ne 'Yes') { exit }
    Set-Location $env:SystemRoot; [Environment]::CurrentDirectory = $env:SystemRoot   # a folder in use cannot be deleted
    Remove-Item $dir -Recurse -Force
    Remove-Item "$([Environment]::GetFolderPath('CommonPrograms'))\winshear.lnk" -Force -ErrorAction SilentlyContinue
    Remove-Item 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\winshear' -Recurse -ErrorAction SilentlyContinue   # the last one: if something fails, it can be tried again
} catch { if (-not $Quiet) { [void][Windows.Forms.MessageBox]::Show("$_", 'winshear', 'OK', 'Error') }; exit 1 }
