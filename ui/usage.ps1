<#
The page that says what uses memory and processor, and what starts with Windows. It only looks. Dot-sourced by window.ps1. ASCII on purpose, like it.
#>
$useTab = 'memory'; $usage = $null; $usageState = 'none'; $usageError = ''   # none | now | done | error

function Start-Usage { if ($usageState -ne 'now') { $script:usageState = 'now'; Start-Work 'usage' $null; Show-Usage } }
function Get-Lasted([double]$s) { if ($s -ge 5400) { Get-Text 'use.hours' ($s / 3600) } elseif ($s -ge 90) { Get-Text 'use.minutes' ($s / 60) } else { Get-Text 'use.seconds' $s } }
function New-UseRow($i, [string]$state, [double]$part, [string]$more) {
    $name = if ($i.Exe -eq 'svchost.exe') { Get-Text 'use.services' } else { $i.Name }
    $desc = @((Get-Text $(if ($i.Windows) { 'use.windows' } else { 'use.program' })), $(if ($i.Exe -eq 'svchost.exe') { Get-Text 'use.services.n' $i.Services }), $more | Where-Object { $_ }) -join " $([char]0xB7) "
    New-Row @{ Title = $name; Desc = $desc; StateText = $state; Part = $part; Icon = [string][char]$(if ($i.Windows) { 0xE770 } else { 0xECAA }); About = "$name. $state. $desc" }
}
function Show-Usage {
    $games = $ui.Nav.SelectedItem.Id -eq 'games'; if ($games) { $script:useTab = 'games' } elseif ($useTab -eq 'games') { $script:useTab = 'memory' }
    $ui.HeadUse.Text = $ui.Nav.SelectedItem.Title; $ui.UseTabs.Visibility = if ($games) { 'Collapsed' } else { 'Visible' }
    [Windows.Automation.AutomationProperties]::SetName($ui.UseList, $ui.HeadUse.Text)
    foreach ($b in $ui.UseTabs.Children) { $b.IsChecked = $b.Tag -eq $useTab }
    if ($usageState -eq 'none') { Start-Usage; return }
    $ui.UseGo.Content = Get-Text $(switch ($useTab) { 'startup' { 'use.settings' } 'games' { 'games.go' } default { 'use.again' } }); $ui.UseGo.IsEnabled = $useTab -in 'startup', 'games' -or $usageState -ne 'now'
    if ($usageState -eq 'error') { $ui.UseText.Text = Get-Text 'use.error' $usageError; $ui.UseList.ItemsSource = $null; return }
    if ($usageState -eq 'now') { $ui.UseText.Text = Get-Text 'use.now'; if (-not $usage) { $ui.UseList.ItemsSource = $null; return } }
    $rows = switch ($useTab) {
        'memory' {
            foreach ($i in $usage.Items | Where-Object { $_.Memory -ge 5MB } | Sort-Object Memory -Descending | Select-Object -First 60) {
                New-UseRow $i (Get-Size $i.Memory) ($i.Memory / $usage.InUse) $(if ($i.Web -ge 5MB) { Get-Text 'use.web' (Get-Size $i.Web) } elseif ($i.Processes -gt 1 -and $i.Exe -ne 'svchost.exe') { Get-Text 'use.processes' $i.Processes })
            }
        }
        'cpu' { foreach ($i in $usage.Items | Where-Object { $_.Cpu -ge 0.05 -or $_.CpuSeconds -ge 30 } | Sort-Object Cpu, CpuSeconds -Descending | Select-Object -First 60) { New-UseRow $i ('{0:n1} %' -f $i.Cpu) ($i.Cpu / 100) (Get-Text 'use.total' (Get-Lasted $i.CpuSeconds)) } }
        'games' {
            foreach ($i in $usage.Games) {
                $icon = switch ($i.State) { 'warn' { 0xE7BA } 'info' { 0xE946 } default { 0xE73E } }
                $of = @($i.Of); $r = New-Row @{ Title = Get-Text "games.$($i.Id)" @of; Desc = Get-Text "games.$($i.Id).$($i.State)" @of; StateText = Get-Text "games.$($i.State)"; Part = -1; Level = 'tip'; Tone = $(if ($i.State -eq 'info') { '' } else { $i.State }); Icon = [string][char]$icon }
                $r.About = "$($r.Title). $($r.StateText). $($r.Desc)"; $r
            }
        }
        'startup' {
            foreach ($i in $usage.Startup) {
                $r = New-Row @{ Title = $i.Name; Desc = Get-Text $(if ($i.Windows) { 'use.windows' } else { 'use.program' }); StateText = Get-Text $(if ($i.On) { 'use.on' } else { 'use.off' }); Part = -1; Icon = [string][char]$(if ($i.On) { 0xE768 } else { 0xE769 }) }
                $r.About = "$($r.Title). $($r.StateText). $($r.Desc)"; $r
            }
        }
    }
    if ($usageState -ne 'now') {
        $ui.UseText.Text = switch ($useTab) {
            'memory' { @((Get-Text 'use.memory.text' (Get-Size $usage.InUse) (Get-Size $usage.Total) (Get-Size $usage.Programs) (Get-Size $usage.Windows)), $(if ($usage.Compressed -ge 100MB) { Get-Text 'use.squeezed' (Get-Size $usage.Compressed) }), (Get-Text 'use.rest') | Where-Object { $_ }) -join ' ' }
            'cpu' { Get-Text 'use.cpu.text' $usage.Seconds }
            'games' { Get-Text 'games.text' }
            'startup' { Get-Text 'use.startup.text' @($usage.Startup | Where-Object On).Count @($usage.Startup).Count }
        }
    }
    Set-Rows $ui.UseList $rows
}

# ---------- capture: made-up programs, so nobody's end up in a picture ----------

function Set-FakeUsage {
    $p = { param($n, $exe, $win, $mb, $web, $cpu, $s, $k, $svc) [pscustomobject]@{ Name = $n; Exe = $exe; Windows = [bool]$win; Memory = [long]($mb * 1MB); Web = [long]($web * 1MB); Cpu = [double]$cpu; CpuSeconds = [double]$s; Processes = $k; Services = $svc } }
    $script:usage = [pscustomobject]@{ Total = [long]16GB; InUse = [long]9.4GB; Compressed = [long]610MB; Seconds = 6; Programs = [long]3630MB; Windows = [long]1040MB
        Items = @((& $p 'Browser' 'browser.exe' 0 1630 0 2.1 1940 26 0), (& $p 'Chat' 'chat.exe' 0 890 0 0.8 610 7 0), (& $p 'Music player' 'music.exe' 0 520 310 0.4 320 6 0), (& $p 'svchost' 'svchost.exe' 1 380 0 1.0 961 91 97), (& $p 'Microsoft Defender Antimalware Service' 'MsMpEng.exe' 1 315 0 3.6 2178 1 1)
            (& $p 'Game launcher' 'launcher.exe' 0 290 190 0.1 45 8 0), (& $p 'Mail' 'mail.exe' 0 210 160 0 12 4 0), (& $p 'Windows Explorer' 'explorer.exe' 1 102 0 0.1 279 1 0), (& $p 'Printer assistant' 'printer.exe' 0 64 0 0 4 2 1), (& $p 'Desktop Window Manager' 'dwm.exe' 1 56 0 1.9 671 1 0))
        Startup = @(@('Browser', 1, 0), @('Chat', 1, 0), @('Game launcher', 1, 0), @('Printer assistant', 1, 0), @('Windows Security notification icon', 1, 1), @('Mail', 0, 0), @('Music player', 0, 0) | ForEach-Object { [pscustomobject]@{ Name = $_[0]; Id = $_[0]; On = [bool]$_[1]; Windows = [bool]$_[2] } }) }
    $script:usage | Add-Member Games @(@('screen', 'warn', 2560, 1440, 60, 165), @('speed', 'warn', 2133, 3200), @('windowed', 'info'), @('integrity', 'info'), @('sticks', 'good', 2), @('plan', 'good'), @('mode', 'good'), @('record', 'good') | ForEach-Object { [pscustomobject]@{ Id = $_[0]; State = $_[1]; Of = @($_ | Select-Object -Skip 2) } })
    $script:usageState = 'done'
}
function Test-Usage {
    # the real thing, through the same path as the menu
    $script:usage = $null; $script:usageState = 'none'; $script:useTab = 'memory'; Select-Menu 'use'; Show-Selected
    Wait-Ui { $usageState -in 'done', 'error' } 40
    if ($usageState -ne 'done') { throw "Measuring failed: $usageError" }
    $r = @($ui.UseList.ItemsSource); $sum = ($usage.Items | Measure-Object Memory -Sum).Sum; $cpu = ($usage.Items | Measure-Object Cpu -Sum).Sum
    if ($r.Count -lt 5 -or $sum -gt $usage.InUse -or $cpu -gt 101 -or $usage.InUse -gt $usage.Total -or -not @($usage.Items | Where-Object { $_.Exe -eq 'svchost.exe' -and $_.Windows -and $_.Services -gt 20 })) { throw "The figures do not add up: $($r.Count) rows, $sum of $($usage.InUse), $cpu %" }
    Select-Menu 'games'; Show-Selected; $g = @($ui.UseList.ItemsSource); if ($g.Count -lt 5 -or @($g | Where-Object { $_.Title -match '\{\d' -or $_.Desc -match '\{\d' -or -not $_.Desc }).Count) { throw "The games page: $(@($g.Title) -join ', ')" }
    "usage: $($r.Count) rows, $(Get-Size $sum) of $(Get-Size $usage.InUse), $([Math]::Round($cpu, 1)) %, $($usage.Startup.Count) that start with Windows"
}
function Save-UseTour([string]$tag) {
    Set-FakeUsage; Select-Menu 'use'
    foreach ($t in 'memory', 'cpu', 'startup') { $script:useTab = $t; Show-Selected; Save-Picture "$tag-22-use-$t" }
    $script:usage = $null; $script:usageState = 'now'; $script:useTab = 'memory'; $ui.UseList.ItemsSource = $null; Show-Selected; Save-Picture "$tag-22-use-now"; Set-FakeUsage
    Select-Menu 'games'; Show-Selected; Save-Picture "$tag-23-games"
}
