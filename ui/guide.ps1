# The guided page and the meter. Dot-sourced by window.ps1, which has the rows, the texts and Set-Rows.
# A topic is a thing people know by its name (Camera, Edge, Brave) with the entries about it: guide.json says which. The entries are the same rows
# as in the rest of the window, so what is ticked here is ticked there. Never holds what lowers security.
# This file is ASCII on purpose, like window.ps1.

$guide = [IO.File]::ReadAllText("$PSScriptRoot\guide.json") | ConvertFrom-Json
$topics = @()
function Test-Guide { $page -eq 'List' -and $ui.Nav.SelectedItem.Id -eq 'guide' }

function Complete-Guide {
    # once, when the entries are there
    $plain = @($rows | Where-Object { -not $_.Data.security }); $named = @{}
    $new = { param($t, $mine) New-Row @{ Id = "topic:$($t.id)"; Icon = [string][char][Convert]::ToInt32($t.icon, 16); Data = [pscustomobject]@{ topic = $t; rows = @($mine | Sort-Object { $levels.IndexOf($_.Level) }); group = $null } } }
    $script:topics = @(foreach ($g in $guide.groups) { foreach ($t in $g.topics) {
        $mine = @(foreach ($r in $plain) { foreach ($p in $t.entries) { if ($r.Id -like $p) { $named[$r.Id] = 1; $r; break } } })
        $row = & $new $t $mine; $row.Data.group = $g; $row
    } })
    $row = & $new $guide.rest @($plain | Where-Object { -not $named[$_.Id] }); $row.Data.group = $guide.groups[-1]
    $script:topics += $row
}
# Which button ticks an entry: soft, hard, or none for a matter of taste. A topic may name some of those as its own: what it is about.
function Get-Reach($t, $r) { if ($r.Id -in $t.Data.topic.soft -or $r.Level -in 'safe', 'balanced') { 'soft' } elseif ($r.Id -in $t.Data.topic.hard -or $r.Level -ne 'optional') { 'hard' } else { '' } }
function Get-TopicPick($t, [string]$choice) {
    # the entries that a button of the topic ticks
    if ($choice -eq 'keep') { return }
    foreach ($r in $t.Data.rows) { if ($r.CanTick -and (Get-Reach $t $r) -in $(if ($choice -eq 'soft') { , 'soft' } else { 'soft', 'hard' })) { $r } }
}
function Set-Topic($t, [string]$choice) {
    # Like a level on the start page: matters of taste stay as they were, except when everything is left alone.
    $pick = @(Get-TopicPick $t $choice)
    foreach ($r in $t.Data.rows) { if ((Get-Reach $t $r) -or $choice -eq 'keep') { $r.Checked = $r -in $pick } }
    Update-Counts
}
function Update-Topic($t) {
    $here = @($t.Data.rows | Where-Object { $_.State -notin 'absent', 'unsupported' }); $can = 0; $soft = 0; $hard = 0; $on = 0; $onSoft = 0; $onOther = 0; $lose = 0
    foreach ($r in $here) {
        if (-not $r.CanTick) { continue }
        $can++; $reach = Get-Reach $t $r; $isSoft = $reach -eq 'soft'
        if ($isSoft) { $soft++ } elseif ($reach) { $hard++ }
        if ($r.Checked) { $on++; if ($r.Breaks) { $lose++ }; if (-not $reach) { $onOther++ } elseif ($isSoft) { $onSoft++ } }
    }
    $strong = $on - $onSoft - $onOther
    $choice = if (-not $on) { 'keep' } elseif ($onOther -or $onSoft -ne $soft) { 'own' } elseif (-not $strong) { 'soft' } elseif ($strong -eq $hard) { 'hard' } else { 'own' }
    $state = if (-not $can) { Get-Text 'guide.done' } elseif ($on) { "$(Get-Text 'guide.on' $on $can)$(if ($lose) { " $([char]0xB7) $(Get-Count 'fact.lose' $lose)" })" } else { Get-Text 'guide.off' $can }
    $same = $t.Parts -and $t.Parts.Count -eq $here.Count
    if ($same -and $t.Choice -eq $choice -and $t.StateText -eq $state -and $t.Soft -eq ($soft -gt 0) -and $t.Hard -eq ($hard -gt 0)) { return }
    if (-not $same) { $t.Parts = [WinshearUi.Row[]]$here }
    $t.Choice = $choice; $t.StateText = $state; $t.Soft = $soft -gt 0; $t.Hard = $hard -gt 0; $t.Tone = if (-not $can) { 'good' } else { '' }
    $t.About = "$($t.Title). $($t.Desc) $state. $(if ($can) { Get-Text "guide.$choice" })"
    $t.Changed()
}
function Update-Guide { foreach ($t in $topics) { Update-Topic $t } }
function Show-Guide([string[]]$terms) {
    # -> the topics to show: with something of theirs in this PC, and with every word searched in their name or in one of their entries
    $last = ''
    foreach ($t in $topics) {
        $x = $t.Data.topic; $t.Title = $x.title.$Lang; $t.Desc = $x.desc.$Lang; $t.Choice = ''; Update-Topic $t
        if (-not $t.Parts.Count) { continue }
        $name = ConvertTo-Plain "$($t.Title) $($t.Desc)"; $ok = $true
        foreach ($w in $terms) { if (-not $name.Contains($w) -and -not @($t.Parts | Where-Object { $_.Find.Contains($w) }).Count) { $ok = $false; break } }
        if (-not $ok) { continue }
        $h = $t.Data.group.title.$Lang; $t.Header = if ($h -ne $last) { $h } else { '' }; $last = $h; $t.Changed(); $t
    }
}

# ---------- the meter: what the ticked entries change in this PC ----------

# Counted, not estimated: what the engine saw it would change here. Full is everything the Extreme level does.
$gauges = @{ Id = 'space'; Icon = 0xEDA2; Tone = 'good' }, @{ Id = 'apps'; Icon = 0xECAA; Tone = 'good' }, @{ Id = 'back'; Icon = 0xE9F5; Tone = 'good' }, @{ Id = 'privacy'; Icon = 0xE9D9; Tone = 'good' }, @{ Id = 'lose'; Icon = 0xE7BA; Tone = 'warn' }
function Get-Gauge($r, [string]$what) {
    switch ($what) {
        'space' { $r.Space } 'apps' { [int]$r.Take.apps } 'back' { [int]$r.Take.back } 'lose' { [int][bool]$r.Breaks }
        'privacy' { [int]($r.Data.area -in 'telemetry', 'ai', 'browsers' -and [int]$r.Take.apps -eq 0) }
    }
}
function Update-Meter {
    $ui.MeterBox.Visibility = if ($rows -and ($page -eq 'Start' -or ($page -eq 'List' -and (Get-DiskTab) -eq 'clean'))) { 'Visible' } else { 'Collapsed' }
    if ($ui.MeterBox.Visibility -ne 'Visible') { return }
    $now = @{}; $full = @{}
    foreach ($r in $rows) {
        if (-not $r.CanTick -or $r.Data.security) { continue }
        foreach ($g in $gauges) { $n = Get-Gauge $r $g.Id; if (-not $n) { continue }; if ($r.Checked) { $now[$g.Id] += $n }; if ($r.Level -ne 'optional') { $full[$g.Id] += $n } }
    }
    $new = @(foreach ($g in $gauges) {
        $n = [long]$now[$g.Id]; $t = if ($g.Id -ne 'space') { "$n" } elseif ($n -ge 1MB) { Get-Size $n } else { '0 MB' }; $title = Get-Text "meter.$($g.Id)"
        New-Row @{ Id = $g.Id; Title = $title; StateText = $t; Desc = Get-Text "meter.$($g.Id).tip"; Icon = [string][char]$g.Icon; Tone = $(if ($n) { $g.Tone } else { '' }); Part = $(if ($full[$g.Id]) { [Math]::Min(1.0, $n / $full[$g.Id]) } else { 0 }); About = "$title`: $t" }
    })
    $key = ($new | ForEach-Object { "$($_.About)$($_.Part)" }) -join '|'
    if ($key -ne $meterKey) { $script:meterKey = $key; $ui.Meter.ItemsSource = [WinshearUi.Row[]]$new }
}
$meterKey = ''

function Test-GuidePage {
    # with -Capture: the buttons tick what they say and leave alone the rest
    Select-Menu 'guide'; Show-Selected
    foreach ($r in $rows) { $r.Checked = $false }; $own = @($topics | ForEach-Object { $_.Data.topic.soft; $_.Data.topic.hard } | Where-Object { $_ }); $taste = @($rows | Where-Object { $_.CanTick -and $_.Level -eq 'optional' -and -not $_.Data.security -and $_.Id -notin $own })[0]; $taste.Checked = $true
    $lost = @($rows | Where-Object { -not $_.Data.security -and $_ -notin @($topics | ForEach-Object { $_.Data.rows }) }); if ($lost) { throw "In no topic: $($lost.Id -join ', ')" }
    if (@($topics | ForEach-Object { $_.Data.rows } | Where-Object { $_.Data.security }).Count) { throw 'The guided page has something that lowers security' }
    foreach ($c in 'soft', 'hard') {
        foreach ($t in $topics) { Set-Topic $t $c }
        $want = @($rows | Where-Object { $_.CanTick -and -not $_.Data.security -and $_.Level -in $(if ($c -eq 'soft') { 'safe', 'balanced' } else { 'safe', 'balanced', 'strong', 'extreme' }) })
        $got = @($rows | Where-Object { $_.Checked -and $_ -ne $taste -and $_.Id -notin $own })
        if ((@($want.Id | Sort-Object) -join ' ') -ne (@($got.Id | Sort-Object) -join ' ')) { throw "Every topic at '$c' does not tick the same as its level" }
        if (-not $taste.Checked) { throw 'A button of the guided page touched a matter of taste' }
    }
    $mine = @($rows | Where-Object { $_.CanTick -and $_.Id -in $own }); if (@($mine | Where-Object { -not $_.Checked }).Count) { throw 'A topic does not tick what it recommends' }; foreach ($r in $mine) { $r.Checked = $false }; Update-Counts
    if (@($ui.Meter.ItemsSource | Where-Object { $_.StateText -notin '0', '0 MB' -and $_.Part -ne 1 }).Count) { throw 'With everything ticked the meter is not full' }
    Set-Preset 'balanced'; $lose = @($ui.Meter.ItemsSource | Where-Object { $_.Id -eq 'lose' })[0]; if ($lose.Part -le 0 -or $lose.Part -ge 1) { throw 'With half of it ticked the meter is empty or full' }
    foreach ($t in $topics) { Set-Topic $t 'keep' }
    if (@(Get-Ticked).Count) { throw 'Leaving everything as it is leaves something ticked' }
}
