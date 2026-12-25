# Downloads the latest winshear, checks it and opens it:   irm https://raw.githubusercontent.com/Joansitoh/winshear/main/get.ps1 | iex
# It goes to Program Files, where only an administrator can write, because the tool runs as administrator. Run it again to update. To remove it, delete that folder.
# Plain ASCII, and inside a function called at the end: half a download does nothing.
function Get-Winshear {
    $ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue'
    $me = 'https://raw.githubusercontent.com/Joansitoh/winshear/main/get.ps1'; $from = 'https://github.com/Joansitoh/winshear/releases/latest/download'
    $es = (Get-UICulture).TwoLetterISOLanguageName -eq 'es'
    if ($env:WINSHEAR_NO_APPLY) { throw 'WINSHEAR_NO_APPLY is set: nothing is downloaded or changed on this PC.' }
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072   # TLS 1.2
    $ps = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
    if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        Write-Host $(if ($es) { 'winshear necesita permiso de administrador: acepta el aviso de Windows.' } else { 'winshear needs administrator permission: accept the Windows prompt.' })
        Start-Process $ps -Verb RunAs -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', "try { irm $me | iex } catch { Write-Host `$_ -ForegroundColor Red; Read-Host 'Enter' }"
        return
    }
    $dir = "$env:ProgramFiles\winshear"; $new = "$dir.new"
    if ((Test-Path $dir) -and -not (Test-Path "$dir\winshear.ps1")) { throw "$dir exists and is not winshear: nothing was touched." }
    Write-Host $(if ($es) { 'Descargando winshear...' } else { 'Downloading winshear...' })
    # Everything happens inside Program Files, so that nothing without administrator rights can change the file between the check and its use
    if (Test-Path $new) { Remove-Item $new -Recurse -Force }; [void](New-Item -ItemType Directory $new)
    try {
        foreach ($f in 'winshear.zip', 'winshear.zip.sha256') { Invoke-WebRequest "$from/$f" -OutFile "$new\$f" -UseBasicParsing }
        if ((Get-FileHash "$new\winshear.zip" -Algorithm SHA256).Hash -ne ([IO.File]::ReadAllText("$new\winshear.zip.sha256") -split '\s')[0]) { throw 'The download does not match its SHA-256: nothing was changed.' }
        Expand-Archive "$new\winshear.zip" $new
        if (-not (Test-Path "$new\winshear\winshear.ps1")) { throw 'The download is not what was expected: nothing was changed.' }
        if (Test-Path $dir) { Remove-Item $dir -Recurse -Force }
        Move-Item "$new\winshear" $dir
    } finally { Remove-Item $new -Recurse -Force -ErrorAction SilentlyContinue }
    Write-Host $(if ($es) { "Listo: $dir. Abriendo..." } else { "Ready: $dir. Opening..." })
    Start-Process "$dir\winshear.cmd" -WindowStyle Hidden
}
Get-Winshear
