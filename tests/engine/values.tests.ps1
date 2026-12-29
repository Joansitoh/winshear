# Procedures that keep a list of values: power plans, network adapters, DirectX, icons next to the clock. Apply, verify, undo. Sandbox or test machine only, -As User.
. "$PSScriptRoot\..\guard.ps1"
Import-Module C:\repo\engine\winshear.psm1
$ctx = Get-WinshearContext; $fail = 0
function Act($id, $a) { [pscustomobject]@{ id = "test.$id"; level = 'safe'; restart = 'none'; actions = @([pscustomobject]$a) } }
function Check($name, $ok, $more) { "{0,-5} {1}  {2}" -f $(if ($ok) { 'ok' } else { $script:fail++; 'FAIL' }), $name, $more }
# A command run as the person that goes past its limit must not make its change later, when nobody is writing it down any more
$late = "$env:PUBLIC\winshear-late.txt"; $said = & (Get-Module winshear) { param($f, $s) try { Invoke-AsUser "Start-Sleep 6; [IO.File]::WriteAllText('$f', 'x')" $s 3; 'no error' } catch { $_.Exception.Message } } $late $ctx.UserSid
Start-Sleep 8; Check 'a command past its limit is stopped, not left to finish later' ($said -ne 'no error' -and -not (Test-Path $late)) $said; Remove-Item $late -ErrorAction SilentlyContinue
$said = & (Get-Module winshear) { $t = [Diagnostics.Stopwatch]::StartNew(); try { Invoke-AsUser 'exit 0' 'S-1-5-21-1-1-1-9999' 20 } catch { }; $t.Elapsed.TotalSeconds }; Check 'somebody who is not signed in is not waited for' ($said -lt 5) $said

$wake = @{ group = '238c9fa8-0aad-41ed-83f4-97be242c8f20'; setting = 'bd3b718a-0680-4d9d-8ab2-e1d2b4ac806d' }
function Plans { & (Get-Module winshear) { param($w) Get-PowerApi; @(foreach ($p in [Winshear.Power]::Plans()) { [Winshear.Power]::Read($p, $w.group, $w.setting) -join ',' }) -join ' ' } $wake }
$was = Plans; $e = Act 'power' @{ type = 'procedure'; name = 'power-setting'; args = [pscustomobject]($wake + @{ ac = 0; dc = 0 }) }
if (-not $was.Trim()) { "skip  power plans: this Windows does not have the setting" } else {
    if (($was -split ' ' | Select-Object -Unique) -eq '0,0') { & (Get-Module winshear) { param($w) foreach ($p in [Winshear.Power]::Plans()) { [Winshear.Power]::Write($p, $w.group, $w.setting, 1, 2) } } $wake; $was = Plans }
    $r = Invoke-WinshearApply $e; $on = Plans; Check 'power: every plan changes' ($r.Status -eq 'applied' -and -not ($on -split ' ' | Where-Object { $_ -ne '0,0' })) "$was -> $on $($r.Status) $($r.Errors)"
    # A plan made after it is not ours: undo leaves it
    $id = [guid]::NewGuid(); [void](powercfg /duplicatescheme SCHEME_CURRENT $id); $u = @(Invoke-WinshearUndo); $theirs = & (Get-Module winshear) { param($p, $w) [Winshear.Power]::Read($p, $w.group, $w.setting) -join ',' } $id $wake; [void](powercfg /delete $id)
    Check 'power: undone, and a plan made later stays' ($u.Status -eq 'restored' -and (Plans) -eq $was -and $theirs -eq '0,0') "$(Plans) / $theirs $($u.Status) $($u.Error)"
}

$dx = "Registry::HKEY_USERS\$($ctx.UserSid)\Software\Microsoft\DirectX\UserGpuPreferences"; function Dx { [string](Get-ItemProperty $dx -ErrorAction SilentlyContinue).DirectXUserGlobalSettings }
$e = Act 'directx' @{ type = 'procedure'; name = 'directx-setting'; args = [pscustomobject]@{ name = 'SwapEffectUpgradeEnable'; value = '1' } }
foreach ($c in @('', 'SwapEffectUpgradeEnable=1;'), @('AutoHDREnable=1;VRROptimizeEnable=0;', 'AutoHDREnable=1;VRROptimizeEnable=0;SwapEffectUpgradeEnable=1;'), @('SwapEffectUpgradeEnable=0;AutoHDREnable=1;', 'AutoHDREnable=1;SwapEffectUpgradeEnable=1;')) {
    if ($c[0]) { [void](New-Item $dx -Force); Set-ItemProperty $dx DirectXUserGlobalSettings $c[0] } else { Remove-Item $dx -Recurse -ErrorAction SilentlyContinue }
    $r = Invoke-WinshearApply $e; $on = Dx; $u = @(Invoke-WinshearUndo); $z = Dx
    Check "directx: '$($c[0])'" ($r.Status -eq 'applied' -and $on -eq $c[1] -and $u.Status -eq 'restored' -and (($z -split ';' | Sort-Object) -join ';') -eq (($c[0] -split ';' | Sort-Object) -join ';')) "$on -> $z $($r.Errors) $($u.Error)"
}

$tray = "Registry::HKEY_USERS\$($ctx.UserSid)\Control Panel\NotifyIconSettings"; function Tray { @(foreach ($n in 'ws-a', 'ws-b', 'ws-c', 'ws-new') { $k = Get-Item "$tray\$n" -ErrorAction SilentlyContinue; if ($k) { "$($k.GetValue('IsPromoted', 'none'))" } else { 'gone' } }) -join ' ' }
[void](New-Item "$tray\ws-a", "$tray\ws-b", "$tray\ws-c" -Force); Set-ItemProperty "$tray\ws-b" IsPromoted 0 -Type DWord; Set-ItemProperty "$tray\ws-c" IsPromoted 1 -Type DWord
$r = Invoke-WinshearApply (Act 'tray' @{ type = 'procedure'; name = 'tray-icons'; args = $null }); $on = Tray
Remove-Item "$tray\ws-b"; [void](New-Item "$tray\ws-new"); Set-ItemProperty "$tray\ws-new" IsPromoted 1 -Type DWord   # a program that left and one that came
$u = @(Invoke-WinshearUndo); Check 'tray icons: shown, undone, and what came or went is left' ($r.Status -eq 'applied' -and $on -eq '1 1 1 gone' -and $u.Status -eq 'restored' -and (Tray) -eq 'none gone 1 1') "$on -> $(Tray) $($r.Errors) $($u.Status) $($u.Error)"
[void](New-Item "$tray\ws-a" -Force); Remove-ItemProperty "$tray\ws-c" IsPromoted; $r = Invoke-WinshearApply (Act 'tray' @{ type = 'procedure'; name = 'tray-icons'; args = $null }); Set-ItemProperty "$tray\ws-a" IsPromoted 0 -Type DWord
$u = @(Invoke-WinshearUndo); Check 'tray icons: one hidden by hand later stays hidden' ($r.Status -eq 'applied' -and $u.Status -eq 'restored' -and (Tray) -eq '0 gone none 1') "$(Tray) $($r.Errors) $($u.Status) $($u.Error)"
Remove-Item "$tray\ws-*" -Recurse

# Whatever this machine's adapter offers with two values, as the ones of the catalogue are for real cards
$net = Get-NetAdapter | Where-Object Status -eq 'Up' | Get-NetAdapterAdvancedProperty | Where-Object { $_.RegistryKeyword -like '`**' -and @($_.ValidRegistryValues).Count -eq 2 -and $_.RegistryKeyword -notlike '*Vlan*' } | Select-Object -First 1
if (-not $net) { 'skip  network adapter: this machine has none with a switch' } else {
    $kw = $net.RegistryKeyword; $old = $net.RegistryValue[0]; $to = @($net.ValidRegistryValues -ne $old)[0]; function Net { (Get-NetAdapterAdvancedProperty -Name $net.Name -RegistryKeyword $kw).RegistryValue[0] }
    $r = Invoke-WinshearApply (Act 'net' @{ type = 'procedure'; name = 'network-adapter'; args = [pscustomobject]@{ keyword = $kw; value = $to } }); $on = Net; $up = (Get-NetAdapter -Name $net.Name).Status
    $u = @(Invoke-WinshearUndo); Check "network adapter: $kw" ($r.Status -eq 'applied' -and $on -eq $to -and $up -eq 'Up' -and $u.Status -eq 'restored' -and (Net) -eq $old -and (Get-NetAdapter -Name $net.Name).Status -eq 'Up') "$old -> $on ($up) -> $(Net) $($r.Status) $($r.Errors) $($u.Status) $($u.Error)"
}
"$fail failures"; exit $fail
