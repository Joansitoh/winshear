# The first thing every script runs. A program of the person, without administrator rights, can write that person's modules folder, environment variables
# and temporary folder. Nothing that runs as administrator may take code or paths from there. Only .NET here: a command could already load a planted module.
$env:SystemRoot = [Environment]::GetFolderPath('Windows'); $env:windir = $env:SystemRoot; $env:SystemDrive = $env:SystemRoot.Substring(0, 2)
$env:ProgramData = [Environment]::GetFolderPath('CommonApplicationData'); $env:ProgramFiles = [Environment]::GetFolderPath('ProgramFiles')
$env:ComSpec = "$env:SystemRoot\System32\cmd.exe"
$env:PATH = "$env:SystemRoot\System32;$env:SystemRoot;$env:SystemRoot\System32\Wbem;$env:SystemRoot\System32\WindowsPowerShell\v1.0"
$env:PSModulePath = "$PSHOME\Modules;$env:ProgramFiles\WindowsPowerShell\Modules"
if (([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { $env:TEMP = "$env:SystemRoot\Temp"; $env:TMP = $env:TEMP }
