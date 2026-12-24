# PowerShell 7 module. A full Windows for what the sandbox cannot do. Needs tools/vm/Enable-HyperV.ps1 once (and a restart); no administrator after that.
#   New-TestVm -Iso <official evaluation ISO>   installs Windows without questions
#   Complete-TestVm                             waits for it and keeps its disk as the base, never written again
#   Reset-TestVm                                a clean machine: starts from the base in half a minute, signed in
#   Invoke-TestVm -Script tests/x.ps1           copies the repo in, runs a script there, brings back C:\out
#   Save-VmScreen -Path x.png                   what the screen shows
# Every function takes -Name: Reset-TestVm -Name winshear-test-2 makes a second machine from the same base, to test two things at once (4 GB of memory each).
Set-StrictMode -Version 1; $ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue'
$script:Name = 'winshear-test'; $script:Home1 = $env:WINSHEAR_VM_DIR ?? 'C:\winshear-vm'
$script:Repo = (Resolve-Path "$PSScriptRoot\..\..").Path

function Get-VmCredential {
    # A throwaway password for a throwaway machine, kept in the folder only the owner can read
    $f = "$Home1\password.txt"
    if (-not (Test-Path $f)) { 'Wz1-' + [guid]::NewGuid().ToString('N').Substring(0, 16) | Set-Content $f -NoNewline }
    [pscredential]::new('tester', (ConvertTo-SecureString (Get-Content $f -Raw) -AsPlainText -Force))
}

function New-Iso([string]$folder, [string]$iso) {
    # Windows' own disc writer (IMAPI2), so nothing has to be installed
    $image = New-Object -ComObject IMAPI2FS.MsftFileSystemImage; $image.FileSystemsToCreate = 3; $image.VolumeName = 'ANSWER'; $image.Root.AddTree($folder, $false)
    if (-not ('IsoWriter' -as [type])) { Add-Type 'using System; using System.IO; using System.Runtime.InteropServices.ComTypes; public static class IsoWriter { public static void Write(object s, string p) { var i = (IStream)s; var b = new byte[65536]; var n = System.Runtime.InteropServices.Marshal.AllocHGlobal(4); try { using (var f = File.Create(p)) while (true) { i.Read(b, b.Length, n); int r = System.Runtime.InteropServices.Marshal.ReadInt32(n); if (r == 0) break; f.Write(b, 0, r); } } finally { System.Runtime.InteropServices.Marshal.FreeHGlobal(n); } } }' }
    [IsoWriter]::Write($image.CreateResultImage().ImageStream, $iso)
}

function Get-VmWmi([string]$class) {
    $vm = Get-CimInstance -Namespace root\virtualization\v2 -ClassName Msvm_ComputerSystem -Filter "ElementName='$Name'"
    if ($class) { Get-CimAssociatedInstance -InputObject $vm -ResultClassName $class } else { $vm }
}
function Send-VmKey([int]$code, [string]$Name = $script:Name) { [void](Invoke-CimMethod -InputObject (Get-VmWmi Msvm_Keyboard) -MethodName TypeKey -Arguments @{ keyCode = [uint32]$code }) }

function Save-VmScreen([Parameter(Mandatory)][string]$Path, [int]$Width = 1280, [int]$Height = 800, [string]$Name = $script:Name) {
    $set = Get-VmWmi Msvm_VirtualSystemSettingData | Where-Object VirtualSystemType -eq 'Microsoft:Hyper-V:System:Realized'
    $svc = Get-CimInstance -Namespace root\virtualization\v2 -ClassName Msvm_VirtualSystemManagementService
    $r = Invoke-CimMethod -InputObject $svc -MethodName GetVirtualSystemThumbnailImage -Arguments @{ TargetSystem = $set; WidthPixels = [uint16]$Width; HeightPixels = [uint16]$Height }
    if (-not $r.ImageData) { throw 'The machine shows nothing' }
    Add-Type -AssemblyName System.Drawing
    $b = [Drawing.Bitmap]::new($Width, $Height, [Drawing.Imaging.PixelFormat]::Format16bppRgb565)
    $d = $b.LockBits([Drawing.Rectangle]::new(0, 0, $Width, $Height), 'WriteOnly', $b.PixelFormat)
    [Runtime.InteropServices.Marshal]::Copy([byte[]]$r.ImageData, 4, $d.Scan0, $Width * $Height * 2); $b.UnlockBits($d)   # the first 4 bytes are the length
    $b.Save($Path, [Drawing.Imaging.ImageFormat]::Png); $b.Dispose()
}

function Wait-TestVm([int]$Minutes = 10, [string]$Name = $script:Name) {
    # Until tester's own desktop has been there for 20 seconds. Setup shows an explorer of another account, and then updates and restarts.
    $end = (Get-Date).AddMinutes($Minutes); $since = $null
    while ($true) {
        $there = try { Invoke-Command -VMName $Name -Credential (Get-VmCredential) -ErrorAction Stop {
                (Get-ItemProperty HKLM:\SYSTEM\Setup).OOBEInProgress -ne 1 -and @(Get-Process explorer -IncludeUserName -ErrorAction SilentlyContinue | Where-Object UserName -like '*\tester').Count -gt 0 } } catch { $false }
        if (-not $there) { $since = $null } elseif (-not $since) { $since = Get-Date } elseif (((Get-Date) - $since).TotalSeconds -ge 20) { return }
        if ((Get-Date) -gt $end) { throw "The machine is not ready after $Minutes minutes" }
        Start-Sleep 4
    }
}

function Set-TestVm {
    Set-VM $Name -ProcessorCount $Cpu -StaticMemory -AutomaticCheckpointsEnabled $false -AutomaticStartAction Nothing -AutomaticStopAction TurnOff -CheckpointType Standard
    Set-VMVideo $Name -HorizontalResolution 1280 -VerticalResolution 800 -ResolutionType Single
}

function New-TestVm([Parameter(Mandatory)][string]$Iso, [string]$Language = (Get-UICulture).Name, [int]$MemoryGB = 8, [int]$Cpu = 6) {
    if (Get-VM $Name -ErrorAction SilentlyContinue) { throw "$Name already exists" }
    # -Language must be the one of the ISO, or setup stops and asks
    [void](New-Item -ItemType Directory -Force $Home1)
    $c = Get-VmCredential; $answer = "$Home1\answer"; New-Item -ItemType Directory -Force $answer | Out-Null
    [IO.File]::ReadAllText("$PSScriptRoot\autounattend.xml").Replace('{{PASSWORD}}', $c.GetNetworkCredential().Password).Replace('{{LANGUAGE}}', $Language) | Set-Content "$answer\autounattend.xml" -Encoding utf8
    New-Iso $answer "$Home1\answer.iso"; Remove-Item $answer -Recurse
    [void](New-VM -Name $Name -Generation 2 -MemoryStartupBytes ($MemoryGB * 1GB) -Path $Home1 -NewVHDPath "$Home1\$Name.vhdx" -NewVHDSizeBytes 80GB -SwitchName 'Default Switch')
    Set-TestVm
    Add-VMDvdDrive $Name -Path $Iso; Add-VMDvdDrive $Name -Path "$Home1\answer.iso"
    Set-VMFirmware $Name -FirstBootDevice (Get-VMDvdDrive $Name | Where-Object Path -eq $Iso)
    Start-VM $Name
    1..12 | ForEach-Object { Start-Sleep -Milliseconds 900; try { Send-VmKey 0x20 } catch { } }   # "press any key to boot from CD"
}

function Complete-TestVm {
    # After the first sign-in: takes the discs out and keeps this state
    Wait-TestVm 45
    Get-VMDvdDrive $Name | Remove-VMDvdDrive; Remove-Item "$Home1\answer.iso" -ErrorAction SilentlyContinue
    Invoke-Command -VMName $Name -Credential (Get-VmCredential) {
        powercfg.exe /change monitor-timeout-ac 0; powercfg.exe /change standby-timeout-ac 0   # a dark screen stops the shell and gives black pictures
        # Edge starts updating itself at the first start and blocks its own removal meanwhile
        $end = (Get-Date).AddMinutes(25); $quiet = 0
        while ($quiet -lt 9 -and (Get-Date) -lt $end) { Start-Sleep 10; if (Get-Process setup, MicrosoftEdge_X64_*, MicrosoftEdge_ARM64_* -ErrorAction SilentlyContinue) { $quiet = 0 } else { $quiet++ } }
    }
    Invoke-Command -VMName $Name -Credential (Get-VmCredential) { shutdown.exe /s /t 0 }
    while ((Get-VM $Name).State -ne 'Off') { Start-Sleep 2 }
    $disk = (Get-VMHardDiskDrive $Name).Path; Remove-VM $Name -Force; Move-Item $disk "$Home1\base.vhdx"; Set-ItemProperty "$Home1\base.vhdx" IsReadOnly $true
}

function Reset-TestVm([string]$Name = $script:Name, [int]$MemoryGB = 4, [int]$Cpu = 6) {
    # The machine is only the differences with the base: throw them away and start again
    if ($Name -notlike 'winshear-test*') { throw 'Only machines of this project: winshear-test*' }
    $disk = "$Home1\$Name.vhdx"; if (-not (Test-Path "$Home1\base.vhdx")) { throw 'No base yet: New-TestVm, then Complete-TestVm' }
    if (Get-VM $Name -ErrorAction SilentlyContinue) { Stop-VM $Name -TurnOff -Force -WarningAction SilentlyContinue; Remove-VM $Name -Force }
    if (Test-Path $disk) { Remove-Item $disk }
    [void](New-VHD -Path $disk -ParentPath "$Home1\base.vhdx" -Differencing)
    [void](New-VM -Name $Name -Generation 2 -MemoryStartupBytes ($MemoryGB * 1GB) -Path $Home1 -VHDPath $disk -SwitchName 'Default Switch')
    Set-TestVm; Start-VM $Name; Wait-TestVm -Name $Name
}

function Remove-TestVm([string]$Name = $script:Name) {
    if ($Name -notlike 'winshear-test*') { throw 'Only machines of this project: winshear-test*' }
    Stop-VM $Name -TurnOff -Force -WarningAction SilentlyContinue; Remove-VM $Name -Force; Remove-Item "$Home1\$Name.vhdx"
}

function Restart-TestVm([string]$Name = $script:Name) { Invoke-Command -VMName $Name -Credential (Get-VmCredential) { shutdown.exe /r /t 0 }; Start-Sleep 15; Wait-TestVm -Name $Name }

function Connect-Vm {
    # Refused now and then for some seconds, above all just after starting
    for ($i = 1; ; $i++) { try { return New-PSSession -VMName $Name -Credential (Get-VmCredential) -ErrorAction Stop } catch { if ($i -ge 10) { throw }; Start-Sleep 4 } }
}

function Invoke-TestVm([Parameter(Mandatory)][string]$Script, [string[]]$Arguments, [string]$OutDir = "$Repo\out\vm", [int]$Minutes = 30, [switch]$Keep, [string]$Name = $script:Name) {   # -Keep: leave what earlier steps wrote in C:\out
    $s = Connect-Vm
    try {
        $zip = "$env:TEMP\$Name-repo.zip"; git -C $Repo archive --format=zip -o $zip "$(git -C $Repo stash create)$(if (-not (git -C $Repo status --porcelain -uno)) { 'HEAD' })"
        Copy-Item $zip -Destination C:\repo.zip -ToSession $s -Force
        Invoke-Command -Session $s { Remove-Item C:\repo -Recurse -Force -ErrorAction SilentlyContinue; Expand-Archive C:\repo.zip C:\repo -Force; New-Item -ItemType Directory -Force C:\out | Out-Null; if (-not $using:Keep) { Remove-Item C:\out\* -Recurse -Force }; New-Item C:\winshear-test-machine -ItemType File -Force | Out-Null }
        $rel = [IO.Path]::GetRelativePath($Repo, (Resolve-Path $Script).Path); $log = "C:\out\$($rel -replace '[\\/ ]', '_').log"
        # As a task of the signed-in person, elevated: PowerShell Direct alone has no desktop, and cleanmgr, the shell or a window need one
        Invoke-Command -Session $s {
            param($f, $a, $l)
            Remove-Item C:\run.exit -ErrorAction SilentlyContinue
            "@powershell -NoProfile -ExecutionPolicy Bypass -File ""C:\repo\$f"" $a > ""$l"" 2>&1`r`n@>C:\run.exit echo %errorlevel%" | Set-Content C:\run.cmd -Encoding ascii
            $do = New-ScheduledTaskAction -Execute conhost.exe -Argument '--headless cmd.exe /c C:\run.cmd'
            $who = New-ScheduledTaskPrincipal -UserId "$env:COMPUTERNAME\tester" -LogonType Interactive -RunLevel Highest
            $how = New-ScheduledTaskSettingsSet -ExecutionTimeLimit 0 -AllowStartIfOnBatteries -Priority 4
            Register-ScheduledTask -TaskName test-run -Action $do -Principal $who -Settings $how -Force | Start-ScheduledTask
        } -ArgumentList $rel, ($Arguments -join ' '), $log
        $end = (Get-Date).AddMinutes($Minutes); $code = ''
        while (-not $code) { Start-Sleep 3; if ((Get-Date) -gt $end) { $code = 'timeout'; Invoke-Command -Session $s { Stop-ScheduledTask test-run; Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object CommandLine -like '*C:\repo\*' | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }; Start-Sleep 2 } } else { if ($s.State -ne 'Opened') { Remove-PSSession $s; $s = Connect-Vm }; try { $code = [string](Invoke-Command -Session $s { Get-Content C:\run.exit -ErrorAction SilentlyContinue }) } catch { } } }
        New-Item -ItemType Directory -Force $OutDir | Out-Null; Copy-Item C:\out\* -Destination $OutDir -FromSession $s -Recurse -Force
        [pscustomobject]@{ Script = $rel; ExitCode = $code; Log = Join-Path $OutDir (Split-Path $log -Leaf) }
    } finally { Remove-PSSession $s }
}
Export-ModuleMember -Function New-TestVm, Complete-TestVm, Reset-TestVm, Restart-TestVm, Remove-TestVm, Wait-TestVm, Invoke-TestVm, Save-VmScreen, Send-VmKey, Get-VmCredential
