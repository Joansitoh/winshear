<#
The Disk page of the window: health, where the space goes, and the choice between those and the clean-ups (which are entries like any other).
Dot-sourced by window.ps1. ASCII on purpose, like it.
Nothing here deletes: what the person ticks and confirms goes to the recycle bin of Windows, with that person's rights.
The scan runs in threads of its own; its tree stays in .NET objects and only the folder being looked at becomes rows.
#>
$tab = 'health'; $disks = $null; $disksAt = [DateTime]::MinValue; $disksError = ''; $checks = @{}; $drive = "$env:SystemDrive\"
$scan = $null; $scanState = 'none'; $scanPath = ''; $scanUsed = [long]1; $scanStopped = $false; $scanError = ''; $trail = @()   # none | starting | running | done | error
$maxRows = 200; $left = $null; $twins = $null; $twinsText = ''   # what can go and what is repeated, once asked for
$press = $null; $pressState = ''; $pressPath = ''; $pressWas = [long]0; $pressFailed = 0; $binning = $false   # '' | looking | starting | working | measuring

function Get-DiskTab { if ($ui.Nav.SelectedItem.Id -eq 'area:disk') { $tab } else { 'clean' } }
function Test-Picking { (Get-DiskTab) -eq 'space' -and $scanState -eq 'done' -and ($ui.ViewLeft.IsChecked -or $ui.ViewTwins.IsChecked) }
function Show-DiskTab {
    # shows what the menu and the tabs say; -> which one
    $t = Get-DiskTab
    $ui.DiskTabs.Visibility = if ($ui.Nav.SelectedItem.Id -eq 'area:disk') { 'Visible' } else { 'Collapsed' }
    foreach ($x in @('HealthPane', 'health'), @('SpacePane', 'space'), @('List', 'clean'), @('SearchBox', 'clean')) { $ui[$x[0]].Visibility = if ($x[1] -eq $t) { 'Visible' } else { 'Collapsed' } }
    if ($t -eq 'health') {
        Show-Disks
        if (([DateTime]::Now - $disksAt).TotalMinutes -gt 5) { $script:disksAt = [DateTime]::Now; Start-Work 'disks' $null }
    } elseif ($t -eq 'space') { Show-Drives; Show-Space }
    Show-Bar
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
            , @('disk.written', $(if ($d.Written) { Get-Size $d.Written }))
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
    # Pictures never show the drives of whoever takes them
    $all = if ($Capture -and $Part -ne 'scan') { foreach ($x in @('C:\', 930GB, 61GB), @('D:\', 1400GB, 640GB)) { [pscustomobject]@{ Name = $x[0]; DriveType = 'Fixed'; IsReady = $true; TotalSize = [long]$x[1]; TotalFreeSpace = [long]$x[2] } } } else { [IO.DriveInfo]::GetDrives() }
    $rows = @(foreach ($d in $all) {
        if ($d.DriveType -notin 'Fixed', 'Removable') { continue }
        try { if ($d.IsReady -and $d.TotalSize) { $t = Get-Text 'drive' (Get-Size $d.TotalFreeSpace) (Get-Size $d.TotalSize); New-Row @{ Id = $d.Name; Title = $d.Name.TrimEnd('\'); Desc = $t; About = "$($d.Name.TrimEnd('\')) $t"; Checked = $d.Name -eq $drive; Space = $d.TotalSize - $d.TotalFreeSpace } } } catch { }
    })
    if ($rows -and -not @($rows | Where-Object { $_.Checked })) { $rows[0].Checked = $true }
    $ui.Drives.ItemsSource = [WinshearUi.Row[]]$rows
}
function Start-Scan {
    $d = @($ui.Drives.ItemsSource | Where-Object { $_.Checked })[0]; if (-not $d) { return }
    if ($twins) { $twins.Stop() }; $script:left = $script:twins = $null; $script:twinsText = ''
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
    if ($pressState) { Update-Press }
    if ($twins -and $scanState -eq 'done' -and $ui.ViewTwins.IsChecked -and $twinsText -ne 'done') { if ($twins.Done) { $script:twinsText = 'done'; Show-Space; Send-Live $ui.SpaceText } elseif ($ticks % 4 -eq 0) { Show-TwinsProgress } }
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
    if ($f -eq $scan.Root -and $scan.Reserved -ge 100MB) { New-SpaceRow (Get-Text 'reserved') (Get-Text 'reserved.note') $scan.Reserved -1 0xE72E @{} }
    if ($i -lt $f.Folders.Length) { $more = $f.Folders.Length - $i; New-SpaceRow (Get-Text "folders.rest.$(if ($more -eq 1) { 'one' } else { 'many' })" $more) (Get-Text 'folders.rest.note') $left ($left / $whole) 0xE712 @{} }
}
function Show-Space([switch]$Move, $From) {
    # -Move: the person went to another folder; From is the one they came out of
    $busy = $scanState -in 'starting', 'running'; $done = $scanState -eq 'done'; $files = [bool]$ui.ViewFiles.IsChecked; $pick = Test-Picking
    $ui.SpaceAdmin.Visibility = if ($pc.Elevated -or $readOnly -or $busy) { 'Collapsed' } else { 'Visible' }
    foreach ($x in @('SpaceBar', $busy), @('SpaceViews', $done), @('CrumbLine', ($done -and -not $files -and -not $pick -and $trail.Count -gt 1)), @('SpaceList', $done)) { $ui[$x[0]].Visibility = if ($x[1]) { 'Visible' } else { 'Collapsed' } }
    Show-Bar
    $ui.ScanGo.Content = Get-Text $(if ($busy) { 'space.stop' } elseif ($done) { 'space.again' } else { 'space.scan' })
    if ($busy) { Show-Progress; return }
    if ($scanState -eq 'error') { $ui.SpaceText.Text = Get-Text 'space.error' $scanError; return }
    if (-not $done) { $ui.SpaceText.Text = Get-Text 'space.before'; return }
    $ui.SpaceText.Text = @((Get-Text 'space.done' $scanPath.TrimEnd('\') $scan.Files (Get-Size $scan.Bytes)), $(if ($scanStopped) { Get-Text 'space.stopped' }), $(if ($scan.Denied) { Get-Text "space.denied.$(if ($scan.Denied -eq 1) { 'one' } else { 'many' })" $scan.Denied }) | Where-Object { $_ }) -join ' '
    if ($pick) { Show-Picks; return }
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
function Show-TwinsProgress { $ui.SpaceBar.Visibility = 'Visible'; $ui.SpaceBar.Maximum = [Math]::Max([long]1, $twins.Total); $ui.SpaceBar.Value = $twins.Read; $ui.SpaceText.Text = Get-Text 'twins.now' (Get-Size $twins.Read) (Get-Size $twins.Total) }
function Get-Words($id) {
    if (-not $script:leftWords) { $script:leftWords = @{}; foreach ($r in ([IO.File]::ReadAllText("$PSScriptRoot\..\engine\leftovers.json") | ConvertFrom-Json).rules) { $script:leftWords[$r.id] = $r } }
    $script:leftWords[$id]
}
function Show-Picks {
    # the two lists with boxes to tick: what comes back by itself, and what is repeated
    $rows = @(); $isTwins = [bool]$ui.ViewTwins.IsChecked; $text = Get-Text 'space.start'; $ui.PickAll.Content = Get-Text $(if ($isTwins) { 'pick.copies' } else { 'pick.all' })
    if (-not $isTwins) {
        if ($null -eq $left) { $script:left = $false; Start-Work 'left' $scan }
        elseif ($left -isnot [bool]) {
            $rows = @(foreach ($l in $left) {
                $w = Get-Words $l.Rule
                New-SpaceRow $w.title.$Lang "$($l.Folder.Path)$(if ($l.Used.Year -gt 1990) { " $([char]0xB7) $(Get-Text 'left.used' $l.Used)" })" $l.Folder.Size -1 0xE8B7 @{ Id = $l.Folder.Path; Level = 'pick'; CanTick = $true; Space = $l.Folder.Size; State = $w.kind; LevelText = Get-Text "kind.$($w.kind)" }
            })
            $text = if ($rows) { Get-Text 'left.text' $rows.Count (Get-Size ($rows | Measure-Object Space -Sum).Sum) } else { Get-Text 'left.none' }
        }
    } elseif (-not $twins) { if ($twinsText -ne 'asked') { $script:twinsText = 'asked'; Start-Work 'twins' $scan } }
    elseif (-not $twins.Done) { Show-TwinsProgress; $text = $ui.SpaceText.Text }
    elseif ($twins.Error) { $text = Get-Text 'space.error' (Get-Reason $twins.Error) }
    else {
        $script:twinsText = 'done'
        $rows = @(foreach ($g in $twins.Groups | Select-Object -First $maxRows) {
            $head = Get-Text 'twins.group' $g.Files.Length (Get-Size $g.Length)
            foreach ($f in $g.Files) { New-SpaceRow ([IO.Path]::GetFileName($f.Path)) ([IO.Path]::GetDirectoryName($f.Path)) $f.Size -1 0xE8A5 @{ Id = $f.Path; Level = 'pick'; CanTick = $true; Space = $f.Size; State = 'file'; Header = $head; Data = $g; LevelText = $f.Changed.ToString('d') }; $head = '' }
        })
        $text = if ($rows) { Get-Text 'twins.text' ($twins.Groups | ForEach-Object { $_.Files.Length - 1 } | Measure-Object -Sum).Sum (Get-Size ($twins.Groups | Measure-Object Spare -Sum).Sum) } else { Get-Text 'twins.none' }
    }
    foreach ($r in $rows) { $r.On = Get-Text 'ticked'; $r.Off = Get-Text 'unticked'; $r.About = "$($r.Title). $($r.StateText). $($r.Desc). $($r.LevelText)" }
    $ui.SpaceText.Text = $text; if ($text -eq (Get-Text 'space.start')) { $ui.SpaceBar.Visibility = 'Collapsed' }
    Set-Rows $ui.SpaceList $rows; Show-Picked
}
function Get-Picked { @($ui.SpaceList.ItemsSource | Where-Object { $_.Level -eq 'pick' -and $_.Checked }) }
function Show-Picked {
    $p = Get-Picked; $ui.BinGo.IsEnabled = $p.Count -gt 0 -and -not $binning -and ($ForDocs -or -not $readOnly)
    $ui.PickSpace.Text = if ($binning) { Get-Text 'bin.now' } elseif ($p) { Get-Text 'pick.space' $p.Count (Get-Size ($p | Measure-Object Space -Sum).Sum) } else { Get-Text 'pick.space.none' }
    $ui.PickAll.IsEnabled = -not $binning -and @($ui.SpaceList.ItemsSource).Count -gt 0
    $ui.PickAll.Content = Get-Text $(if ($p) { 'pick.clear' } elseif ($ui.ViewTwins.IsChecked) { 'pick.copies' } else { 'pick.all' })
}
function Set-SpacePick($r, [bool]$on) {
    if ($binning) { $r.Changed(); return }
    $r.Checked = $on
    if ($on -and $r.Data -and -not @($ui.SpaceList.ItemsSource | Where-Object { $_.Data -eq $r.Data -and -not $_.Checked })) { $r.Checked = $false; [void](Show-Dialog (Get-Text 'view.twins') @((Get-Text 'twins.keep')) (Get-Text 'ok')) }
    $r.Changed(); Show-Picked
}
function Set-SpacePicks {
    # everything but the large downloads, or every copy but the oldest; a second press takes the ticks away
    $on = -not (Get-Picked); foreach ($r in $ui.SpaceList.ItemsSource) { $r.Checked = $on -and $r.State -ne 'model' -and (-not $r.Data -or $r.Data.Files[0].Path -ne $r.Id) }
    Show-Picked
}
function Start-Bin {
    $p = Get-Picked; if (-not $p -or $readOnly) { return }
    $what = Get-Text 'bin.what' $p.Count (Get-Size ($p | Measure-Object Space -Sum).Sum)
    if (Show-Dialog (Get-Text 'bin.ask') @($what, (Get-Text $(if ($p[0].Data) { 'bin.copies' } else { 'bin.again' })), (Get-Text 'bin.back')) (Get-Text 'bin') (Get-Text 'cancel')) {
        $script:binning = $true; Show-Picked; $stay = @{}; foreach ($r in $ui.SpaceList.ItemsSource) { if ($r.Data -and -not $r.Checked) { $stay[$r.Data] = $r.Id } }   # one of each group that is not ticked
        Start-Work 'bin' @{ paths = [string[]]@($p | ForEach-Object { $_.Id }); twins = $(if ($p[0].Data) { [string[]]@($p | ForEach-Object { $stay[$_.Data] }) }) }
    }
}
function Complete-Bin($m, [string]$error1) {
    if ($Capture -and $m.left) { $script:asked += "left: $($m.left -join ' ')" }
    $script:binning = $false; $gone = @{}; foreach ($p in $m.paths) { if ($p -notin $m.left) { $gone[$p] = 1 } }
    $won = ($ui.SpaceList.ItemsSource | Where-Object { $gone[$_.Id] } | Measure-Object Space -Sum).Sum
    if ($left -and $left -isnot [bool]) { $script:left = @($left | Where-Object { -not $gone[$_.Folder.Path] }) }
    if ($twins -and $twins.Done) { foreach ($g in $twins.Groups) { $g.Files = [Winshear.BigFile[]]@($g.Files | Where-Object { -not $gone[$_.Path] }) }; $twins.Groups = [Winshear.TwinGroup[]]@($twins.Groups | Where-Object { $_.Files.Length -gt 1 }) }
    Show-Space
    [void](Show-Dialog (Get-Text 'bin') @($(if ($gone.Count) { Get-Text 'bin.done' (Get-Size $won) }), $(if ($m.left) { Get-Text 'bin.left' $m.left.Count }), $(if ($error1) { Get-Reason $error1 })) (Get-Text 'ok'))
}

# ---------- compressing the folder being looked at ----------

function Start-Press {
    if ($pressState) { return }
    $script:pressPath = $trail[-1].Path; $script:press = $null; $script:pressState = 'looking'; $script:pressWas = [long]0; Start-Work 'press' $pressPath; Update-Press
}
function Update-Press {
    # from the timer: looking -> asking -> working -> measuring what it came to
    $ui.PressGo.IsEnabled = $false
    $ui.PressGo.Content = if ($pressState -ne 'working' -or -not $press) { Get-Text 'press.now' } else { Get-Text $(if ($press.Changing) { 'press.doing' } else { 'press.undoing' }) (Get-Size $press.Moved) (Get-Size $press.Todo) }
    if (-not $press -or -not $press.Done -or $pressState -eq 'starting') { return }
    if ($running) { return }   # not over changes being made to Windows
    if ($press.Error) { Complete-Press $press.Error; return }
    $name = Split-Path $pressPath -Leaf
    if ($pressState -eq 'working') { $script:pressFailed = $press.Failed; $script:press = $null; $script:pressState = 'measuring'; Start-Work 'press' $pressPath; return }
    if ($pressState -eq 'measuring') { $a = @((Get-Text 'press.end' (Get-Size $pressWas) (Get-Size $press.Now)), $(if ($pressFailed) { Get-Text 'press.failed' $pressFailed })); Complete-Press; [void](Show-Dialog $name $a (Get-Text 'ok')); return }
    $script:pressState = 'starting'; $script:pressWas = $press.Now; $win = $press.Now - $press.After; $saved = $press.Length - $press.Now
    if ($press.Stream -and -not $press.Already) { Complete-Press; [void](Show-Dialog $name @((Get-Text 'press.stream')) (Get-Text 'ok')) }
    elseif (-not $press.Stream -and $win -ge 50MB -and $win -ge $press.Now * 0.03) { $script:pressState = 'starting'
        if (Show-Dialog (Get-Text 'press.ask' $name) @((Get-Text 'press.what' (Get-Size $press.Now) (Get-Size $press.After) (Get-Size $win)), (Get-Text 'press.how')) (Get-Text 'press') (Get-Text 'cancel')) { Start-Work 'pressing' @{ press = $press; undo = $false } } else { Complete-Press } }
    elseif ($press.Already) { if (Show-Dialog (Get-Text 'press.undo.ask' $name) @((Get-Text 'press.undo.what' (Get-Size $saved) (Get-Size $press.Length))) (Get-Text 'press.undo') (Get-Text 'cancel')) { Start-Work 'pressing' @{ press = $press; undo = $true } } else { Complete-Press } }
    else { Complete-Press; [void](Show-Dialog $name @((Get-Text 'press.no' (Get-Size $win))) (Get-Text 'ok')) }
}
function Complete-Press([string]$wrong) {
    $script:pressState = ''; $script:press = $null; $ui.PressGo.IsEnabled = $ForDocs -or -not $readOnly; $ui.PressGo.Content = Get-Text 'press'
    if ($wrong) { $t = if ($wrong -match 'cannot be compressed: (\w+)') { Get-Text "press.$($Matches[1])" } else { Get-Text 'press.error' (Get-Reason $wrong) }; [void](Show-Dialog (Get-Text 'press') @($t) (Get-Text 'ok')) }
}
function Enter-Folder($d) { if ($d.Level -eq 'pick') { Set-SpacePick $d (-not $d.Checked) } elseif ($d.CanTick) { $script:trail += $d.Data; Show-Space -Move } }
function Exit-Folder([int]$to) {
    if ($to -lt 0 -or $to -ge $trail.Count - 1) { return }
    $was = $trail[$to + 1]; $script:trail = @($trail[0..$to]); Show-Space -Move -From $was
}
function Open-Explorer($d) {
    # A file is only pointed at, never opened.
    $file = 'file' -in $d.Level, $d.State
    $there = if ($file) { [IO.File]::Exists($d.Id) } else { [IO.Directory]::Exists($d.Id) }
    if (-not $there) { [void](Show-Dialog (Get-Text 'explorer') @((Get-Text 'explorer.no')) (Get-Text 'ok')); return }
    Start-Process "$env:SystemRoot\explorer.exe" -ArgumentList $(if ($file) { "/select,`"$($d.Id)`"" } elseif ($d.Id.EndsWith('\')) { $d.Id } else { "`"$($d.Id)`"" })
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
        [pscustomobject]@{ Number = 0; Name = 'NVMe SSD 1TB'; Media = 'SSD'; Bus = 'NVMe'; Size = 1000204886016; Verdict = 'watch'; Reasons = @('full'); Wear = 12; Temperature = 41; Hours = 8630; Written = 38.2TB; Trim = $true
            Volumes = @((& $v 'C' '' 930GB 61GB $true)) }
        [pscustomobject]@{ Number = 1; Name = 'SATA HDD 2TB'; Media = 'HDD'; Bus = 'SATA'; Size = 2000398934016; Verdict = 'good'; Reasons = @(); Wear = $null; Temperature = 34; Hours = 21400; Written = $null; Trim = $null
            Volumes = @((& $v 'D' (Get-Text 'view.folders') 1400GB 640GB), (& $v 'E' '' 460GB 390GB)) }
        [pscustomobject]@{ Number = 2; Name = 'USB SSD 500GB'; Media = 'SSD'; Bus = 'USB'; Size = 500107862016; Verdict = 'bad'; Reasons = @('health', 'wear', 'hot'); Wear = 97; Temperature = 73; Hours = 41200; Written = 611TB; Trim = $true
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
    $script:scan = [pscustomobject]@{ Done = $true; Error = ''; Root = $all; Reserved = [long]6.2GB; Files = $all.Files; Bytes = $all.Size; Denied = 1; Biggest = $big }
    $script:scanPath = 'C:\'; $script:scanState = 'done'; $script:scanStopped = $false; $script:trail = @($all)
}
function Set-FakePicks {
    $at = [DateTime]'2026-12-20'
    $script:left = @(foreach ($x in @('models', 'C:\Users\you\.cache\huggingface\hub', 21.4, 90), @('cargo', 'C:\Users\you\Code\game\target', 11.7, 160), @('node-modules', 'C:\Users\you\Code\shop\node_modules', 3.1, 240), @('packages-npm', 'C:\Users\you\AppData\Local\npm-cache', 2.6, 3), @('shaders', 'C:\Users\you\AppData\Local\NVIDIA\DXCache', 1.8, 0), @('python-env', 'C:\Users\you\Code\notes\.venv', 1.2, 33), @('app-discord', 'C:\Users\you\AppData\Roaming\discord\Cache', 0.9, 0)) {
        $l = New-Object Winshear.Leftover; $l.Rule = $x[0]; $l.Folder = New-FakeFolder $x[1] $x[2] 900; $l.Used = $at.AddDays(-$x[3]); $l })
    $file = { param($p, $gb, $d) $f = New-Object Winshear.BigFile; $f.Path = $p; $f.Size = $f.Length = [long]($gb * 1GB); $f.Changed = $at.AddDays(-$d); $f }
    $g = @(foreach ($x in @('Videos\Trip.mp4', 'Desktop\Trip.mp4', 'Downloads\Trip (1).mp4', 2.4), @('Documents\Backup.zip', 'Downloads\Backup.zip', $null, 1.1), @('Pictures\Poster.psd', 'Desktop\Poster final.psd', $null, 0.3)) {
        $t = New-Object Winshear.TwinGroup; $t.Files = [Winshear.BigFile[]]@($n = 200; foreach ($p in $x[0..2]) { if ($p) { & $file "C:\Users\you\$p" $x[3] ($n -= 40) } }); $t.Length = $t.Files[0].Length; $t })
    $script:twins = [pscustomobject]@{ Done = $true; Error = ''; Groups = [Winshear.TwinGroup[]]$g }
}
function Test-Picks {
    Set-FakePicks; $ui.ViewLeft.IsChecked = $true; Show-Space; $r = @($ui.SpaceList.ItemsSource)
    if ($r.Count -ne 7 -or $ui.BinGo.IsEnabled) { throw 'What can go is not listed, or can be moved with nothing ticked' }
    Set-SpacePicks; if (@(Get-Picked).Count -ne 6) { throw 'Tick all must leave the large downloads' }; Set-SpacePicks; if (Get-Picked) { throw 'Ticks do not go away' }
    $ui.ViewTwins.IsChecked = $true; Show-Space; $r = @($ui.SpaceList.ItemsSource); if ($r.Count -ne 7) { throw "Duplicates give $($r.Count) rows" }
    Set-SpacePicks; if (@(Get-Picked).Count -ne 4 -or $r[0].Checked) { throw 'The oldest of each must stay' }
    Set-SpacePick $r[0] $true; if ($r[0].Checked) { throw 'All copies of a file can be ticked' }
    $script:binning = $true; Complete-Bin ([pscustomobject]@{ paths = @($r[1].Id, $r[2].Id, $r[4].Id); left = @($r[4].Id) }); if (@($ui.SpaceList.ItemsSource).Count -ne 4) { throw 'What went to the bin is still listed' }
    Set-FakePicks; $ui.ViewFolders.IsChecked = $true; Show-Space
}
function Test-ForReal {
    # Compresses, leaves as it was and moves to the bin through the window. Only in the test machine: tests/guard.ps1 has its mark.
    if ($readOnly -or -not (Test-Path 'C:\winshear-test-machine')) { return }
    $r = "$env:USERPROFILE\for-real"; if (Test-Path $r) { Remove-Item $r -Recurse -Force }; New-Item -ItemType Directory "$r\node_modules", "$r\copies" -Force | Out-Null; Set-Content "$r\package.json" '{}'
    $text = [Text.Encoding]::ASCII.GetBytes(((1..90000 | ForEach-Object { "line $_ of a file that gets smaller;" }) -join "`n")); $f = [IO.File]::Create("$r\big.txt"); 1..50 | ForEach-Object { $f.Write($text, 0, $text.Length) }; $f.Close()
    $n = New-Object byte[] 30MB; (New-Object Random 3).NextBytes($n); foreach ($p in 'node_modules\a.bin', 'copies\one.bin', 'copies\two.bin') { [IO.File]::WriteAllBytes("$r\$p", $n); $n[7]++ ; if ($p -like '*one*') { $n[7]-- } }
    Set-DiskTab 'space'; $script:scan = $null; $script:left = $script:twins = $null; $script:twinsText = ''; $script:scanPath = $r; $script:scanState = 'starting'; Start-Work 'space' $r; Wait-Ui { $scanState -notin 'starting', 'running' } 20
    $ui.ViewFolders.IsChecked = $true; Show-Space
    $script:asked = @(); Start-Press; Wait-Ui { -not $pressState } 60; if ($asked.Count -ne 2 -or $asked[0] -ne (Get-Text 'press.ask' 'for-real')) { throw "Compressing asked: $($asked -join ' | ')" }
    $script:asked = @(); Start-Press; Wait-Ui { -not $pressState } 60; if ($asked.Count -ne 2 -or $asked[0] -ne (Get-Text 'press.undo.ask' 'for-real')) { throw "Leaving it as it was asked: $($asked -join ' | ')" }
    $ui.ViewTwins.IsChecked = $true; Show-Space; Wait-Ui { $twinsText -eq 'done' } 30; Set-SpacePicks; if (@(Get-Picked).Count -ne 1) { throw "Of two equal files $(@(Get-Picked).Count) are ticked" }; $script:asked = @(); Start-Bin; Wait-Ui { -not $binning } 60
    if (@(Get-ChildItem "$r\copies").Count -ne 1) { throw "Of two equal files $(@(Get-ChildItem "$r\copies").Count) stay: $($asked -join ' | '); listed: $(@($ui.SpaceList.ItemsSource).Count); state $binning" }
    $ui.ViewLeft.IsChecked = $true; Show-Space; Wait-Ui { $left -isnot [bool] -and $left } 20; Set-SpacePicks; $script:asked = @(); Start-Bin; Wait-Ui { -not $binning } 60
    if ((Test-Path "$r\node_modules") -or -not (Test-Path "$r\big.txt") -or @($left).Count) { throw 'What comes back by itself did not go to the bin' }
    $ui.ViewFolders.IsChecked = $true; $script:left = $script:twins = $null; "for real: compressed, left as it was, moved to the bin"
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
    $r = @($ui.SpaceList.ItemsSource); if ($r.Count -ne 10 -or $r[0].Id -ne 'C:\Games' -or @($r | Where-Object { $_.StateText -eq [string][char]0x2014 }).Count -ne 1) { throw 'The folders of the drive are not listed right' }
    $ui.SpaceList.UpdateLayout(); $row = $ui.SpaceList.ItemContainerGenerator.ContainerFromIndex(0)
    (Find-Button $row 'enter').RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent))); $r = @($ui.SpaceList.ItemsSource)
    if ($r.Count -ne $maxRows + 2 -or $r[-1].Id -or @($r | Where-Object { $_.Title -eq (Get-Text 'files.here') }).Count -ne 1) { throw "A big folder gives $($r.Count) rows" }
    Send-Key $ui.SpaceList 'Back'; if ($ui.SpaceList.SelectedItem.Id -ne 'C:\Games' -or $trail.Count -ne 1) { throw 'Going back does not land on the folder just left' }
    $ui.SpaceList.UpdateLayout(); Send-Key $ui.SpaceList.ItemContainerGenerator.ContainerFromIndex(0) 'Return'; if ($trail.Count -ne 2) { throw 'Enter does not open a folder' }; Exit-Folder 0
    Test-Picks
    Set-FakeDisks; Show-Disks; Complete-Check ([pscustomobject]@{ letter = 'D'; result = 'failed: x' }); if ($ui.DiskList.Items[1].Parts[0].Breaks -ne (Get-Text 'check.failed' 'x')) { throw 'What looking for errors found is not shown' }
    Start-Check (New-Row @{ Id = 'C' }); if ($readOnly -and $checks['C']) { throw 'A read-only session looked for errors' }
}
function Save-DiskTour([string]$tag) {
    Test-ForReal; Test-Space; Set-FakeDisks; Set-FakeScan
    $was = $pc.Elevated; $pc.Elevated = $true
    Set-DiskTab 'health'; Save-Picture "$tag-14-disk-health"
    $pc.Elevated = $was
    foreach ($d in $disks) { $d.Temperature = $d.Wear = $d.Hours = $d.Written = $null; if ($d.Number -eq 2) { $d.Reasons = @('health') } }; Show-List; $ui.DiskList.ScrollIntoView($ui.DiskList.Items[2]); Save-Picture "$tag-15-disk-health-user"
    Set-DiskTab 'space'; Save-Picture "$tag-16-disk-space"
    Enter-Folder $ui.SpaceList.Items[0]; Save-Picture "$tag-17-disk-folder"
    $ui.ViewFiles.IsChecked = $true; Show-Space; Save-Picture "$tag-18-disk-files"
    $ui.ViewLeft.IsChecked = $true; Show-Space; Set-SpacePicks; Save-Picture "$tag-18b-disk-left"; $ui.ViewTwins.IsChecked = $true; Show-Space; Set-SpacePicks; Save-Picture "$tag-18c-disk-twins"; $ui.ViewFolders.IsChecked = $true; $script:left = $script:twins = $null
    $script:scan = [pscustomobject]@{ Done = $false; Files = 1204318; Bytes = 214GB }; $script:scanUsed = [long]640GB; $script:scanState = 'running'; Show-Space; Save-Picture "$tag-19-disk-scanning"
    $script:scan = $null; $script:scanState = 'none'; $ro = $readOnly; $script:readOnly = $false; $pc.Elevated = $false; Show-Space; Save-Picture "$tag-20-disk-before"; $script:readOnly = $ro; $pc.Elevated = $was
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
