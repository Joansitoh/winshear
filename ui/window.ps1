<#
The window. Started by winshear.ps1, or by itself when it restarts elevated with the list ticked so far in -Selection.
Everything that reads or changes Windows runs in one background runspace; it answers through a queue that a dispatcher timer empties.
-Capture <folder> loads the window off-screen, renders every page to PNG and exits. It never changes anything: the runs it shows are made up.
-ForDocs leaves out the read-only notice in those pictures.
-Part takes only some of them, so that several can run at once; disk takes the Disk page alone, without waiting for what each entry frees; scan takes none and measures a real scan of the Windows drive instead.
This file is ASCII on purpose: Windows PowerShell reads files without BOM as ANSI. Texts live in strings.json.
#>
param([ValidateSet('en', 'es')][string]$Lang = 'en', [string]$Selection, [string]$Capture, [switch]$ForDocs, [ValidateSet('all', 'es-light', 'es-dark', 'en-light', 'en-dark', 'rest', 'disk', 'scan', 'use')][string]$Part = 'all')
. ([scriptblock]::Create([IO.File]::ReadAllText("$PSScriptRoot\..\engine\env.ps1")))   # first of all: see that file
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml

try {
$readOnly = [bool]$env:WINSHEAR_NO_APPLY
if (-not $Capture) { Set-Location $env:SystemRoot; [Environment]::CurrentDirectory = $env:SystemRoot }   # a window inside its own folder would not let it be updated
$self = $PSCommandPath
$engine = Join-Path (Split-Path $PSScriptRoot) 'engine\winshear.psm1'
Import-Module $engine
$pc = Get-WinshearContext 3>&1 | ForEach-Object { if ($_ -is [Management.Automation.WarningRecord]) { $pcWarning = $_.Message } else { $_ } }

if (-not ('WinshearUi.Row' -as [type])) {
    Add-Type -ReferencedAssemblies System, PresentationCore, WindowsBase -TypeDefinition @'
using System; using System.ComponentModel; using System.Runtime.InteropServices; using System.Windows.Media;
namespace WinshearUi {
  // One line of any list: an entry, a menu item, a result, a past run.
  public class Row : INotifyPropertyChanged {
    public event PropertyChangedEventHandler PropertyChanged;
    public void Changed() { var h = PropertyChanged; if (h != null) h(this, new PropertyChangedEventArgs("")); }
    bool c, o;
    public bool Checked { get { return c; } set { if (c != value) { c = value; Changed(); } } }
    public bool Open { get { return o; } set { if (o != value) { o = value; Changed(); } } }
    public bool CanTick { get; set; } public long Space { get; set; } public double Part { get; set; }
    public string Id { get; set; } public string Title { get; set; } public string Desc { get; set; } public string Breaks { get; set; }
    public string BreaksTitle { get; set; } public string Undo { get; set; } public string UndoTitle { get; set; } public string Level { get; set; } public string LevelText { get; set; }
    public string State { get; set; } public string StateText { get; set; } public string Icon { get; set; } public string Tone { get; set; }
    public string Header { get; set; } public string HeaderNote { get; set; } public string Proof { get; set; } public string Find { get; set; }
    // What a screen reader says
    public string About { get; set; } public string On { get; set; } public string Off { get; set; }
    public string Spoken { get { return CanTick && On != "" ? (Checked ? On : Off) + ". " + About : About; } }
    public Row[] Lines { get; set; } public Row[] Parts { get; set; } public string[] Links { get; set; } public object Data { get; set; }
    public Geometry Gone { get; set; } public Geometry Kept { get; set; }
    // A topic of the guided page: which of its buttons is on, and which it has. Take: how many apps, services and tasks an entry takes away here
    public string Choice { get; set; } public bool Soft { get; set; } public bool Hard { get; set; } public object Take { get; set; }
    public Row() { Id = Title = Desc = Breaks = BreaksTitle = Undo = UndoTitle = Level = LevelText = State = StateText = Icon = Tone = Header = HeaderNote = Proof = Find = About = On = Off = Choice = ""; }
    public override string ToString() { return Title; }
  }
  public static class Native {
    [DllImport("dwmapi")] public static extern int DwmSetWindowAttribute(IntPtr h, int a, ref int v, int size);
    [DllImport("shell32", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string id);
  }
}
'@
}

# ---------- texts ----------

. "$PSScriptRoot\messages.ps1"   # $texts, $appName, Get-Reason, Get-Size
$words = @{}

function Get-Text([string]$key) {
    $t = $script:words[$key]; if ($null -eq $t) { throw "No text '$key' in strings.json" }
    if ($args.Count) { $t -f $args } else { $t }
}
function Get-Count([string]$key, [int]$n) { Get-Text "$key.$(if ($n -eq 1) { 'one' } else { 'many' })" $n }
function ConvertTo-Plain([string]$s) { ($s.Normalize([Text.NormalizationForm]::FormD) -replace '\p{Mn}').ToLowerInvariant() }
# Rows go to WPF in typed arrays: inside PowerShell's own wrapper they would not report their changes.
# As administrator, Start-Process would ask this person's registry, which any program can write, how to open things. This runs the file itself.
function Start-Program([string]$file, [string]$arguments) { $i = New-Object Diagnostics.ProcessStartInfo "$env:SystemRoot\$file", $arguments; $i.UseShellExecute = $false; [void][Diagnostics.Process]::Start($i) }
function New-Row([hashtable]$with) { $r = New-Object WinshearUi.Row; foreach ($k in $with.Keys) { $r.$k = $with[$k] }; $r }

# ---------- window ----------

$xaml = [IO.File]::ReadAllText("$PSScriptRoot\window.xaml")
$window = [Windows.Markup.XamlReader]::Parse($xaml)
$ui = @{}
foreach ($m in [regex]::Matches($xaml, 'x:Name="([A-Z]\w+)"')) { $n = $m.Groups[1].Value; $ui[$n] = $window.FindName($n) }

function Get-Tiles([int[]]$which, [int]$side, [double]$size, [double]$step, [double]$off) {
    $g = New-Object Windows.Media.GeometryGroup
    foreach ($i in $which) {
        $r = New-Object Windows.Rect ((($i % $side) * $step + $off), ([Math]::Floor($i / $side) * $step + $off), $size, $size)
        $g.Children.Add((New-Object Windows.Media.RectangleGeometry ($r, 1.5, 1.5)))
    }
    $g.Freeze(); $g
}
# The mark: a grid with one tile taken out.
$ui.Mark.Data = Get-Tiles (0, 1, 3, 4, 5, 6, 7, 8) 3 5 6.5 0

# ---------- colours ----------

function Read-UserValue([string]$path, [string]$name) {
    $k = [Microsoft.Win32.Registry]::Users.OpenSubKey("$($pc.UserSid)\$path")
    if ($k) { try { , $k.GetValue($name) } finally { $k.Close() } }
}
function Get-Appearance {
    if ([Windows.SystemParameters]::HighContrast) { 'contrast' }
    elseif ((Read-UserValue 'Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' 'AppsUseLightTheme') -eq 0) { 'dark' } else { 'light' }
}
function Get-Luminance($c) {
    $v = foreach ($x in $c.R, $c.G, $c.B) { $x = $x / 255; if ($x -le 0.03928) { $x / 12.92 } else { [Math]::Pow(($x + 0.055) / 1.055, 2.4) } }
    0.2126 * $v[0] + 0.7152 * $v[1] + 0.0722 * $v[2]
}
function Get-Accent([bool]$dark) {
    # Windows keeps the accent in seven shades. Like its own apps: a darker one on light, a lighter one on dark; pushed further if it would be hard to read.
    $p = Read-UserValue 'Software\Microsoft\Windows\CurrentVersion\Explorer\Accent' 'AccentPalette'
    $i = if ($dark) { 4 } else { 16 }
    $c = if ($p -and $p.Length -ge 28) { $p[$i], $p[$i + 1], $p[$i + 2] } elseif ($dark) { 76, 194, 255 } else { 0, 103, 192 }
    $to = if ($dark) { 255 } else { 0 }
    while ($true) {
        $color = [Windows.Media.Color]::FromRgb($c[0], $c[1], $c[2]); $l = Get-Luminance $color
        if (($dark -and $l -ge 0.28) -or (-not $dark -and $l -le 0.16)) { return $color }
        $c = @($c | ForEach-Object { [int]($_ + ($to - $_) * 0.12) })
    }
}
function Set-Appearance([string]$mode) {
    $script:look = $mode; $accent = Get-Accent ($mode -eq 'dark'); $script:lookKey = "$mode$accent"
    $set = switch ($mode) {
        'light' { @{ Bg = '#F4F4F2'; Card = '#FFFFFF'; Line = '#E4E3DF'; Text = '#1B1B1A'; Sec = '#5C5B57'; Ctl = '#FFFFFF'; CtlLine = '#CFCEC9'; HoverLine = '#A9A8A2'; Hover = '#E8E7E3'; Box = '#85847E'; Tile = '#C9C7C0'; Track = '#DDDCD7'
                     Off = '#E8E7E3'; OffText = '#85847E'; Good = '#0F6B3A'; Warn = '#8A4B00'; Bad = '#B3261E'; OnAccent = '#FFFFFF'; FocusLine = '#1B1B1A' } }
        'dark' { @{ Bg = '#1F1F1E'; Card = '#2A2A28'; Line = '#383835'; Text = '#F5F4F1'; Sec = '#BAB8B1'; Ctl = '#343431'; CtlLine = '#4A4945'; HoverLine = '#77756F'; Hover = '#31312E'; Box = '#93918A'; Tile = '#5E5C57'; Track = '#3D3C39'
                    Off = '#31312E'; OffText = '#84827B'; Good = '#7FD1A0'; Warn = '#F0BE68'; Bad = '#FF9B92'; OnAccent = '#101010'; FocusLine = '#F5F4F1' } }
        'contrast' {
            $s = [Windows.SystemColors]; $accent = $s::HighlightColor
            $h = @{ Off = $s::WindowColor; OffText = $s::GrayTextColor; OnAccent = $s::HighlightTextColor; HoverLine = $accent; FocusLine = $accent }
            foreach ($k in 'Bg', 'Card', 'Ctl', 'Hover', 'Track') { $h[$k] = $s::WindowColor }
            foreach ($k in 'Line', 'Text', 'Sec', 'CtlLine', 'Box', 'Tile', 'Good', 'Warn', 'Bad') { $h[$k] = $s::WindowTextColor }
            $h
        }
    }
    $set.TrackLine = if ($mode -eq 'contrast') { [Windows.SystemColors]::WindowTextColor } else { $set.Track }
    $set.Accent = $accent; $set.Link = if ($mode -eq 'contrast') { [Windows.SystemColors]::HotTrackColor } else { $accent }
    foreach ($k in $set.Keys) {
        $c = $set[$k]; if ($c -is [string]) { $c = [Windows.Media.ColorConverter]::ConvertFromString($c) }
        $b = New-Object Windows.Media.SolidColorBrush $c; $b.Freeze(); $window.Resources[$k] = $b.PSObject.BaseObject   # WPF cannot use PowerShell's wrapper
    }
    Set-TitleBar $window
}
function Set-TitleBar($w) {
    $h = (New-Object Windows.Interop.WindowInteropHelper $w).Handle; if ($h -eq [IntPtr]::Zero) { return }
    $dark = [int]($look -eq 'dark'); [void][WinshearUi.Native]::DwmSetWindowAttribute($h, 20, [ref]$dark, 4)
    # Windows 11: title bar in the colour of the page. -1 is the system's own.
    $c = $window.Resources['Bg'].Color; $bgr = if ($look -eq 'contrast') { -1 } else { [int]$c.R + 256 * $c.G + 65536 * $c.B }
    [void][WinshearUi.Native]::DwmSetWindowAttribute($h, 35, [ref]$bgr, 4)
}

# ---------- dialogs ----------

function New-Dialog([string]$title, [string[]]$paragraphs, [string]$yes, [string]$no) {
    $w = New-Object Windows.Window
    $w.Resources = $window.Resources
    $w.Title = $appName; $w.SizeToContent = 'Height'; $w.Width = 480; $w.ResizeMode = 'NoResize'; $w.ShowInTaskbar = $false; $w.FontFamily = $window.FontFamily; $w.FontSize = 14; $w.UseLayoutRounding = $true
    $w.SetResourceReference([Windows.Controls.Control]::BackgroundProperty, 'Bg'); $w.SetResourceReference([Windows.Controls.Control]::ForegroundProperty, 'Text')
    $p = New-Object Windows.Controls.StackPanel; $p.Margin = '24,20,24,20'
    $h = New-Object Windows.Controls.TextBlock; $h.Style = $window.FindResource('H1'); $h.FontSize = 20; $h.Text = $title; [void]$p.Children.Add($h)
    foreach ($t in $paragraphs) { if ($t) { $b = New-Object Windows.Controls.TextBlock; $b.Text = $t; $b.TextWrapping = 'Wrap'; $b.LineHeight = 20; $b.Margin = '0,10,0,0'; [void]$p.Children.Add($b) } }
    $s = New-Object Windows.Controls.StackPanel; $s.Orientation = 'Horizontal'; $s.HorizontalAlignment = 'Right'; $s.Margin = '0,24,0,0'
    $first = $null
    foreach ($x in @($yes, $true), @($no, $false)) {
        if (-not $x[0]) { continue }
        $b = New-Object Windows.Controls.Button; $b.Content = $x[0]; $b.Margin = '8,0,0,0'; $b.MinWidth = 96
        # With a choice, Enter and Escape both mean no.
        $calm = -not $no -or -not $x[1]
        $b.Style = $window.FindResource($(if ($calm) { 'Main' } else { 'Btn' })); $b.IsDefault = $calm; $b.IsCancel = $calm
        if ($x[1]) { $b.add_Click({ param($s) [Windows.Window]::GetWindow($s).DialogResult = $true }) }
        if ($calm) { $first = $b }
        [void]$s.Children.Add($b)
    }
    # The focus lands on the button, so the button carries the whole message for screen readers.
    [Windows.Automation.AutomationProperties]::SetHelpText($first, "$title. $($paragraphs -join ' ')")
    [void]$p.Children.Add($s); $w.Content = $p
    [Windows.Input.FocusManager]::SetFocusedElement($w, $first)
    $w
}
function Show-Dialog([string]$title, [string[]]$paragraphs, [string]$yes, [string]$no) {
    if ($Capture) { $script:asked += $title; return $true }
    $w = New-Dialog $title $paragraphs $yes $no
    if ($window.IsVisible) { $w.Owner = $window; $w.WindowStartupLocation = 'CenterOwner' } else { $w.WindowStartupLocation = 'CenterScreen' }
    $w.add_SourceInitialized({ param($s) Set-TitleBar $s })
    [bool]$w.ShowDialog()
}

# ---------- background work ----------

$queue = New-Object 'Collections.Concurrent.ConcurrentQueue[object]'
$control = [hashtable]::Synchronized(@{ Stop = $false })
# One thing at a time in each lane. The disk has its own, so that it neither waits for the entries nor holds them up; looking for errors takes minutes.
$lanes = @{}; $laneOf = @{ disks = 'disk'; space = 'disk'; check = 'check'; usage = 'usage'; press = 'person'; pressing = 'person'; bin = 'person'; left = 'person'; twins = 'person' }
function Get-Lane([string]$verb) {
    $n = [string]$laneOf[$verb]
    if (-not $lanes[$n]) {
        $r = [runspacefactory]::CreateRunspace(); $r.Open()
        foreach ($v in @('queue', $queue), @('control', $control), @('engine', $engine)) { $r.SessionStateProxy.SetVariable($v[0], $v[1]) }
        $lanes[$n] = @{ runspace = $r; worker = $null; job = $null; waiting = New-Object Collections.Queue }
    }
    $lanes[$n]
}

$work = {
    param($verb, $arg)
    $ErrorActionPreference = 'Stop'
    function Send($o) { $global:queue.Enqueue([pscustomobject]$o) }
    try {
        Import-Module $global:engine
        if ($verb -notin 'disks', 'space', 'check', 'usage', 'press', 'pressing', 'bin', 'left', 'twins' -and -not $global:byId) { $list = @(Get-WinshearCatalog); $global:byId = @{}; foreach ($e in $list) { $global:byId[$e.id] = $e } }
        switch ($verb) {
            'load' { for ($i = 0; $i -lt $list.Count; $i += 25) { Send @{ t = 'entries'; items = $list[$i..($i + 24)] } }; Send @{ t = 'catalog' } }
            'scan' {
                # Quick ones first: Windows needs seconds the first time it is asked for apps, capabilities or features.
                $slow = @{ appx = 1; procedure = 2; capability = 3; feature = 4 }
                $todo = @($arg | ForEach-Object { $global:byId[$_] } | Sort-Object { ($_.actions | ForEach-Object { [int]$slow[[string]$_.type] } | Measure-Object -Maximum).Maximum })
                foreach ($e in $todo) {
                    if ($global:control.Stop) { break }
                    $s = $e | Get-WinshearStatus
                    # What it would free here; only entries that delete something are worth the look
                    $b = if ($s.Status -in 'available', 'partial', 'unknown' -and @($e.actions | Where-Object { $_.type -in 'appx', 'procedure' }).Count) { $e | Get-WinshearSpace } else { 0 }
                    $off = @($s.Details | Where-Object { $_.State -eq 'off' } | ForEach-Object { [string]$_.Action.type })
                    Send @{ t = 'status'; id = $s.Id; status = $s.Status; space = $b; take = @{ apps = @($off -eq 'appx').Count; back = @($off | Where-Object { $_ -in 'service', 'task' }).Count } }
                }
            }
            'disks' { Send @{ t = 'disks'; items = @(Get-WinshearDisk) } }
            'space' { Send @{ t = 'space'; scan = Start-WinshearScan $arg } }
            'usage' { Send @{ t = 'usage'; usage = Get-WinshearUsage } }
            'left' { Send @{ t = 'left'; of = $arg; items = @(Get-WinshearLeftover $arg) } }
            'twins' { Send @{ t = 'twins'; of = $arg; twins = Start-WinshearTwins $arg } }
            'press' { Send @{ t = 'press'; press = Start-WinshearPress $arg } }
            'pressing' { Start-WinshearPressing $arg.press -Undo:$arg.undo; Send @{ t = 'pressing' } }
            'bin' { Send @{ t = 'bin'; paths = $arg.paths; left = @(Send-WinshearToBin $arg.paths -Twin $arg.twins) } }
            'check' { $r = try { Test-WinshearVolume $arg } catch { "failed: $($_.Exception.Message)" }; Send @{ t = 'check'; letter = $arg; result = $r } }
            'apply' {
                # From the stream, not with -WarningVariable: that one also keeps what the engine silenced
                $all = @(Invoke-WinshearApply -Entries @($arg.ids | ForEach-Object { $global:byId[$_] }) -RestorePoint:$arg.point -OnProgress {
                    param($n, $of, $e, $res) $global:queue.Enqueue([pscustomobject]@{ t = 'step'; verb = 'apply'; n = $n; of = $of; id = $e.id; res = $res }) } 3>&1)
                $w, $r = $all.Where({ $_ -is [Management.Automation.WarningRecord] }, 'Split')
                Send @{ t = 'finished'; verb = 'apply'; results = @($r); warnings = @($w | ForEach-Object { $_.Message }) }
            }
            'undo' {
                $all = @(Invoke-WinshearUndo -Only $arg.only -Run $arg.run -Force:([bool]$arg.force) -OnProgress {
                    param($n, $of, $res, $id) $global:queue.Enqueue([pscustomobject]@{ t = 'step'; verb = 'undo'; n = $n; of = $of; id = $id; res = $res }) } 3>&1)
                $w, $r = $all.Where({ $_ -is [Management.Automation.WarningRecord] }, 'Split')
                Send @{ t = 'finished'; verb = 'undo'; results = @($r); warnings = @($w | ForEach-Object { $_.Message }) }
            }
        }
    } catch { Send @{ t = 'error'; verb = $verb; text = $_.Exception.Message } }
    if ($verb -in 'load', 'apply', 'undo') { try { Send @{ t = 'history'; items = @(Get-WinshearHistory) } } catch { Send @{ t = 'error'; verb = 'history'; text = $_.Exception.Message } } }
    Send @{ t = 'end'; verb = $verb }
}

function Start-Work([string]$verb, $arg) {
    $l = Get-Lane $verb
    if ($l.job) { $l.waiting.Enqueue(@($verb, $arg)); return }
    $l.job = $verb
    $l.worker = [powershell]::Create(); $l.worker.Runspace = $l.runspace
    [void]$l.worker.AddScript($work.ToString()).AddArgument($verb).AddArgument($arg)
    [void]$l.worker.BeginInvoke()
}

function Receive-Work {
    $n = 0; $m = $null; $touched = $false
    while ($n -lt 60 -and $queue.TryDequeue([ref]$m)) {
        $n++
        switch ($m.t) {
            'entries' { Add-Entries $m.items; $n = 60 }   # one batch at a time, so the window stays quick
            'catalog' { Complete-Catalog; $touched = $true }
            'status' { $r = $rowById[$m.id]; $r.State = $m.status; $r.Space = $m.space; $r.Take = $m.take; Set-StateLook $r; $r.Changed(); $script:scanned++; $touched = $true }
            'history' { $script:history = @($m.items); Show-History }
            'step' { Add-Step $m }
            'finished' { Show-Finished $m; $script:disksAt = [DateTime]::MinValue; if ($usageState -ne 'now') { $script:usageState = 'none' } }   # there may be more room now, and other programs running
            'disks' { $script:disks = @($m.items); $script:disksError = ''; if ((Get-DiskTab) -eq 'health') { Show-Disks }; $touched = $true }
            'space' { $script:scan = $m.scan; $script:scanState = 'running'; if ($scanStopped) { $scan.Stop() } }
            'check' { Complete-Check $m }
            'left' { if ($m.of -eq $scan) { $script:left = @($m.items); Show-Space } }
            'twins' { if ($m.of -eq $scan) { $script:twins = $m.twins; Show-Space } else { $m.twins.Stop() } }
            'press' { $script:press = $m.press }
            'pressing' { $script:pressState = 'working' }
            'bin' { Complete-Bin $m }
            'usage' { $script:usage = $m.usage; $script:usageState = 'done'; if ($page -eq 'Use') { Show-Usage; Send-Live $ui.UseText } }
            'end' {
                $l = Get-Lane $m.verb; $l.job = $null; $touched = $true
                if ($m.verb -eq 'scan') { $script:scanTotal = 0; if ((Test-Guide) -and -not @($topics | Where-Object { $_.Open }).Count) { Show-List } }   # now it is known which topics have nothing here
                if ($l.worker) { $l.worker.Dispose(); $l.worker = $null }
                if ($l.waiting.Count) { $next = $l.waiting.Dequeue(); Start-Work $next[0] $next[1] }
            }
            'error' {
                if ($m.verb -in 'apply', 'undo') { Complete-Run 'end.stop'; $ui.RunText.Text = Get-Reason $m.text }
                elseif ($m.verb -eq 'disks') { $script:disksError = Get-Reason $m.text; $touched = $true }
                elseif ($m.verb -eq 'usage') { $script:usageState = 'error'; $script:usageError = Get-Reason $m.text; if ($page -eq 'Use') { Show-Usage } }
                elseif ($m.verb -in 'press', 'pressing') { Complete-Press $m.text }
                elseif ($m.verb -eq 'bin') { $p = @(Get-Picked | ForEach-Object { $_.Id }); Complete-Bin ([pscustomobject]@{ paths = $p; left = $p }) $m.text }
                elseif ($m.verb -in 'left', 'twins') { $script:left = $script:twins = $null; $script:twinsText = ''; $ui.ViewFolders.IsChecked = $true; Show-Space; [void](Show-Dialog (Get-Text 'error') @((Get-Reason $m.text)) (Get-Text 'ok')) }
                elseif ($m.verb -eq 'space') { $script:scanState = 'error'; $script:scanError = Get-Reason $m.text; Show-Space }
                else { [void](Show-Dialog (Get-Text 'error') @($(if ($m.verb -eq 'load') { Get-Text 'error.catalog' }), (Get-Reason $m.text)) (Get-Text 'ok')) }
            }
        }
    }
    if ($touched) { Update-Counts }
}

# ---------- entries ----------

$rows = @(); $loaded = @(); $rowById = @{}; $history = @(); $inList = @(); $scanned = 0; $scanTotal = 0
$levels = 'safe', 'balanced', 'strong', 'extreme', 'optional'

function Set-StateLook($r) {
    $s = $r.State
    if ($s -eq 'unknown' -and $pc.Elevated) { $s = 'unreadable' }
    $r.CanTick = $s -in 'available', 'partial', 'unknown', 'pending'
    $r.StateText = Get-Text "st.$s"
    $r.LevelText = Get-Text $(if ($r.Data.security) { 'securityLevel' } else { $r.Level }); if ($r.CanTick -and $r.Space -ge 1MB) { $r.LevelText = "$($r.LevelText)  $([char]0xB7)  $(Get-Size $r.Space)" }
    $r.Tone = if ($s -eq 'applied') { 'good' } elseif ($s -in 'absent', 'unsupported', 'unreadable', 'pending') { 'dim' } else { '' }
    $r.Icon = [string][char]$(if ($s -eq 'applied') { 0xE73E } else { 0xE738 })
    $r.About = @($r.Title, $r.StateText, $r.LevelText, $r.Desc, $(if ($r.Breaks) { "$($r.BreaksTitle) $($r.Breaks)" }), "$($r.UndoTitle) $($r.Undo)".Trim() | Where-Object { $_ } | ForEach-Object { $_.TrimEnd('.') }) -join '. '
}
function Set-RowText($r) {
    $e = $r.Data
    $r.Title = $e.title.$Lang; $r.Desc = $e.desc.$Lang; $r.Breaks = $e.breaks.$Lang; $r.Undo = $e.undoNote.$Lang
    $r.UndoTitle = if ($e.undo -in 'none', 'partial') { Get-Text "undo.$($e.undo)" } else { '' }
    $r.BreaksTitle = Get-Text $(if ($e.security) { 'risk' } else { 'lose' })
    $r.On = Get-Text 'ticked'; $r.Off = Get-Text 'unticked'
    $r.Find = ConvertTo-Plain "$($r.Title) $($r.Desc) $($e.id)"
    if ($r.Open) { Set-RowDetails $r }
    Set-StateLook $r
}
function Set-RowDetails($r) {
    $v = $r.Data.evidence
    $r.Lines = @($r.Data.actions | ForEach-Object { New-Row @{ Title = Get-ActionText $_ } })
    $r.Proof = "$(Get-Text "proof.$($v.kind)")$(if ($v.note) { " $(Get-Text 'proof.note' $v.note)" })"
    $r.Links = [string[]]@($v.refs | Where-Object { $_ -match '^https?://[^\s"]+$' })
}

function Add-Entries($items) {
    $script:loaded += @(foreach ($e in $items) { $r = New-Object WinshearUi.Row; $r.Id = $e.id; $r.Level = $e.level; $r.State = 'pending'; $r.Data = $e; Set-RowText $r; $rowById[$e.id] = $r; $r })
}
function Complete-Catalog {
    $script:rows = $loaded; Complete-Guide
    Show-Menu
    $script:scanTotal = $rows.Count; $script:scanned = 0
    Start-Work 'scan' @($rows | ForEach-Object { $_.Id })
    foreach ($b in $ui.Presets.Children) { if ($b.IsChecked) { Set-Preset $b.DataContext.Id } }   # chosen before the list was there
    if ($Selection) { Open-Selection $Selection; try { [IO.File]::Delete($Selection) } catch { }; $script:Selection = '' }
}

function Get-Ticked { foreach ($r in $rows) { if ($r.Checked -and $r.CanTick) { $r } } }

function Set-Preset([string]$name) {
    # Only touches entries that belong to a preset: matters of taste and security stay as the person left them.
    $in = $levels[0..$levels.IndexOf($name)]
    foreach ($r in $rows) { if ($r.Level -ne 'optional' -and -not $r.Data.security) { $r.Checked = $r.Level -in $in } }
    Update-Counts
}

function Confirm-Security($r) {
    Show-Dialog (Get-Text 'sec.ask') @($r.Title, $r.Desc, $(if ($r.Breaks) { "$($r.BreaksTitle) $($r.Breaks)" })) (Get-Text 'sec.yes') (Get-Text 'sec.no')
}
function Set-Tick($r, [bool]$on) {
    # $on is what the person just asked for
    if (-not $r.CanTick) { return }
    $r.Checked = $on -and (-not $r.Data.security -or (Confirm-Security $r)); $r.Changed()
    Update-Counts
}

function Save-Selection([string]$file) { [IO.File]::WriteAllText($file, (ConvertTo-Json -InputObject @($rows | Where-Object { $_.Checked } | ForEach-Object { $_.Id }))) }
function Open-Selection([string]$file) {
    # Exact ids only, like the engine: a * in a file ticks nothing.
    try { $ids = @([IO.File]::ReadAllText($file) | ConvertFrom-Json | ForEach-Object { $_ } | Select-Object -Unique); if (@($ids | Where-Object { $_ -isnot [string] }).Count) { throw 'not a list of ids' } }
    catch { [void](Show-Dialog (Get-Text 'error') @((Get-Text 'load.bad')) (Get-Text 'ok')); return }
    foreach ($b in $ui.Presets.Children) { $b.IsChecked = $false }
    foreach ($r in $rows) { $r.Checked = $false }
    $lost = 0
    foreach ($id in $ids) {
        $r = $rowById[$id]
        if (-not $r) { $lost++ } elseif (-not $r.Data.security) { $r.Checked = $true } elseif ($r.CanTick) { $r.Checked = Confirm-Security $r }
    }
    Update-Counts
    if ($lost) { [void](Show-Dialog (Get-Text 'load.done') @((Get-Text 'load.unknown' $lost)) (Get-Text 'ok')) }
}

# ---------- menu and pages ----------

$page = 'Start'; $filling = $false; $from = 'start'

. "$PSScriptRoot\disk.ps1"
. "$PSScriptRoot\usage.ps1"
. "$PSScriptRoot\guide.ps1"

function Show-Menu {
    $keep = if ($ui.Nav.SelectedItem) { $ui.Nav.SelectedItem.Id } elseif ($page -eq 'Start') { 'start' } else { '' }
    $items = @(
        , @('start', (Get-Text 'nav.start'), 'E80F', '')
        if ($rows) {
            , @('guide', (Get-Text 'nav.guide'), 'E82D', '')
            , @('all', (Get-Text 'nav.all'), 'E8FD', '')
            , @('games', (Get-Text 'nav.games'), 'E7FC', '')
            , @('use', (Get-Text 'nav.use'), 'EC4A', '')
            $gap = 'gap'
            foreach ($g in $rows | Where-Object { -not $_.Data.security } | Group-Object { $_.Data.area } | Sort-Object { $_.Group[0].Data.areaTitle.$Lang }) {
                $hex = $texts.icons.($g.Name); if (-not $hex) { $hex = 'E71D' }
                , @("area:$($g.Name)", $g.Group[0].Data.areaTitle.$Lang, $hex, $gap); $gap = ''
            }
            , @('security', (Get-Text 'nav.security'), 'E7BA', 'gap')
        }
        , @('undo', (Get-Text 'nav.undo'), 'E7A7', '')
    ) | ForEach-Object { New-Row @{ Id = $_[0]; Title = $_[1]; About = $_[1]; Icon = [string][char][Convert]::ToInt32($_[2], 16); Header = $_[3]; Tone = $(if ($_[0] -eq 'security') { 'warn' } else { '' }) } }
    $script:filling = $true
    $ui.Nav.ItemsSource = [WinshearUi.Row[]]$items
    Select-Menu $keep
}
function Select-Menu([string]$id) {
    # without opening the page; '' selects nothing
    $script:filling = $true
    $ui.Nav.SelectedIndex = ([string[]]@($ui.Nav.ItemsSource | ForEach-Object { $_.Id })).IndexOf($id)
    $script:filling = $false
}

function Show-Bar {
    # the lists of what can go and of duplicates have a bar of their own
    $bar = if ($page -in 'Review', 'Run') { $page } elseif ($page -eq 'List' -and (Test-Picking)) { 'Space' } else { 'Pick' }
    foreach ($b in 'Pick', 'Space', 'Review', 'Run') { $ui["Bar$b"].Visibility = if ($b -eq $bar) { 'Visible' } else { 'Collapsed' } }
    Update-Meter
}
function Show-Page([string]$name, [switch]$Focus) {
    if ($name -in 'Review', 'Run') { if ($ui.Nav.SelectedItem) { $script:from = $ui.Nav.SelectedItem.Id }; Select-Menu '' }   # not a place in the menu
    $script:page = $name
    foreach ($p in 'Start', 'List', 'Use', 'Review', 'Run', 'Undo') { $ui["Page$p"].Visibility = if ($p -eq $name) { 'Visible' } else { 'Collapsed' } }
    Show-Bar
    if ($Focus) { [void]$ui["Head$name"].Focus() }
}
function Show-Selected {
    switch ($ui.Nav.SelectedItem.Id) { 'start' { Show-Page 'Start' } 'undo' { Show-Page 'Undo' } { $_ -in 'use', 'games' } { Show-Page 'Use'; Show-Usage } default { Show-Page 'List'; Show-List } }
}

function Set-Rows($box, $items) {
    $box.ItemsSource = [WinshearUi.Row[]]@($items)
    if ($box.Items.Count) { $box.SelectedIndex = 0; $box.ScrollIntoView($box.Items[0]) }
}

function Show-List {
    $id = $ui.Nav.SelectedItem.Id; $security = $id -eq 'security'; $all = $id -eq 'all'
    $script:inList = @(foreach ($r in $rows) { if ([bool]$r.Data.security -eq $security -and ($security -or $all -or "area:$($r.Data.area)" -eq $id)) { $r } })
    $ui.HeadList.Text = $ui.Nav.SelectedItem.Title
    [Windows.Automation.AutomationProperties]::SetName($ui.List, $ui.HeadList.Text)
    if ((Show-DiskTab) -ne 'clean') { $ui.Empty.Visibility = 'Collapsed'; Update-ListText; return }
    $terms = @((ConvertTo-Plain $ui.Search.Text).Split(' ') | Where-Object { $_ })
    $guided = $id -eq 'guide'; $ui.List.ItemTemplate = $window.FindResource($(if ($guided) { 'TopicRow' } else { 'EntryRow' }))
    if ($guided) {
        $found = @(Show-Guide $terms); Set-Rows $ui.List $found
        $ui.Empty.Visibility = if ($found) { 'Collapsed' } else { 'Visible' }; $ui.SearchAll.Visibility = 'Visible'; $ui.EmptyText.Text = Get-Text 'empty' $ui.Search.Text
        Update-ListText; Update-Meter; return
    }
    $found = @(foreach ($r in $inList) { $ok = $true; foreach ($t in $terms) { if (-not $r.Find.Contains($t)) { $ok = $false; break } }; if ($ok) { $r } })
    $found = @($found | Sort-Object { if ($all) { $_.Data.areaTitle.$Lang } }, { $levels.IndexOf($_.Level) }, { -not $_.CanTick }, Title)   # what can still be done comes first
    $last = ''
    foreach ($r in $found) {
        $h = if ($all) { $r.Data.areaTitle.$Lang } elseif ($security) { '' } else { Get-Text $r.Level }
        $r.Header = if ($h -ne $last) { $h } else { '' }
        $r.HeaderNote = if ($r.Header -and -not $all) { Get-Text "$($r.Level).note" } else { '' }
        $last = $h; $r.Changed()
    }
    Set-Rows $ui.List $found
    $ui.Empty.Visibility = if ($found) { 'Collapsed' } else { 'Visible' }
    $ui.SearchAll.Visibility = if ($all) { 'Collapsed' } else { 'Visible' }
    $ui.EmptyText.Text = Get-Text 'empty' $ui.Search.Text
    Update-ListText
}
function Update-ListText {
    $t = Get-DiskTab; if ($t -ne 'clean') { $ui.ListText.Text = Get-DiskText $t; return }
    if (Test-Guide) { $ui.ListText.Text = Get-Text 'guide.text'; return }
    $can = 0; $did = 0; foreach ($r in $inList) { if ($r.State -eq 'applied') { $did++ } elseif ($r.CanTick) { $can++ } }
    $ui.ListText.Text = if ($ui.Nav.SelectedItem.Id -eq 'security') { Get-Text 'security.text' } else { Get-Text 'list.text' $can $did }
}

function Update-Counts {
    $n = 0; $by = @{}; $can = 0; $did = 0; $level = @{}; $space = [long]0; $room = @{}
    foreach ($r in $rows) {
        if ($r.State -eq 'applied') { $did++ }
        if (-not $r.CanTick) { continue }
        $can++; if (-not $r.Data.security) { $level[$r.Level]++; $room[$r.Level] += $r.Space }
        if ($r.Checked) { $n++; $space += $r.Space; $k = if ($r.Data.security) { 'security' } else { "area:$($r.Data.area)" }; $by[$k]++ }
    }
    foreach ($i in $ui.Nav.ItemsSource) {
        $c = [string]$by[$i.Id]
        if ($i.StateText -ne $c) { $i.StateText = $c; $i.About = if ($c) { "$($i.Title), $(Get-Count 'pick' $c)" } else { $i.Title }; $i.Changed() }
    }
    $busy = $scanTotal -gt 0 -or -not $rows
    $ui.PickText.Text = if ($n) { "$(Get-Count 'pick' $n)$(if ($space -ge 1MB) { " $([char]0xB7) $(Get-Size $space)" })" } else { Get-Text 'pick.none' }
    $ui.Scan.Visibility = if ($busy) { 'Visible' } else { 'Collapsed' }
    if ($busy) {
        $ui.ScanBar.Maximum = [Math]::Max(1, $scanTotal); $ui.ScanBar.Value = $scanned
        $ui.ScanText.Text = if (-not $rows) { Get-Text 'scan' } else { Get-Text $(if ($scanTotal - $scanned -lt 12) { 'scan.slow' } else { 'scan.n' }) $scanned $scanTotal }
    }
    $ui.GoGuide.IsEnabled = [bool]$rows
    $ui.Review.IsEnabled = $n -gt 0 -and -not $busy
    $ui.Clear.IsEnabled = $n -gt 0; $ui.Save.IsEnabled = $n -gt 0; $ui.Load.IsEnabled = [bool]$rows
    $ui.PcText.Text = if ($busy) { '' } else { Get-Text 'pc' "$(if ($pc.Build -ge 22000) { 11 } else { 10 }) $($pc.Version)" $pc.Build $did $can }
    $c = 0; $g = [long]0
    foreach ($b in $ui.Presets.Children) {
        $p = $b.DataContext; $c += $level[$p.Id]; $g += $room[$p.Id]
        $p.StateText = if ($rows) { "$(Get-Count 'preset' $c)$(if ($g -ge 1MB -and -not $busy) { "`n$(Get-Text 'preset.space' (Get-Size $g))" })" } else { '' }
        $p.About = @($p.Title, $p.Header, $p.StateText, "$(Get-Text 'gain'): $($p.Desc)", "$(Get-Text 'lose.short'): $($p.Breaks)" | Where-Object { $_ }) -join '. '
        $p.Changed()
    }
    if ($page -eq 'List') { Update-ListText } elseif ($page -eq 'Review') { Update-Facts }
    if (Test-Guide) { Update-Guide }
    Update-Meter
}

function Set-Language([string]$to) {
    $script:Lang = $to; $script:words = @{}
    foreach ($p in $texts.$to.PSObject.Properties) { $t = ([string]$p.Value).Replace('{app}', $appName); $script:words[$p.Name] = $t; $window.Resources["s.$($p.Name)"] = $t }
    $window.Resources['s.app'] = $appName; $window.Language = [Windows.Markup.XmlLanguage]::GetLanguage($to); [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo($(if ($to -eq 'es') { 'es-ES' } else { 'en-US' }))
    $ui.NoticeText.Text = Get-Text $(if ($readOnly) { 'notice.readonly' } else { 'notice.user' })
    Update-VersionNotice
    if ($pcWarning) { $ui.NoticeText.Text = "$(Get-Reason $pcWarning) $(if ($readOnly -or -not $pc.Elevated) { $ui.NoticeText.Text })".Trim() }
    $i = 0
    foreach ($b in $ui.Presets.Children) {
        $l = $levels[$i++]; $kept = 16 - $texts.presets.$l
        $b.DataContext = [WinshearUi.Row](New-Row @{ Id = $l; Title = Get-Text $l; Desc = Get-Text "$l.gain"; Breaks = Get-Text "$l.lose"; Header = $(if ($l -eq 'balanced') { Get-Text 'suggested' } else { '' })
            Kept = Get-Tiles (0..($kept - 1)) 4 9 12 0.5; Gone = Get-Tiles ($kept..15) 4 9 12 0.5 })
    }
    foreach ($r in $rows) { Set-RowText $r }
    Show-Menu; Show-History; Update-Counts
    if ($page -eq 'List') { Show-List } elseif ($page -eq 'Review') { Show-Review } elseif ($page -eq 'Run') { Select-Menu 'start'; Show-Selected }
}

# ---------- before applying ----------

function Show-Review {
    $names = 'none', 'security', 'lose', 'partial', 'rest'
    $group = { if ($_.Data.undo -eq 'none') { 0 } elseif ($_.Data.security) { 1 } elseif ($_.Breaks) { 2 } elseif ($_.Data.undo -eq 'partial') { 3 } else { 4 } }
    $sorted = @(Get-Ticked | Sort-Object $group, { $_.Data.area }, Title); $last = ''
    foreach ($r in $sorted) {
        $g = $names[($r | ForEach-Object $group)]; $new = $g -ne $last; $last = $g
        $r.Header = if ($new) { Get-Text "group.$g" } else { '' }; $r.HeaderNote = if ($new) { Get-Text "group.$g.note" } else { '' }
        $r.Open = $false; $r.Changed()
    }
    Set-Rows $ui.ReviewList $sorted
    Show-Page 'Review' -Focus; Update-Facts
}
function Get-Restart($values) { foreach ($v in 'reboot', 'signout', 'explorer') { if ($v -in $values) { return $v } }; 'none' }
function Update-Facts {
    $t = @(Get-Ticked); $n = $t.Count
    $lose = @($t | Where-Object { $_.Breaks }).Count; $none = @($t | Where-Object { $_.Data.undo -eq 'none' }).Count; $part = @($t | Where-Object { $_.Data.undo -eq 'partial' }).Count
    $facts = @(
        , @(0xE8FD, '', (Get-Count 'fact.count' $n))
        if ($lose) { , @(0xE7BA, 'warn', (Get-Count 'fact.lose' $lose)) } else { , @(0xE73E, 'good', (Get-Text 'fact.lose.none')) }
        if ($none + $part) { , @(0xE7A7, 'warn', (@($(if ($none) { Get-Text 'fact.undo.none' $none }), $(if ($part) { Get-Text 'fact.undo.part' $part }) | Where-Object { $_ }) -join '. ')) } else { , @(0xE7A7, 'good', (Get-Text 'fact.undo.all')) }
        if (($g = ($t | Measure-Object Space -Sum).Sum) -ge 1MB) { , @(0xEDA2, 'good', (Get-Text 'fact.space' (Get-Size $g))) }
        , @(0xE777, '', (Get-Text "fact.$(Get-Restart @($t | ForEach-Object { $_.Data.restart }))"))
    )
    $ui.Facts.ItemsSource = [WinshearUi.Row[]]@($facts | ForEach-Object { New-Row @{ Icon = [string][char]$_[0]; Tone = $_[1]; Title = $_[2] } })
    $ui.Apply.Content = if ($readOnly -or $pc.Elevated) { Get-Count 'apply' $n } else { Get-Text 'elevate' }
    $ui.Apply.IsEnabled = $n -gt 0 -and -not $readOnly
    $ui.Point.IsEnabled = $pc.Elevated -and -not $readOnly
}

function Restart-Elevated {
    # The new window starts with the same ticks. Never with WINSHEAR_NO_APPLY set: an elevated process would lose it.
    if ($readOnly) { return }
    $f = Join-Path ([IO.Path]::GetTempPath()) "winshear-$([guid]::NewGuid().ToString('N')).json"
    Save-Selection $f
    try { Start-Process "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -Verb RunAs -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$self`" -Lang $Lang -Selection `"$f`"" }
    catch { [IO.File]::Delete($f); [void](Show-Dialog (Get-Text 'elevate') @((Get-Text 'elevate.no')) (Get-Text 'ok')); return }
    $window.Close()
}

# ---------- applying, undoing, results ----------

$running = $null; $results = $null; $restart = 'none'; $force = @(); $forget = @(); $forced = $false

function Start-Run([string]$verb) {
    # shows the page; the caller starts the work
    $script:running = $verb; $script:restart = 'none'; $script:force = @(); $script:forget = @()
    $script:results = New-Object 'Collections.ObjectModel.ObservableCollection[WinshearUi.Row]'; $ui.RunList.ItemsSource = $results
    $ui.HeadRun.Text = Get-Text "run.$verb"; $ui.RunText.Text = Get-Text 'run.prepare'; $ui.RunBar.Value = 0; $ui.RunBar.Visibility = 'Visible'
    $ui.RunSum.ItemsSource = $null; [Windows.Automation.AutomationProperties]::SetHelpText($ui.HeadRun, '')
    foreach ($b in 'Note', 'Restart', 'Manual', 'Done', 'GoUndo', 'Force') { $ui[$b].Visibility = 'Collapsed' }; $ui.WaitText.Text = Get-Text $(if ($verb -eq 'undo') { 'wait.undo' } else { 'wait' }); $ui.WaitText.Visibility = 'Visible'
    $ui.Nav.IsEnabled = $false; $ui.Language.IsEnabled = $false
    Show-Page 'Run' -Focus
}

# status -> group, tone, icon
$looks = @{
    applied = 'res.done', 'good', 0xE73E; partial = 'res.failed', 'warn', 0xE7BA; failed = 'res.failed', 'bad', 0xE711; already = 'res.same', 'dim', 0xE73E; absent = 'res.same', 'dim', 0xE738; unsupported = 'res.same', 'dim', 0xE738
    restored = 'res.restored', 'good', 0xE73E; same = 'res.same', 'dim', 0xE73E; changed = 'res.changed', 'warn', 0xE72E
    manual = 'res.manual', 'warn', 0xE77B; dropped = 'res.dropped', 'dim', 0xE77B
}
function New-Line([string]$text, [string]$what) {
    # Links become buttons under the text; one that ends the text is not said twice.
    $link = 'https://[^\s"]*[^\s".,;:)]'
    New-Row @{ Title = $text -replace "\s*$link$"; Desc = $what; About = $text; Links = [string[]]@([regex]::Matches($text, $link) | ForEach-Object { $_.Value }) }
}
function ConvertTo-ResultRow($res, [string]$verb) {
    if ($verb -eq 'apply') { $id = $res.Id; $status = $res.Status; $problems = @($res.Details | Where-Object { $_.Error }) }
    else { $id = $res.Entry; $status = switch ($res.Status) { 'already' { 'same' } 'changed-since' { 'changed' } 'manual' { if ($forced) { 'dropped' } else { 'manual' } } default { $_ } }; $problems = @($res | Where-Object { $_.Error }) }
    $l = $looks[$status]; $r = $rowById[$id]
    $row = New-Row @{ Id = $id; Title = $(if ($r) { $r.Title } else { $id }); State = $status; StateText = Get-Text "r.$status"; Level = $l[0]; Tone = $l[1]; Icon = [string][char]$l[2] }
    $row.Lines = @(
        foreach ($p in $problems) { New-Line (Get-Reason $p.Error) (Get-ActionText $p.Action) }
        foreach ($n in @($res.Notes | Where-Object { $_ } | ForEach-Object { Get-Reason $_ } | Select-Object -Unique)) { New-Line $n }
    )
    $row.About = (@($row.Title, $row.StateText) + @($row.Lines | ForEach-Object { $_.About })) -join '. '
    $row
}

function Add-Step($m) {
    $ui.RunBar.Maximum = [Math]::Max(1, $m.of)
    if ($m.n -eq 0) { $ui.RunText.Text = Get-Text 'run.point' }
    elseif ($m.res) { $results.Insert(0, (ConvertTo-ResultRow $m.res $m.verb)); $ui.RunBar.Value = $m.n; $ui.RunText.Text = Get-Text 'run.n' $m.n $m.of }
    else { $ui.RunText.Text = Get-Text 'run.now' $m.n $m.of $rowById[$m.id].Title }
}

function Show-Finished($m) {
    $all = @($m.results | Where-Object { $_ } | ForEach-Object { ConvertTo-ResultRow $_ $m.verb })
    if ($m.verb -eq 'undo') {
        # The engine answers per setting; a person thinks per change. The worst thing that happened to it counts.
        $rank = 'failed', 'manual', 'dropped', 'changed', 'restored', 'same'
        $all = @($all | Group-Object Id | ForEach-Object { $g = @($_.Group | Sort-Object { $rank.IndexOf($_.State) }); $g[0].Lines = @($g | ForEach-Object { $_.Lines }); $g[0] })
        $script:force = @($m.results | Where-Object { $_.Status -eq 'changed-since' } | ForEach-Object { $_.Entry } | Select-Object -Unique)
        # The engine closes these with -Force, which would also overwrite what something else changed: such an entry only gets the other button.
        if (-not $forced) { $script:forget = @($m.results | Where-Object { $_.Status -eq 'manual' -and $_.Entry -notin $force } | ForEach-Object { $_.Entry } | Select-Object -Unique) }
        $values = @($m.results | Where-Object { $_.Status -eq 'restored' -and $rowById[$_.Entry] } | ForEach-Object { $rowById[$_.Entry].Data.restart })
    } else { $values = @($m.results | ForEach-Object { $_.Restart }) }
    if ($m.verb -eq 'apply') { foreach ($b in $ui.Presets.Children) { $b.IsChecked = $false } }   # the next round starts clean
    $order = 'res.failed', 'res.manual', 'res.changed', 'res.done', 'res.restored', 'res.dropped', 'res.same'
    $all = @($all | Sort-Object { $order.IndexOf($_.Level) }, Title); $last = ''; $n = @{}
    foreach ($r in $all) {
        $n[$r.Level]++
        if ($r.Level -ne $last) { $last = $r.Level; $r.Header = Get-Text $last; if ($last -in 'res.failed', 'res.manual', 'res.changed', 'res.dropped') { $r.HeaderNote = Get-Text "$last.note" } }
    }
    # Tone: 'bad' sorts before 'warn'
    $sum = @(foreach ($g in $order) { if ($n[$g]) { $worst = @($all | Where-Object { $_.Level -eq $g } | Sort-Object Tone)[0]; New-Row @{ Title = "$($n[$g])"; Desc = Get-Text $g.Replace('res.', 'sum.'); Icon = $worst.Icon; Tone = $worst.Tone } } })
    $note = @($m.warnings | ForEach-Object { Get-Reason $_ }) -join "`n"
    [Windows.Automation.AutomationProperties]::SetHelpText($ui.HeadRun, (@($sum | ForEach-Object { "$($_.Desc): $($_.Title)" }) + $note -join '. '))   # said with the title, which takes the focus
    Complete-Run $(if ($n['res.failed']) { 'end.bad' } elseif ($n['res.manual']) { 'end.manual' } elseif ($n['res.changed']) { 'end.left' } elseif ($n['res.done'] + $n['res.restored'] + $n['res.dropped']) { 'end.ok' } else { 'end.none' })
    $ui.RunText.Text = ''; $ui.RunSum.ItemsSource = [WinshearUi.Row[]]$sum
    if ($note) { $ui.Note.Visibility = 'Visible'; $ui.NoteText.Text = $note }
    Set-Rows $ui.RunList $all
    $script:restart = Get-Restart $values
    if ($restart -ne 'none') { $ui.Restart.Visibility = 'Visible'; $ui.RestartText.Text = Get-Text "restart.$restart"; $ui.RestartNow.Content = Get-Text $(if ($restart -eq 'reboot') { 'restart.now' } else { 'signout.now' }) }
    if ($force) { $ui.Force.Visibility = 'Visible'; $ui.Force.Content = Get-Count 'force' $force.Count }
    if ($forget) { $ui.Manual.Visibility = 'Visible'; $ui.ManualText.Text = Get-Count 'manual' $forget.Count }
    # What was done is no longer pending; look again at everything that was touched.
    $ids = @($all | Where-Object { $rowById[$_.Id] } | ForEach-Object { if ($_.Level -in 'res.done', 'res.restored') { $rowById[$_.Id].Checked = $false }; $_.Id })
    if ($ids -and -not $Capture) { $script:scanTotal = $ids.Count; $script:scanned = 0; Start-Work 'scan' $ids }
}
function Complete-Run([string]$title) {
    $script:running = $null
    $ui.HeadRun.Text = Get-Text $title; $ui.RunBar.Visibility = 'Collapsed'; $ui.WaitText.Visibility = 'Collapsed'
    $ui.Done.Visibility = 'Visible'; Show-GoUndo
    $ui.Nav.IsEnabled = $true; $ui.Language.IsEnabled = $true
    [void]$ui.HeadRun.Focus()   # screen readers say the outcome
}

function Show-GoUndo { $ui.GoUndo.Visibility = if ($history -and -not $running) { 'Visible' } else { 'Collapsed' } }   # clean-ups leave nothing there
function Show-History {
    $culture = [Globalization.CultureInfo]::GetCultureInfo($Lang); $i = 0
    $items = @(foreach ($h in $history) {
        $when = [DateTime]::Parse($h.Time, [Globalization.CultureInfo]::InvariantCulture).ToString($(if ($Lang -eq 'es') { "d 'de' MMMM 'de' yyyy, H:mm" } else { 'MMMM d, yyyy, h:mm tt' }), $culture)
        $row = New-Row @{ Id = $h.Run; Title = $when; Desc = Get-Count 'undo.runDesc' $h.Changes; StateText = Get-Text $(if ($i++) { 'undo.runLater' } else { 'undo.run' }); Data = $h }
        $row.Lines = @($h.Entries | ForEach-Object { New-Row @{ Id = $_; Title = $(if ($rowById[$_]) { $rowById[$_].Title } else { $_ }) } })
        $row.About = "$when. $($row.Desc)"; $row
    })
    Set-Rows $ui.UndoList $items
    $ui.UndoAll.Visibility = if ($items) { 'Visible' } else { 'Collapsed' }
    $ui.UndoText.Text = Get-Text $(if ($items) { 'undo.text' } else { 'undo.empty' })
    Show-GoUndo
}
function Start-Undo([string]$title, [string[]]$text, [hashtable]$what, [string]$yes) {
    if ($readOnly) { [void](Show-Dialog $title @((Get-Text 'notice.readonly')) (Get-Text 'ok')) }
    elseif (-not $pc.Elevated) { if (Show-Dialog $title @((Get-Text 'notice.user')) (Get-Text 'elevate') (Get-Text 'cancel')) { Restart-Elevated } }
    elseif (Show-Dialog $title $text $yes (Get-Text 'cancel')) { $script:forced = [bool]$what.force; Start-Run 'undo'; Start-Work 'undo' $what }
}
function Get-UndoText($row) {
    $later = @($history | Where-Object { $_.Run -gt $row.Id })
    Get-Count 'undo.ask.text' ($row.Data.Changes + ($later | Measure-Object Changes -Sum).Sum)
    if ($later) { Get-Count 'undo.ask.later' $later.Count }
}

# ---------- what the person does ----------

$ui.Nav.add_SelectionChanged({ if (-not $filling -and $ui.Nav.SelectedItem) { $script:filling = $true; $ui.Search.Text = ''; $script:filling = $false; Show-Selected } })
$ui.Language.add_Click({ Set-Language $(if ($Lang -eq 'es') { 'en' } else { 'es' }) })
$ui.Search.add_TextChanged({ $ui.SearchHint.Visibility = if ($ui.Search.Text) { 'Collapsed' } else { 'Visible' }; if (-not $filling) { Show-List } })
$ui.SearchAll.add_Click({ Select-Menu 'all'; Show-List; [void]$ui.Search.Focus() })
foreach ($b in $ui.Presets.Children) { $b.add_Click({ param($s) Set-Preset $s.DataContext.Id }) }

function Switch-Row($d) { if ($d.Data.evidence) { Set-RowDetails $d }; $d.Open = -not $d.Open }
$onClick = [Windows.RoutedEventHandler] {
    param($list, $e)
    $b = $e.OriginalSource; $d = $b.DataContext
    if ($b -is [Windows.Controls.CheckBox]) { if ($list -eq $ui.SpaceList) { Set-SpacePick $d ([bool]$b.IsChecked) } else { Set-Tick $d ([bool]$b.IsChecked) }; return }
    switch ([string]$b.Tag) {
        'fold' { Switch-Row $d }
        { $_ -like 'topic-*' } { Set-Topic $d $_.Substring(6) }
        # Through Explorer, so the browser does not inherit administrator rights.
        'link' { Start-Program 'explorer.exe' "`"$d`"" }
        'undo-run' { Start-Undo (Get-Text 'undo.ask') @(Get-UndoText $d) @{ run = $d.Id } (Get-Text 'undo.yes') }
        'check' { Start-Check $d }
        'enter' { Enter-Folder $d }
        'open' { Open-Explorer $d }
        'undo-one' { Start-Undo (Get-Text 'undo.askOne') @($d.Title) @{ only = @($d.Id) } (Get-Text 'undo.yes') }
    }
}
$onKey = {
    param($list, $e)
    if ($e.OriginalSource -isnot [Windows.Controls.ListBoxItem]) { return }
    $d = $e.OriginalSource.DataContext
    if ($e.Key -eq 'Space' -and $list -ne $ui.UndoList) { Set-Tick $d (-not $d.Checked); $e.Handled = $true }
    elseif ($e.Key -eq 'Return' -and $list -ne $ui.RunList) { Switch-Row $d; $e.Handled = $true }
}
foreach ($l in $ui.List, $ui.ReviewList, $ui.UndoList, $ui.RunList, $ui.DiskList, $ui.SpaceList) {
    $l.AddHandler([Windows.Controls.Primitives.ButtonBase]::ClickEvent, $onClick)
    if ($l -notin $ui.DiskList, $ui.SpaceList) { $l.add_PreviewKeyDown($onKey) }
    # The row being used is the current one, so Tab stays inside it.
    $l.add_GotKeyboardFocus({ param($s, $e) $d = $e.OriginalSource.DataContext; if ($d -is [WinshearUi.Row] -and $s.SelectedItem -ne $d -and $s.Items.Contains($d)) { $s.SelectedItem = $d } })
}

foreach ($b in $ui.UseTabs.Children) { $b.add_Click({ param($s) $script:useTab = [string]$s.Tag; Show-Usage }) }
$ui.UseGo.add_Click({ if ($useTab -eq 'startup') { Start-Program 'explorer.exe' 'ms-settings:startupapps' } elseif ($useTab -eq 'games') { Select-Menu 'guide'; Show-Selected; $ui.Search.Text = @($topics | Where-Object Id -eq 'topic:fps')[0].Title; [void]$ui.HeadList.Focus() } else { Start-Usage } })
foreach ($b in $ui.DiskTabs.Children) { $b.add_Click({ param($s) $script:tab = [string]$s.Tag; Show-List }) }
$ui.ScanGo.add_Click({ if ($scanState -in 'starting', 'running') { Stop-Scan } else { Start-Scan } })
foreach ($n in 'ViewFolders', 'ViewFiles', 'ViewLeft', 'ViewTwins') { $ui[$n].add_Click({ Show-Space }) }
$ui.PickAll.add_Click({ Set-SpacePicks }); $ui.BinGo.add_Click({ Start-Bin }); $ui.PressGo.add_Click({ Start-Press }); $ui.SpaceAdminGo.add_Click({ Restart-Elevated })
$ui.Crumbs.AddHandler([Windows.Controls.Primitives.ButtonBase]::ClickEvent, [Windows.RoutedEventHandler] { param($s, $e) Exit-Folder $e.OriginalSource.DataContext.Data })
$ui.SpaceList.add_PreviewKeyDown({
    param($s, $e)
    if ($e.Key -eq 'Back') { Exit-Folder ($trail.Count - 2); $e.Handled = $true }
    elseif ($e.Key -eq 'Space' -and $e.OriginalSource -is [Windows.Controls.ListBoxItem] -and $e.OriginalSource.DataContext.Level -eq 'pick') { $d = $e.OriginalSource.DataContext; Set-SpacePick $d (-not $d.Checked); $e.Handled = $true }
    elseif ($e.Key -eq 'Return' -and $e.OriginalSource -is [Windows.Controls.ListBoxItem]) { Enter-Folder $e.OriginalSource.DataContext; $e.Handled = $true }
})

$ui.Clear.add_Click({ foreach ($b in $ui.Presets.Children) { $b.IsChecked = $false }; foreach ($r in $rows) { $r.Checked = $false }; Update-Counts })
$ui.Save.add_Click({ $d = New-Object Microsoft.Win32.SaveFileDialog; $d.Filter = "$(Get-Text 'file')|*.json"; $d.FileName = Get-Text 'file.name'; if ($d.ShowDialog($window)) { Save-Selection $d.FileName } })
$ui.Load.add_Click({ $d = New-Object Microsoft.Win32.OpenFileDialog; $d.Filter = "$(Get-Text 'file')|*.json"; if ($d.ShowDialog($window)) { Open-Selection $d.FileName } })
$ui.Review.add_Click({ Show-Review })
$ui.GoGuide.add_Click({ Select-Menu 'guide'; Show-Selected; [void]$ui.HeadList.Focus() })
$ui.Back.add_Click({ Select-Menu $from; Show-Selected })
$ui.Elevate.add_Click({ Restart-Elevated })
$ui.Apply.add_Click({
    if ($readOnly) { return }
    if (-not $pc.Elevated) { Restart-Elevated; return }
    $ids = @(Get-Ticked | ForEach-Object { $_.Id }); if (-not $ids) { return }
    Start-Run 'apply'; Start-Work 'apply' @{ ids = $ids; point = [bool]$ui.Point.IsChecked }
})
$ui.Done.add_Click({ Select-Menu 'start'; Show-Page 'Start' -Focus })
$ui.GoUndo.add_Click({ Select-Menu 'undo'; Show-Page 'Undo' -Focus })
$ui.Force.add_Click({ Start-Undo (Get-Text 'force.title') @((Get-Text 'force.text'), $(if ($results | Where-Object { $_.State -eq 'manual' -and $_.Id -in $force }) { Get-Text 'force.manual' })) @{ only = $force; force = $true } (Get-Count 'force' $force.Count) })
$ui.Forget.add_Click({ Start-Undo (Get-Text 'forget.title') @((Get-Text 'forget.text')) @{ only = $forget; force = $true } (Get-Text 'forget') })
$ui.UndoAll.add_Click({ Start-Undo (Get-Text 'undo.askAll') @((Get-Text 'undo.askAll.text')) @{} (Get-Text 'undo.yes') })
$ui.RestartNow.add_Click({
    $what = if ($restart -eq 'reboot') { 'restart' } else { 'signout' }
    if (Show-Dialog (Get-Text "$what.ask") @((Get-Text 'restart.save')) (Get-Text "$what.now") (Get-Text 'cancel')) {
        $how = if ($what -eq 'restart') { '/r', '/t', '0' } else { , '/l' }
        & "$env:SystemRoot\System32\shutdown.exe" $how
    }
})
$window.add_PreviewKeyDown({ param($s, $e) if ($e.Key -eq 'F' -and [Windows.Input.Keyboard]::Modifiers -eq 'Control' -and $page -eq 'List' -and $ui.SearchBox.IsVisible) { [void]$ui.Search.Focus(); $e.Handled = $true } })
$window.add_Closing({ param($s, $e) if ($running -or $binning -or $pressState -in 'starting', 'working') { $e.Cancel = $true; [void](Show-Dialog (Get-Text 'wait.title') @((Get-Text 'wait.text')) (Get-Text 'ok')) } else { $control.Stop = $true } })
$window.Dispatcher.add_UnhandledException({
    param($s, $e)
    $e.Handled = $true
    if ($Capture) { $script:broken++; [Console]::Error.WriteLine("$($e.Exception)`n$($e.Exception.ErrorRecord.ScriptStackTrace)") }
    else { [void](Show-Dialog (Get-Text 'error') @((Get-Reason $e.Exception.Message)) (Get-Text 'ok')) }
})

# ---------- new versions ----------

# Asks GitHub once, when the window opens, in a runspace of its own: a slow network must not hold the window up. No answer, no notice.
# Nothing is downloaded until the person presses the button. WINSHEAR_NO_UPDATE_CHECK=1 stops the question.
function Start-VersionCheck {
    $script:asking = [powershell]::Create().AddScript({
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072   # TLS 1.2
        $w = New-Object Net.WebClient; $w.Headers['User-Agent'] = 'winshear'; $w.DownloadString('https://api.github.com/repos/Joansitoh/winshear/releases/latest')
    })
    $script:answer = $asking.BeginInvoke()
}
function Receive-Version {
    if (-not $asking -or -not $answer.IsCompleted) { return }
    $text = try { "$($asking.EndInvoke($answer))" } catch { '' }; $asking.Dispose(); $script:asking = $null
    if ($text -match '"tag_name":\s*"v(\d+\.\d+\.\d+)"') { $script:newest = [version]$Matches[1]; Update-VersionNotice }
}
function Update-VersionNotice {
    $new = $newest -and $newest -gt $version; $ui.Update.Visibility = if ($new) { 'Visible' } else { 'Collapsed' }; if (-not $new) { return }
    $ui.UpdateText.Text = Get-Text 'update.new' $newest $version; $ui.UpdateGo.Content = Get-Text $(if ($installed) { 'update.go' } else { 'update.page' })
}
$ui.UpdateGo.add_Click({
    if (-not $installed) { Start-Program 'explorer.exe' '"https://github.com/Joansitoh/winshear/releases/latest"'; return }
    if (@(Get-Ticked).Count -and -not (Show-Dialog (Get-Text 'update.ask') @((Get-Text 'update.text')) (Get-Text 'update.go') (Get-Text 'cancel'))) { return }
    $window.Close(); $script:updating = -not $window.IsVisible   # it stays open while something is being changed
})

# ---------- capture ----------

function Wait-Ui([scriptblock]$until, [int]$max = 40) {
    # lets the window live until the condition holds
    $end = [DateTime]::Now.AddSeconds($max)
    do {
        $f = New-Object Windows.Threading.DispatcherFrame
        [void]$window.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::ContextIdle, [Action] { $f.Continue = $false })
        [Windows.Threading.Dispatcher]::PushFrame($f)
        if (& $until) { return }
        Start-Sleep -Milliseconds 15
    } while ([DateTime]::Now -lt $end)
    throw "Timed out waiting for: $until"
}
function Save-Picture([string]$name, $visual = $ui.Root, [double]$scale = 1.25) {
    Wait-Ui { $true }; Wait-Ui { $true }
    $b = New-Object Windows.Media.Imaging.RenderTargetBitmap ([int]($visual.ActualWidth * $scale)), ([int]($visual.ActualHeight * $scale)), (96 * $scale), (96 * $scale), ([Windows.Media.PixelFormats]::Pbgra32)
    $b.Render($visual)
    $p = New-Object Windows.Media.Imaging.PngBitmapEncoder; $p.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($b))
    $s = [IO.File]::Create((Join-Path $Capture "$name.png")); try { $p.Save($s) } finally { $s.Close() }
}
function Save-Dialog([string]$name, $w) {
    $w.WindowStartupLocation = 'Manual'; $w.Left = -20000; $w.Top = 0; $w.ShowActivated = $false; $w.Show()
    $c = $w.Content; $w.Content = $null; $g = New-Object Windows.Controls.Grid; $g.SetResourceReference([Windows.Controls.Panel]::BackgroundProperty, 'Bg'); [void]$g.Children.Add($c); $w.Content = $g
    Save-Picture $name $g; $w.Close()
}
function New-FakeResult($r, [string]$status, [string]$why, [string]$note) {
    $bad = $status -in 'failed', 'partial'
    [pscustomobject]@{ Id = $r.Id; Status = $status; Details = @([pscustomobject]@{ Action = $r.Data.actions[0]; State = 'x'; Error = $(if ($bad) { $why }) }); Notes = @($note); Restart = $(if ($status -eq 'applied') { $r.Data.restart } else { 'none' }) }
}
function Save-Tour([string]$tag) {
    # one language, one look
    foreach ($b in $ui.Presets.Children) { $b.IsChecked = $b.DataContext.Id -eq 'balanced' }; Set-Preset 'balanced'
    Select-Menu 'start'; Show-Selected; Save-Picture "$tag-1-start"
    Test-GuidePage; Set-Preset 'balanced'; Select-Menu 'guide'; Show-Selected; Save-Picture "$tag-1b-guide"
    $t = @($ui.List.Items | Where-Object { $_.Id -eq 'topic:edge' })[0]; Set-Topic $t 'hard'; Switch-Row $t; Save-Picture "$tag-1c-guide-open"; Switch-Row $t
    $ui.Search.Text = Get-Text 'guide.try'; Save-Picture "$tag-1d-guide-search"; $ui.Search.Text = ''; Set-Preset 'balanced'
    Select-Menu 'area:apps'; Show-Selected; Save-Picture "$tag-2-area"
    Select-Menu 'area:telemetry'; Show-Selected; Switch-Row $ui.List.Items[0]; Save-Picture "$tag-3-details"; $ui.List.Items[0].Open = $false
    Select-Menu 'security'; Show-Selected; Save-Picture "$tag-4-security"
    Save-Dialog "$tag-5-confirm" (New-Dialog (Get-Text 'sec.ask') @($ui.List.Items[0].Title, $ui.List.Items[0].Desc, "$($ui.List.Items[0].BreaksTitle) $($ui.List.Items[0].Breaks)") (Get-Text 'sec.yes') (Get-Text 'sec.no'))
    Set-Preset 'strong'; Show-Review; Save-Picture "$tag-6-review"; Set-Preset 'balanced'

    $t = @(Get-Ticked); $i = 0
    $fake = @(foreach ($r in $t) {
        $i++
        if ($i -eq 4) { New-FakeResult $r 'failed' 'The change did not take: Windows or another program keeps the previous value.' }
        elseif ($i -eq 9) { New-FakeResult $r 'partial' 'Its current state cannot be read, so it is left alone.' }
        elseif ($i -eq 6) { New-FakeResult $r 'applied' '' 'DiagTrack: takes effect after a restart' }
        elseif ($i % 11 -eq 0) { New-FakeResult $r 'already' } else { New-FakeResult $r 'applied' }
    })
    $real = $script:history
    $script:history = @(
        [pscustomobject]@{ Run = '20261224-174630'; Time = '2026-12-24T17:46:30'; Changes = 12; Entries = @($t[0..4] | ForEach-Object { $_.Id }) }
        [pscustomobject]@{ Run = '20261203-091200'; Time = '2026-12-03T09:12:00'; Changes = 1; Entries = @($t[7].Id) }
        [pscustomobject]@{ Run = '20261118-201500'; Time = '2026-11-18T20:15:00'; Changes = 64; Entries = @($t[10..30] | ForEach-Object { $_.Id }) }
    )
    Start-Run 'apply'
    for ($n = 1; $n -le 14; $n++) { Add-Step ([pscustomobject]@{ verb = 'apply'; n = $n; of = $t.Count; id = $fake[$n - 1].Id; res = $fake[$n - 1] }) }
    Save-Picture "$tag-7-applying"
    Show-Finished ([pscustomobject]@{ verb = 'apply'; results = $fake; warnings = @('No restore point: ... SystemRestorePointCreationFrequency ...') }); Save-Picture "$tag-8-results"

    Show-History; $ui.UndoList.Items[0].Open = $true; Select-Menu 'undo'; Show-Selected; Save-Picture "$tag-9-undo"
    Save-Dialog "$tag-10-undo-confirm" (New-Dialog (Get-Text 'undo.ask') @(Get-UndoText $ui.UndoList.Items[2]) (Get-Text 'undo.yes') (Get-Text 'cancel'))
    $script:forced = $false; Start-Run 'undo'; Add-Step ([pscustomobject]@{ verb = 'undo'; n = 3; of = 12; id = $t[3].Id; res = $null }); Save-Picture "$tag-10b-undoing"
    $i = 0
    Show-Finished ([pscustomobject]@{ verb = 'undo'; warnings = @(); results = @(foreach ($r in $t[0..9]) { $i++
        $s = if ($i -in 2, 5) { 'changed-since' } elseif ($i -eq 8) { 'already' } elseif ($i -in 3, 7) { 'manual' } else { 'restored' }
        [pscustomobject]@{ Entry = $r.Id; Action = $r.Data.actions[0]; Status = $s; Error = $(switch ($i) { { $_ -in 2, 5 } { 'Something else changed it after winshear did, so it is left alone.' }; 3 { $manual[0] }; 7 { $manual[1] } }); Notes = @() } }) })
    Save-Picture "$tag-11-undone"
    if ($forget.Count -ne 2 -or $ui.Manual.Visibility -ne 'Visible') { throw 'What only the person can do is not offered' }
    Save-Dialog "$tag-12-forget-confirm" (New-Dialog (Get-Text 'forget.title') @(Get-Text 'forget.text') (Get-Text 'forget') (Get-Text 'cancel'))
    $script:forced = $true; Start-Run 'undo'
    Show-Finished ([pscustomobject]@{ verb = 'undo'; warnings = @(); results = @(foreach ($n in 0, 1) { [pscustomobject]@{ Entry = $t[$n].Id; Action = $t[$n].Data.actions[0]; Status = 'manual'; Error = $manual[$n]; Notes = @() } }) })
    Save-Picture "$tag-13-forgotten"
    if ($forget -or $ui.Manual.Visibility -eq 'Visible') { throw 'It still asks about what was just taken off the list' }
    $script:forced = $false
    $script:history = $real; Show-History; Save-DiskTour $tag; Save-UseTour $tag; Select-Menu 'start'; Show-Selected
}
$manual = 'Clipchamp.Clipchamp: the Store could not install it (code 5). Link: https://apps.microsoft.com/detail/9P1J8S7CCWWT', 'Microsoft.549981C3F5F10: its files are gone and it is not in the Store. It comes back with a Windows repair install.'
function Test-SavedList {
    # Exact ids are ticked, also those that cannot be undone; each one that lowers security asks first; a * ticks nothing.
    $can = @($rows | Where-Object { $_.CanTick })
    $safe = @($can | Where-Object { -not $_.Data.security -and $_.Data.undo -eq 'full' })[0].Id; $none = @($can | Where-Object { -not $_.Data.security -and $_.Data.undo -eq 'none' })[0].Id; $risky = @($can | Where-Object { $_.Data.security })[0..1].Id
    $file = Join-Path $Capture 'list.json'; $script:asked = @()
    $want = @($safe, $none) + $risky | Sort-Object
    [IO.File]::WriteAllText($file, (ConvertTo-Json (@('*', 'security.*', $safe, $none) + $risky)))
    Open-Selection $file
    $got = @($rows | Where-Object { $_.Checked } | ForEach-Object { $_.Id } | Sort-Object)
    if ("$got" -ne "$want" -or $want.Count -ne 4) { throw "A saved list ticked '$got' instead of '$want'" }
    if (@($asked -eq (Get-Text 'sec.ask')).Count -ne 2) { throw 'A saved list did not ask about each entry that lowers security' }
    Save-Selection $file; $ui.Clear.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent))); Open-Selection $file
    if ("$(@($rows | Where-Object { $_.Checked } | ForEach-Object { $_.Id } | Sort-Object))" -ne "$want") { throw 'A list does not come back as it was saved' }
    foreach ($r in $rows) { $r.Checked = $false }
}
function Invoke-Capture {
    $script:Capture = (New-Item -ItemType Directory -Force $Capture).FullName; $script:broken = 0
    $window.WindowStartupLocation = 'Manual'; $window.Left = -20000; $window.Top = 0; $window.ShowInTaskbar = $false; $window.ShowActivated = $false
    $window.Width = 1160; $window.Height = 800; $window.Show()
    if ($Part -in 'scan', 'disk', 'use') {
        Wait-Ui { $rows }; $control.Stop = $true; Wait-Ui { -not (Get-Lane 'scan').job }
        if ($ForDocs) { $ui.Notice.Visibility = 'Collapsed' }
        if ($Part -eq 'scan') { Measure-Scan } elseif ($Part -eq 'use') { Test-Usage; foreach ($x in @('es', 'light'), @('en', $(if ($ForDocs) { 'light' } else { 'dark' }))) { Set-Language $x[0]; Set-Appearance $x[1]; Save-UseTour "$($x -join '-')" } } else { foreach ($x in @('es', 'light'), @('en', $(if ($ForDocs) { 'light' } else { 'dark' }))) { Set-Language $x[0]; Set-Appearance $x[1]; Save-DiskTour "$($x -join '-')" } }
    }
    else {
        Wait-Ui { $rows -and $scanned -gt 60 }; if ($Part -in 'all', 'rest') { Save-Picture 'looking' }
        # The first question about Windows' features takes minutes on a slow PC
        $clock = [Diagnostics.Stopwatch]::StartNew()
        try { Wait-Ui { -not (Get-Lane 'scan').job -and $scanTotal -eq 0 -and $queue.IsEmpty } 300 } catch { throw "$_`nNot read yet: $(@($rows | Where-Object State -eq 'pending' | ForEach-Object Id) -join ', ')" }
        "state of everything read in $([int]$clock.Elapsed.TotalSeconds) s"
        if ($ForDocs) { $ui.Notice.Visibility = 'Collapsed' }
        foreach ($l in 'es', 'en') { foreach ($m in 'light', 'dark') { if ($Part -in 'all', "$l-$m") { Set-Language $l; Set-Appearance $m; Save-Tour "$l-$m" } } }
    }
    if ($Part -in 'all', 'rest') {
        Set-Language 'es'; Set-Appearance 'light'; Test-SavedList; Test-Space; Set-FakeDisks; Set-Preset 'balanced'
        # 200 % on a small screen, and the high contrast colours
        $window.Width = 960; $window.Height = 540; Select-Menu 'start'; Show-Selected; Save-Picture 'small-start' $ui.Root 2
        $script:newest = [version]'99.0.0'; $script:installed = $true; Update-VersionNotice; Save-Picture 'small-update' $ui.Root 2; $script:newest = $null; Update-VersionNotice
        Select-Menu 'guide'; Show-Selected; Save-Picture 'small-guide' $ui.Root 2
        Select-Menu 'area:shell'; Show-Selected; Save-Picture 'small-area' $ui.Root 2
        Set-DiskTab 'health'; Save-Picture 'small-disk-health' $ui.Root 2; Set-DiskTab 'space'; Save-Picture 'small-disk-space' $ui.Root 2
        Set-Preset 'strong'; Show-Review; Save-Picture 'small-review' $ui.Root 2
        Set-Appearance 'contrast'; $window.Width = 1160; $window.Height = 800; Select-Menu 'guide'; Show-Selected; Save-Picture 'contrast-guide'; Select-Menu 'area:apps'; Show-Selected; Save-Picture 'contrast'
        Set-DiskTab 'health'; Save-Picture 'contrast-disk-health'; Set-DiskTab 'space'; Save-Picture 'contrast-disk-space'
    }
    $window.Close()
    if ($broken) { throw "$broken errors while capturing" }
}

# ---------- go ----------

$version = [version][IO.File]::ReadAllText("$PSScriptRoot\..\VERSION").Trim(); $newest = $null; $asking = $null; $updating = $false
$installed = (Split-Path $PSScriptRoot) -eq "$env:ProgramFiles\winshear"
[void][WinshearUi.Native]::SetCurrentProcessExplicitAppUserModelID($appName)
Set-Language $Lang
Set-Appearance (Get-Appearance)
$ui.Notice.Visibility = if ($readOnly -or -not $pc.Elevated -or $pcWarning) { 'Visible' } else { 'Collapsed' }
$ui.Elevate.Visibility = if ($readOnly -or $pc.Elevated) { 'Collapsed' } else { 'Visible' }
$area = [Windows.SystemParameters]::WorkArea
$window.Width = [Math]::Min(1160, $area.Width * 0.94); $window.Height = [Math]::Min(800, $area.Height * 0.94)

$v = New-Object Windows.Media.DrawingVisual; $d = $v.RenderOpen()
$d.PushTransform((New-Object Windows.Media.ScaleTransform 3.55, 3.55)); $d.DrawGeometry($window.Resources['Accent'], $null, $ui.Mark.Data); $d.Close()
$icon = New-Object Windows.Media.Imaging.RenderTargetBitmap 64, 64, 96, 96, ([Windows.Media.PixelFormats]::Pbgra32); $icon.Render($v); $window.Icon = $icon

$timer = New-Object Windows.Threading.DispatcherTimer; $timer.Interval = [TimeSpan]::FromMilliseconds(60); $ticks = 0
$timer.add_Tick({
    Receive-Work; Update-Scan; Receive-Version
    if (++$script:ticks % 30 -eq 0 -and -not $Capture) { $m = Get-Appearance; if ("$m$(Get-Accent ($m -eq 'dark'))" -ne $lookKey) { Set-Appearance $m } }   # follow Windows while open
})
$timer.Start()
Start-Work 'load' $null

if ($Capture) { Invoke-Capture } else {
    $window.add_SourceInitialized({ Set-TitleBar $window })
    $window.add_ContentRendered({ [void]$window.Activate() })
    if (-not $readOnly -and -not $env:WINSHEAR_NO_UPDATE_CHECK) { Start-VersionCheck }
    [void]$window.ShowDialog()
    # The same line as the first time, in a console of its own (that is conhost) that shows how it goes
    if ($updating) { Start-Program 'System32\conhost.exe' "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe -NoProfile -ExecutionPolicy Bypass -Command `"try { irm https://raw.githubusercontent.com/Joansitoh/winshear/main/get.ps1 | iex } catch { Write-Host `$_ -ForegroundColor Red; Read-Host Enter }`"" }
}
} catch {
    if ($Capture) { [Console]::Error.WriteLine("$_`n$($_.ScriptStackTrace)"); exit 1 }
    # There is no console to complain to.
    [void][Windows.MessageBox]::Show("$($_.Exception.Message)`n`n$($_.ScriptStackTrace)", 'winshear')
    exit 1
}
