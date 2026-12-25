# Downloads the latest winshear, checks it and opens it:   irm https://raw.githubusercontent.com/Joansitoh/winshear/main/get.ps1 | iex
# It goes to Program Files, where only an administrator can write, because the tool runs as administrator. It gets its place in Start and in Settings > Apps, where it is uninstalled. Run it again to update.
# Plain ASCII, and inside a function called at the end: half a download does nothing.
function Get-Winshear {
    $ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue'
    $me = 'https://raw.githubusercontent.com/Joansitoh/winshear/main/get.ps1'; $from = 'https://github.com/Joansitoh/winshear/releases/latest/download'
    $es = [Globalization.CultureInfo]::CurrentUICulture.TwoLetterISOLanguageName -eq 'es'; $win = [Environment]::GetFolderPath('Windows')
    if ($env:WINSHEAR_NO_APPLY) { throw 'WINSHEAR_NO_APPLY is set: nothing is downloaded or changed on this PC.' }
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072   # TLS 1.2
    $ps = "$win\System32\WindowsPowerShell\v1.0\powershell.exe"
    if ([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess) { & "$win\Sysnative\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -Command "irm $me | iex"; return }   # or it would go to Program Files (x86)
    if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        Write-Host $(if ($es) { 'winshear necesita permiso de administrador: acepta el aviso de Windows.' } else { 'winshear needs administrator permission: accept the Windows prompt.' })
        Start-Process $ps -Verb RunAs -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', "`$env:PSModulePath = `$PSHOME + '\Modules'; try { irm $me | iex } catch { Write-Host `$_ -ForegroundColor Red; Read-Host 'Enter' }"
        return
    }
    $dir = "$([Environment]::GetFolderPath('ProgramFiles'))\winshear"; $new = "$dir.new"
    if ((Test-Path $dir) -and -not (Test-Path "$dir\winshear.ps1")) { throw "$dir exists and is not winshear: nothing was touched." }
    Write-Host $(if ($es) { 'Descargando winshear...' } else { 'Downloading winshear...' })
    # The same lock as when it changes Windows: not in the middle of that, nor two at once
    $one = New-Object Threading.Mutex $false, 'Global\winshear'; try { $mine = $one.WaitOne(0) } catch [Threading.AbandonedMutexException] { $mine = $true }
    if (-not $mine) { throw 'winshear is making changes in another window: wait for it to finish.' }
    try {
        # Everything happens inside Program Files, so that nothing without administrator rights can change the file between the check and its use
        if (Test-Path $new) { Remove-Item $new -Recurse -Force }; [void](New-Item -ItemType Directory $new)
        foreach ($f in 'winshear.zip', 'winshear.zip.sha256') { Invoke-WebRequest "$from/$f" -OutFile "$new\$f" -UseBasicParsing }
        if ((Get-FileHash "$new\winshear.zip" -Algorithm SHA256).Hash -ne ([IO.File]::ReadAllText("$new\winshear.zip.sha256") -split '\s')[0]) { throw 'The download does not match its SHA-256: nothing was changed.' }
        Expand-Archive "$new\winshear.zip" $new
        if (-not (Test-Path "$new\winshear\winshear.ps1")) { throw 'The download is not what was expected: nothing was changed.' }
        # The old one is put aside in one go: if something has it open, it stays whole. A console that is inside that folder counts, this one too
        Set-Location $win; [Environment]::CurrentDirectory = $win
        if (Test-Path $dir) { Move-Item $dir "$new\old" }
        try { Move-Item "$new\winshear" $dir } catch { if (Test-Path "$new\old") { Move-Item "$new\old" $dir }; throw }
        if (Test-Path "$dir\uninstall.ps1") {   # 0.9.0 does not have it
            $link = (New-Object -ComObject WScript.Shell).CreateShortcut("$([Environment]::GetFolderPath('CommonPrograms'))\winshear.lnk")
            $link.TargetPath = "$dir\winshear.cmd"; $link.IconLocation = "$dir\ui\winshear.ico"; $link.WindowStyle = 7; $link.Save()
            $key = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\winshear'; [void](New-Item $key -Force)
            $remove = "`"$ps`" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$dir\uninstall.ps1`""
            $about = @{ DisplayName = 'winshear'; DisplayVersion = [IO.File]::ReadAllText("$dir\VERSION").Trim(); Publisher = 'Joansitoh'; DisplayIcon = "$dir\ui\winshear.ico"; InstallLocation = $dir
                URLInfoAbout = 'https://github.com/Joansitoh/winshear'; UninstallString = $remove; QuietUninstallString = "$remove -Quiet"; NoModify = 1; NoRepair = 1
                EstimatedSize = [int]((Get-ChildItem $dir -Recurse -File | Measure-Object Length -Sum).Sum / 1KB) }
            foreach ($k in $about.Keys) { Set-ItemProperty $key $k $about[$k] }
        }
    } finally { Remove-Item $new -Recurse -Force -ErrorAction SilentlyContinue; $one.ReleaseMutex(); $one.Dispose() }
    Write-Host $(if ($es) { "Listo: $dir. Abriendo..." } else { "Ready: $dir. Opening..." })
    # Not Start-Process: it asks this person's registry, which any program can write, how to open things
    $start = New-Object Diagnostics.ProcessStartInfo $ps, "-NoProfile -ExecutionPolicy Bypass -File `"$dir\winshear.ps1`""; $start.UseShellExecute = $false; $start.CreateNoWindow = $true; [void][Diagnostics.Process]::Start($start)
}
# As administrator, no modules from the folders of the person: any program can put one there with the name of a command used here
& { $was = $env:PSModulePath; $env:PSModulePath = "$PSHOME\Modules"; try { Get-Winshear } finally { $env:PSModulePath = $was } }
