<#
The Disk page of the window: health, where the space goes, and the choice between those and the clean-ups (which are entries like any other).
Dot-sourced by window.ps1. ASCII on purpose, like it.
The scan runs in threads of its own; its tree stays in .NET objects and only the folder being looked at becomes rows.
#>
$tab = 'health'; $disks = $null; $disksAt = [DateTime]::MinValue; $disksError = ''; $checks = @{}; $drive = "$env:SystemDrive\"
$scan = $null; $scanState = 'none'; $scanPath = ''; $scanUsed = [long]1; $scanStopped = $false; $scanError = ''; $trail = @()   # none | starting | running | done | error
$maxRows = 200

function Get-DiskTab { if ($ui.Nav.SelectedItem.Id -eq 'area:disk') { $tab } else { 'clean' } }
function Show-DiskTab {
    # shows what the menu and the tabs say; -> which one
    $t = Get-DiskTab
    $ui.DiskTabs.Visibility = if ($ui.Nav.SelectedItem.Id -eq 'area:disk') { 'Visible' } else { 'Collapsed' }
    foreach ($x in @('HealthPane', 'health'), @('SpacePane', 'space'), @('List', 'clean'), @('SearchBox', 'clean')) { $ui[$x[0]].Visibility = if ($x[1] -eq $t) { 'Visible' } else { 'Collapsed' } }
    if ($t -eq 'health') {
        Show-Disks
        if (([DateTime]::Now - $disksAt).TotalMinutes -gt 5) { $script:disksAt = [DateTime]::Now; Start-Work 'disks' $null }
    } elseif ($t -eq 'space') { Show-Drives; Show-Space }
    $t
}
function Get-DiskText([string]$t) {
    if ($t -eq 'space') { Get-Text 'space.text' }
    elseif ($disksError) { Get-Text 'health.error' $disksError }
    elseif ($null -eq $disks) { Get-Text 'health.loading' }
    elseif (-not $disks.Count) { Get-Text 'health.none' }
    else { Get-Text $(if ($pc.Elevated) { 'health.text' } else { 'health.user' }) }
}
function Send-Live($element) {
    # tells a screen reader that the text changed; Windows 10 before 1809 cannot
    try { [Windows.Automation.Peers.UIElementAutomationPeer]::CreatePeerForElement($element).RaiseAutomationEvent('LiveRegionChanged') } catch { }
}

# ---------- health ----------

function Get-DriveName($v) { if ($v.Label) { "$($v.Letter):  $($v.Label)" } elseif ($v.System) { "$($v.Letter):  Windows" } else { "$($v.Letter):" } }
function Set-DiskLook($row) {
    # what a check found, and what a screen reader says
    foreach ($v in $row.Parts) {
        $c = [string]$checks[$v.Id]
        $v.Breaks = if (-not $c) { '' } elseif ($c -like 'failed*') { Get-Text 'check.failed' ($c -replace '^failed:? ?') } else { Get-Text "check.$c" "$($v.Id):" }
        $v.Changed()
    }
    $row.About = @($row.Title, $row.Desc, $row.StateText, $row.Breaks, @($row.Lines | ForEach-Object { "$($_.Title): $($_.Desc)" }), @($row.Parts | ForEach-Object { $_.Title, $_.Desc, $_.StateText, $_.Breaks }) | ForEach-Object { $_ } | Where-Object { $_ } | ForEach-Object { $_.TrimEnd('.') }) -join '. '
    $row.Changed()
}
function Show-Disks {
    $looks = @{ good = 'good', 0xE73E; watch = 'warn', 0xE7BA; bad = 'bad', 0xE7BA }
    $rows = @(foreach ($d in $disks) {
        $l = $looks[$d.Verdict]
        $kind = if ($d.Media -in 'SSD', 'HDD') { $d.Media.ToLower() } else { 'other' }
        $facts = @(
            , @('disk.temp', $(if ($d.Temperature) { "$($d.Temperature) $([char]0xB0)C" }))
            , @('disk.wear', $(if ($null -ne $d.Wear) { '{0:p0}' -f ($d.Wear / 100) } elseif ($kind -eq 'hdd') { Get-Text 'disk.wear.hdd' }))
            , @('disk.hours', $(if ($d.Hours) { '{0:n0}' -f $d.Hours }))
        )
        $row = New-Row @{
            Title = $d.Name; Desc = @((Get-Text "disk.$kind"), $(if ($d.Bus -and $d.Bus -ne 'Unknown') { $d.Bus }), (Get-Size $d.Size) | Where-Object { $_ }) -join " $([char]0xB7) "
            StateText = Get-Text "disk.$($d.Verdict)"; Tone = $l[0]; Icon = [string][char]$l[1]
            Breaks = @(Get-DiskReason $d; if (-not $d.Volumes) { Get-Text 'vol.none' }) -join "`n"
        }
        $row.Lines = @($facts | ForEach-Object { $mute = -not $_[1] -or $_[1] -eq (Get-Text 'disk.wear.hdd'); New-Row @{ Title = Get-Text $_[0]; Desc = $(if ($_[1]) { $_[1] } else { Get-Text $(if ($pc.Elevated) { 'disk.mute' } else { 'st.unknown' }) }); Tone = $(if ($mute) { 'dim' } else { '' }) } })
        $row.Parts = @($d.Volumes | Where-Object { $_ } | ForEach-Object {
            New-Row @{ Id = $_.Letter; Title = Get-DriveName $_; Desc = Get-Text 'vol.text' (Get-Size ($_.Size - $_.Free)) (Get-Size $_.Free) (Get-Size $_.Size); Part = 1 - $_.Free / $_.Size
                Tone = $(if ($_.Full) { 'warn' } else { '' }); StateText = $(if ($_.Full) { Get-Text 'vol.full' } else { '' }) } })
        Set-DiskLook $row; $row
    })
    Set-Rows $ui.DiskList $rows
}
function Set-Check([string]$letter, [string]$result) {
    $checks[$letter] = $result
    foreach ($r in $ui.DiskList.ItemsSource) { if (@($r.Parts | Where-Object { $_.Id -eq $letter })) { Set-DiskLook $r } }
}
function Start-Check($d) {
    $title = Get-Text 'check.title' "$($d.Id):"
    if ($checks[$d.Id] -eq 'now') { return }
    if ($readOnly) { [void](Show-Dialog $title @((Get-Text 'check.tip'), (Get-Text 'notice.readonly')) (Get-Text 'ok')) }
    elseif (-not $pc.Elevated) { if (Show-Dialog $title @((Get-Text 'check.tip'), (Get-Text 'notice.user')) (Get-Text 'elevate') (Get-Text 'cancel')) { Restart-Elevated } }
    else { Set-Check $d.Id 'now'; Start-Work 'check' $d.Id }
}
function Complete-Check($m) {
    Set-Check $m.letter $m.result; $script:disksAt = [DateTime]::MinValue
    # it takes minutes: the person may be on another page by now
    $r = $ui.DiskList.ItemsSource | ForEach-Object { $_.Parts } | Where-Object { $_.Id -eq $m.letter }
    if (-not $running -and $r) { [void](Show-Dialog (Get-Text 'check.title' "$($m.letter):") @($r.Breaks) (Get-Text 'ok')) }
}

# ---------- where the space goes ----------

function Show-Drives {
    foreach ($r in $ui.Drives.ItemsSource) { if ($r.Checked) { $script:drive = $r.Id } }
    $rows = @(foreach ($d in [IO.DriveInfo]::GetDrives()) {
        if ($d.DriveType -notin 'Fixed', 'Removable') { continue }
        try { if ($d.IsReady -and $d.TotalSize) { $t = Get-Text 'drive' (Get-Size $d.TotalFreeSpace) (Get-Size $d.TotalSize); New-Row @{ Id = $d.Name; Title = $d.Name.TrimEnd('\'); Desc = $t; About = "$($d.Name.TrimEnd('\')) $t"; Checked = $d.Name -eq $drive; Space = $d.TotalSize - $d.TotalFreeSpace } } } catch { }
    })
    if ($rows -and -not @($rows | Where-Object { $_.Checked })) { $rows[0].Checked = $true }
    $ui.Drives.ItemsSource = [WinshearUi.Row[]]$rows
}
function Start-Scan {
    $d = @($ui.Drives.ItemsSource | Where-Object { $_.Checked })[0]; if (-not $d) { return }
    # lets go of the last tree, which can be big
    $script:scan = $null; $script:trail = @(); $ui.SpaceList.ItemsSource = $null; $ui.Crumbs.ItemsSource = $null
    $script:scanPath = $d.Id; $script:scanUsed = [Math]::Max([long]1, $d.Space); $script:scanStopped = $false; $script:scanState = 'starting'
    $ui.ViewFolders.IsChecked = $true
    [Runtime.GCSettings]::LatencyMode = 'SustainedLowLatency'   # a folder is an object: full collections would stop the window
    Start-Work 'space' $d.Id; Show-Space
}
function Stop-Scan { $script:scanStopped = $true; if ($scan) { $scan.Stop() }; Show-Progress }
function Show-Progress {
    $ui.SpaceBar.Maximum = $scanUsed; $ui.SpaceBar.Value = if ($scan) { [Math]::Min($scan.Bytes, $scanUsed * 0.99) } else { 0 }
    $ui.SpaceText.Text = if ($scanStopped) { Get-Text 'space.adding' } elseif (-not $scan) { Get-Text 'space.start' } else { Get-Text 'space.now' $scan.Files (Get-Size $scan.Bytes) }
}
function Update-Scan {
    # from the timer
    if ($scanState -ne 'running') { return }
    if ($scan.Done) {
        [Runtime.GCSettings]::LatencyMode = 'Interactive'
        $script:scanState = if ($scan.Error) { 'error' } else { 'done' }; $script:scanError = if ($scan.Error) { Get-Reason $scan.Error }
        if ($scanState -eq 'done') { $script:trail = @($scan.Root) }
        Show-Space; Send-Live $ui.SpaceText
    } elseif ($ticks % 4 -eq 0) { Show-Progress }
}

function Get-Files([long]$n) { Get-Text $(if ($n -eq 1) { 'files.one' } else { 'files.many' }) $n }
function New-SpaceRow([string]$title, [string]$desc, [long]$size, [double]$part, [int]$icon, [hashtable]$more) {
    $r = New-Row (@{ Title = $title; Desc = $desc; StateText = Get-Size $size; Part = $part; Icon = [string][char]$icon } + $more)
    $r.About = @($title, $r.StateText, $(if ($part -ge 0) { Get-Text 'part' $part }), $desc, $r.LevelText | Where-Object { $_ }) -join '. '
    $r
}
function Get-FolderRows($f) {
    $own = $f.Size; $n = $f.Files; $whole = [Math]::Max([long]1, $f.Size)
    foreach ($k in $f.Folders) { $own -= $k.Size; $n -= $k.Files }
    $loose = if ($n) { New-SpaceRow (Get-Text 'files.here') (Get-Files $n) $own ($own / $whole) 0xE8A5 @{ Id = $f.Path } }
    $left = $f.Size - $own; $i = 0
    foreach ($k in $f.Folders) {
        if ($i -ge $maxRows) { break }
        if ($loose -and $own -ge $k.Size) { $loose; $loose = $null }
        if ($k.Denied) { $r = New-SpaceRow $k.Name (Get-Text 'folder.denied') 0 -1 0xE72E @{ Id = $k.Path }; $r.StateText = [string][char]0x2014; $r.About = "$($k.Name). $($r.Desc)"; $r }
        else { New-SpaceRow $k.Name (Get-Files $k.Files) $k.Size ($k.Size / $whole) 0xE8B7 @{ Id = $k.Path; Data = $k; CanTick = $k.Files -gt 0 -or $k.Folders.Length -gt 0 } }
        $left -= $k.Size; $i++
    }
    if ($loose) { $loose }
    if ($i -lt $f.Folders.Length) { $more = $f.Folders.Length - $i; New-SpaceRow (Get-Text "folders.rest.$(if ($more -eq 1) { 'one' } else { 'many' })" $more) (Get-Text 'folders.rest.note') $left ($left / $whole) 0xE712 @{} }
}
function Show-Space([switch]$Move, $From) {
    # -Move: the person went to another folder; From is the one they came out of
    $busy = $scanState -in 'starting', 'running'; $done = $scanState -eq 'done'; $files = [bool]$ui.ViewFiles.IsChecked
    foreach ($x in @('SpaceBar', $busy), @('SpaceViews', $done), @('Crumbs', ($done -and -not $files -and $trail.Count -gt 1)), @('SpaceList', $done)) { $ui[$x[0]].Visibility = if ($x[1]) { 'Visible' } else { 'Collapsed' } }
    $ui.ScanGo.Content = Get-Text $(if ($busy) { 'space.stop' } elseif ($done) { 'space.again' } else { 'space.scan' })
    if ($busy) { Show-Progress; return }
    if ($scanState -eq 'error') { $ui.SpaceText.Text = Get-Text 'space.error' $scanError; return }
    if (-not $done) { $ui.SpaceText.Text = Get-Text 'space.before'; return }
    $ui.SpaceText.Text = @((Get-Text 'space.done' $scanPath.TrimEnd('\') $scan.Files (Get-Size $scan.Bytes)), $(if ($scanStopped) { Get-Text 'space.stopped' }), $(if ($scan.Denied) { Get-Text "space.denied.$(if ($scan.Denied -eq 1) { 'one' } else { 'many' })" $scan.Denied }) | Where-Object { $_ }) -join ' '
    if ($files) {
        $rows = @(foreach ($b in $scan.Biggest) { New-SpaceRow ([IO.Path]::GetFileName($b.Path)) ($b.Path.Substring(0, [Math]::Max(3, $b.Path.LastIndexOf('\')))) $b.Size -1 0xE8A5 @{ Id = $b.Path; Level = 'file'; LevelText = $b.Changed.ToString('d') } })
        foreach ($r in $rows) { $r.About = "$($r.Title). $($r.StateText). $($r.Desc). $(Get-Text 'changed' $r.LevelText)" }
    } else {
        $i = 0
        $ui.Crumbs.ItemsSource = [WinshearUi.Row[]]@(foreach ($f in $trail) { New-Row @{ Title = $f.Name; Header = $(if ($i) { '' } else { 'first' }); Tone = $(if ($i -eq $trail.Count - 1) { 'here' } else { '' }); Data = $i }; $i++ })
        $rows = @(Get-FolderRows $trail[-1])
        if (-not $rows) { $ui.SpaceText.Text += " $(Get-Text 'folder.empty')" }
    }
    Set-Rows $ui.SpaceList $rows
    if ($From) { $at = [Array]::IndexOf([string[]]@($rows | ForEach-Object { $_.Id }), [string]$From.Path); if ($at -ge 0) { $ui.SpaceList.SelectedIndex = $at; $ui.SpaceList.ScrollIntoView($rows[$at]) } }
    if ($Move -and [Windows.Input.InputManager]::Current.MostRecentInputDevice -is [Windows.Input.KeyboardDevice]) {
        $ui.SpaceList.UpdateLayout(); $c = $ui.SpaceList.ItemContainerGenerator.ContainerFromIndex($ui.SpaceList.SelectedIndex); if ($c) { [void]$c.Focus() }
    }
}
function Enter-Folder($d) { if ($d.CanTick) { $script:trail += $d.Data; Show-Space -Move } }
function Exit-Folder([int]$to) {
    if ($to -lt 0 -or $to -ge $trail.Count - 1) { return }
    $was = $trail[$to + 1]; $script:trail = @($trail[0..$to]); Show-Space -Move -From $was
}
function Open-Explorer($d) {
    # A file is only pointed at, never opened.
    $there = if ($d.Level -eq 'file') { [IO.File]::Exists($d.Id) } else { [IO.Directory]::Exists($d.Id) }
    if (-not $there) { [void](Show-Dialog (Get-Text 'explorer') @((Get-Text 'explorer.no')) (Get-Text 'ok')); return }
    Start-Process "$env:SystemRoot\explorer.exe" -ArgumentList $(if ($d.Level -eq 'file') { "/select,`"$($d.Id)`"" } elseif ($d.Id.EndsWith('\')) { $d.Id } else { "`"$($d.Id)`"" })
}

# ---------- capture: made-up disks and folders, so nobody's names end up in a picture ----------

function New-FakeFolder([string]$path, [double]$gb, [long]$files, $kids = @()) {
    $f = New-Object Winshear.Folder; $f.Path = $path; $f.Name = if ($path.Length -le 3) { $path } else { Split-Path $path -Leaf }; $f.Size = [long]($gb * 1GB); $f.Files = $files
    $f.Folders = [Winshear.Folder[]]@($kids | Sort-Object Size -Descending); $f
}
function Set-FakeDisks {
    $v = { param($l, $n, $size, $free, $sys) [pscustomobject]@{ Letter = $l; Label = $n; Format = 'NTFS'; Size = [long]$size; Free = [long]$free; Healthy = $true; Full = $free -lt $size * 0.1; System = [bool]$sys } }
    $script:disksAt = [DateTime]::Now; $script:checks = @{ D = 'none'; E = 'now'; F = 'found' }
    $script:disks = @(
        [pscustomobject]@{ Number = 0; Name = 'NVMe SSD 1TB'; Media = 'SSD'; Bus = 'NVMe'; Size = 1000204886016; Verdict = 'watch'; Reasons = @('full'); Wear = 12; Temperature = 41; Hours = 8630; Trim = $true
            Volumes = @((& $v 'C' '' 930GB 61GB $true)) }
        [pscustomobject]@{ Number = 1; Name = 'SATA HDD 2TB'; Media = 'HDD'; Bus = 'SATA'; Size = 2000398934016; Verdict = 'good'; Reasons = @(); Wear = $null; Temperature = 34; Hours = $null; Trim = $null
            Volumes = @((& $v 'D' (Get-Text 'view.folders') 1400GB 640GB), (& $v 'E' '' 460GB 390GB)) }
        [pscustomobject]@{ Number = 2; Name = 'USB SSD 500GB'; Media = 'SSD'; Bus = 'USB'; Size = 500107862016; Verdict = 'bad'; Reasons = @('health', 'wear', 'hot'); Wear = 97; Temperature = 73; Hours = 41200; Trim = $true
            Volumes = @((& $v 'F' '' 465GB 210GB)) }
    )
}
function Set-FakeScan {
    $games = @(1..230 | ForEach-Object { New-FakeFolder "C:\Games\Game $_" (40 / $_) (9000 / $_) })
    $denied = New-FakeFolder 'C:\System Volume Information' 0 0; $denied.Denied = $true
    $gb = ($games | Measure-Object Size -Sum).Sum / 1GB; $n = ($games | Measure-Object Files -Sum).Sum
    $root = @((New-FakeFolder 'C:\Games' ($gb + 3) ($n + 12) $games), (New-FakeFolder 'C:\Windows' 31 214000), (New-FakeFolder 'C:\Program Files' 58 96400), (New-FakeFolder 'C:\Program Files (x86)' 22 41200), (New-FakeFolder 'C:\ProgramData' 9.4 18300), (New-FakeFolder 'C:\Users' 143 1204000), (New-FakeFolder 'C:\Drivers' 0.3 1), $denied)
    $all = New-FakeFolder 'C:\' (($root | Measure-Object Size -Sum).Sum / 1GB + 19) (($root | Measure-Object Files -Sum).Sum + 9) $root
    $i = 0
    $big = @(foreach ($x in @('C:\hiberfil.sys', 12.7), @('C:\Games\Game 1\data\world.pak', 11.2), @('C:\Games\Game 2\content.bin', 8.4), @('C:\pagefile.sys', 6.1), @('C:\Users\Public\Videos\Example.mp4', 4.9), @('C:\Games\Game 3\textures.pak', 3.3), @('C:\Users\Public\Backup.zip', 1.2), @('C:\Program Files\Example\setup.cab', 0.7)) {
        $b = New-Object Winshear.BigFile; $b.Path = $x[0]; $b.Size = [long]($x[1] * 1GB); $b.Changed = ([DateTime]'2026-12-20').AddDays(-23 * $i++); $b })
    $script:scan = [pscustomobject]@{ Done = $true; Error = ''; Root = $all; Files = $all.Files; Bytes = $all.Size; Denied = 1; Biggest = $big }
    $script:scanPath = 'C:\'; $script:scanState = 'done'; $script:scanStopped = $false; $script:trail = @($all)
}
function Set-DiskTab([string]$to) { foreach ($b in $ui.DiskTabs.Children) { $b.IsChecked = $b.Tag -eq $to }; $script:tab = $to; Select-Menu 'area:disk'; Show-Selected }
function Find-Button($in, [string]$tag) {
    if ($in -is [Windows.Controls.Button] -and $in.Tag -eq $tag) { return $in }
    for ($i = 0; $i -lt [Windows.Media.VisualTreeHelper]::GetChildrenCount($in); $i++) { $b = Find-Button ([Windows.Media.VisualTreeHelper]::GetChild($in, $i)) $tag; if ($b) { return $b } }
}
function Send-Key($to, [string]$key) {
    $e = New-Object Windows.Input.KeyEventArgs ([Windows.Input.Keyboard]::PrimaryDevice), ([Windows.PresentationSource]::FromVisual($window)), 0, $key; $e.RoutedEvent = [Windows.Input.Keyboard]::PreviewKeyDownEvent; $to.RaiseEvent($e)
}
function Test-Space {
    # a real scan of our own folder, through the same path as the button
    Set-DiskTab 'space'
    if (-not @($ui.Drives.ItemsSource | Where-Object { $_.Checked })) { throw 'No drive is chosen to scan' }
    $script:scanPath = $PSScriptRoot; $script:scanState = 'starting'; Start-Work 'space' $PSScriptRoot
    Wait-Ui { $scanState -notin 'starting', 'running' } 20
    $real = @(Get-ChildItem $PSScriptRoot -File)
    if ($scanState -ne 'done' -or $scan.Files -ne $real.Count -or $scan.Bytes -ne ($real | Measure-Object Length -Sum).Sum) { throw "The scan says $scanState, $($scan.Files) files, $($scan.Bytes) bytes" }
    Set-FakeScan; Show-Space
    $r = @($ui.SpaceList.ItemsSource); if ($r.Count -ne 9 -or $r[0].Id -ne 'C:\Games' -or @($r | Where-Object { $_.StateText -eq [string][char]0x2014 }).Count -ne 1) { throw 'The folders of the drive are not listed right' }
    $ui.SpaceList.UpdateLayout(); $row = $ui.SpaceList.ItemContainerGenerator.ContainerFromIndex(0)
    (Find-Button $row 'enter').RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent))); $r = @($ui.SpaceList.ItemsSource)
    if ($r.Count -ne $maxRows + 2 -or $r[-1].Id -or @($r | Where-Object { $_.Title -eq (Get-Text 'files.here') }).Count -ne 1) { throw "A big folder gives $($r.Count) rows" }
    Send-Key $ui.SpaceList 'Back'; if ($ui.SpaceList.SelectedItem.Id -ne 'C:\Games' -or $trail.Count -ne 1) { throw 'Going back does not land on the folder just left' }
    $ui.SpaceList.UpdateLayout(); Send-Key $ui.SpaceList.ItemContainerGenerator.ContainerFromIndex(0) 'Return'; if ($trail.Count -ne 2) { throw 'Enter does not open a folder' }; Exit-Folder 0
    Set-FakeDisks; Show-Disks; Complete-Check ([pscustomobject]@{ letter = 'D'; result = 'failed: x' }); if ($ui.DiskList.Items[1].Parts[0].Breaks -ne (Get-Text 'check.failed' 'x')) { throw 'What looking for errors found is not shown' }
    Start-Check (New-Row @{ Id = 'C' }); if ($readOnly -and $checks['C']) { throw 'A read-only session looked for errors' }
}
function Save-DiskTour([string]$tag) {
    Test-Space; Set-FakeDisks; Set-FakeScan
    $was = $pc.Elevated; $pc.Elevated = $true
    Set-DiskTab 'health'; Save-Picture "$tag-14-disk-health"
    $pc.Elevated = $was
    foreach ($d in $disks) { $d.Temperature = $d.Wear = $d.Hours = $null; if ($d.Number -eq 2) { $d.Reasons = @('health') } }; Show-List; $ui.DiskList.ScrollIntoView($ui.DiskList.Items[2]); Save-Picture "$tag-15-disk-health-user"
    Set-DiskTab 'space'; Save-Picture "$tag-16-disk-space"
    Enter-Folder $ui.SpaceList.Items[0]; Save-Picture "$tag-17-disk-folder"
    $ui.ViewFiles.IsChecked = $true; Show-Space; Save-Picture "$tag-18-disk-files"; $ui.ViewFolders.IsChecked = $true
    $script:scan = [pscustomobject]@{ Done = $false; Files = 1204318; Bytes = 214GB }; $script:scanUsed = [long]640GB; $script:scanState = 'running'; Show-Space; Save-Picture "$tag-19-disk-scanning"
    $script:scan = $null; $script:scanState = 'none'; Show-Space; Save-Picture "$tag-20-disk-before"
    Set-DiskTab 'clean'; Save-Picture "$tag-21-disk-clean"; Set-DiskTab 'health'
}
function Measure-Scan {
    # A real scan of the Windows drive with the page open: how long the window ever goes without answering. Prints numbers, never names.
    Set-DiskTab 'space'; $script:gap = 0.0; $script:last = [Diagnostics.Stopwatch]::StartNew()
    $f = New-Object Windows.Threading.DispatcherFrame; $all = [Diagnostics.Stopwatch]::StartNew(); $script:gaps = @{}; $script:phase = 'start'
    $t = New-Object Windows.Threading.DispatcherTimer ([Windows.Threading.DispatcherPriority]::Input); $t.Interval = [TimeSpan]::FromMilliseconds(10); $script:steps = 0
    $t.add_Tick({
        if ($phase -eq 'start' -and $scanState -eq 'running') { $script:phase = 'scan' }
        $g = $last.Elapsed.TotalMilliseconds; $last.Restart(); if ($g -gt $gaps[$phase]) { $gaps[$phase] = $g }
        if ($all.Elapsed.TotalSeconds -gt 50 -and $scanState -eq 'running' -and -not $scanStopped) { Stop-Scan }
        if ($scanState -in 'done', 'error') {
            if ($phase -eq 'scan') { $script:scanTook = $all.Elapsed.TotalSeconds }
            $script:phase = 'browse'; $script:steps++
            # into the largest folder each time, then the files
            $next = @($ui.SpaceList.ItemsSource | Where-Object { $_.CanTick })[0]
            if ($steps -lt 8 -and $next) { Enter-Folder $next } elseif ($steps -eq 8) { $ui.ViewFiles.IsChecked = $true; Show-Space } elseif ($steps -gt 12) { $f.Continue = $false }
        }
    })
    $t.Start(); Start-Scan; [Windows.Threading.Dispatcher]::PushFrame($f); $t.Stop()
    "scan: $scanState$(if ($scanStopped) { ' (stopped at 50 s)' }), $($scan.Files) files, $(Get-Size $scan.Bytes), $($scan.Denied) without permission, $([int]$scanTook) s; longest wait: $([int]$gaps['start']) ms starting, $([int]$gaps['scan']) ms scanning, $([int]$gaps['browse']) ms going into folders; memory $([int]((Get-Process -Id $PID).WorkingSet64 / 1MB)) MB"
}
