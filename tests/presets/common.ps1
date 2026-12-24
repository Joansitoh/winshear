# Shared by the preset tests: refuses outside the sandbox, picks the entries, and looks at Windows without the engine.
$ErrorActionPreference = 'Stop'
if (-not (Test-Path 'C:\repo') -or $env:WINSHEAR_NO_APPLY -or [Security.Principal.WindowsIdentity]::GetCurrent().User.Value -notmatch '-504$') {   # 504: the sandbox's own account
    'Refusing: this only runs inside the sandbox.'; exit 99 }
Import-Module C:\repo\engine\winshear.psm1
$ctx = Get-WinshearContext; $clock = [Diagnostics.Stopwatch]::StartNew(); $fail = 0
function Say($t) { '{0,5:n0}s  {1}' -f $clock.Elapsed.TotalSeconds, $t }
$catalog = @(Get-WinshearCatalog)
$picked = if ($Set -eq 'optional') { @($catalog | Where-Object level -eq 'optional') } else { @(Select-WinshearEntry $catalog -Preset $Set) }
$picked = @($picked | Where-Object { $id = $_.id; -not @($Skip | Where-Object { $id -like $_ }).Count })

function Native([string]$line) { (cmd.exe /d /c "$line 2>nul" | Out-String).Trim() }
function Picture {
    # target -> text, read without the engine
    $p = @{}; $tasks = @{}; Get-ScheduledTask | ForEach-Object { $tasks["$($_.TaskPath)$($_.TaskName)"] = [string]$_.State -ne 'Disabled' }
    foreach ($a in $picked | ForEach-Object { $_.actions }) {
        if ($a.type -eq 'registry') {
            $path = $a.path -replace '^HKCU\\', "HKU\$($ctx.UserSid)\"
            $p["reg|$path|$($a.name)"] = if ($a.op -eq 'deleteKey') { Native "reg query ""$path"" /s" } elseif ($a.name) { Native "reg query ""$path"" /v ""$($a.name)""" } else { Native "reg query ""$path"" /ve" }
            $parts = $path.Split('\'); for ($i = 4; $i -le $parts.Count; $i++) { $k = $parts[0..($i - 1)] -join '\'; if (-not $p.ContainsKey("key|$k")) { $p["key|$k"] = [string](Test-Path -LiteralPath "Registry::$($k -replace '^HKLM', 'HKEY_LOCAL_MACHINE' -replace '^HKU', 'HKEY_USERS')") } }
        } elseif ($a.type -eq 'service') { $p["service|$($a.name)"] = ((Native "sc qc $($a.name)") -split "`n" | Where-Object { $_ -match 'START_TYPE|TIPO_INICIO' }) -join '' }
        elseif ($a.type -eq 'task') { foreach ($t in $tasks.Keys) { if ($t -like "$($a.path)$($a.name)") { $p["task|$t"] = [string]$tasks[$t] } } }
    }
    $p
}
function Health {
    [ordered]@{
        explorer = [bool](Get-Process explorer -ErrorAction SilentlyContinue); startMenu = [bool](Get-Process StartMenuExperienceHost -ErrorAction SilentlyContinue)
        dns = $(try { [bool][Net.Dns]::GetHostAddresses('www.microsoft.com') } catch { $false })
        https = $(try { [bool](Invoke-WebRequest 'https://www.microsoft.com' -UseBasicParsing -TimeoutSec 20).StatusCode } catch { $false })
        audio = (Get-Service Audiosrv).Status -eq 'Running'; printing = (Get-Service Spooler).StartType -ne 'Disabled'; firewall = (Get-Service mpssvc).Status -eq 'Running'
        updates = (Get-Service wuauserv).StartType -ne 'Disabled'
    }
}
