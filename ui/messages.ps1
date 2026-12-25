# What the engine says, in the person's words. Shared by the window and the command line: dot-source it. Loads no WPF.
# The engine speaks English; "engine" in strings.json has a pattern and both languages for each message. $1, $2 are the pattern's groups.
$texts = [IO.File]::ReadAllText("$PSScriptRoot\strings.json") | ConvertFrom-Json
$appName = [string]$texts.app

function Find-Reason([string]$text, [string]$to) {
    # null when the list does not have it
    foreach ($e in $texts.engine) {
        $m = [regex]::Match($text, $e.match, 'IgnoreCase, CultureInvariant, Singleline')
        if ($m.Success) { return $m.Result($e.$to.Replace('{app}', $appName)) }
    }
    # "name: message": the name stays
    if ($text -match '(?s)^(.+?): (.+)$') { $name = $Matches[1]; $rest = Find-Reason $Matches[2] $to; if ($rest) { return "${name}: $rest" } }
}
function Get-Reason([string]$text, [string]$to = $Lang) {
    # Windows' own errors are not in the list: they already come in its language.
    # Several messages may come together, one per line.
    @($text -split "`n" | ForEach-Object { $r = Find-Reason $_ $to; if ($r) { $r } else { $_ } }) -join "`n"
}

function Get-Size([long]$b) {   # like File Explorer: 1 KB is 1024 bytes. In the numbers of the current culture
    if ($b -ge 1000GB) { '{0:n1} TB' -f ($b / 1TB) } elseif ($b -ge 100GB) { '{0:n0} GB' -f ($b / 1GB) } elseif ($b -ge 1000MB) { '{0:#,0.#} GB' -f ($b / 1GB) }
    elseif ($b -ge 1MB) { '{0:n0} MB' -f ($b / 1MB) } else { '{0:n0} KB' -f [Math]::Ceiling($b / 1KB) }
}
function Get-DiskReason($disk, [string]$to = $Lang) {
    # why a disk is not "good", in words
    foreach ($w in $disk.Reasons) {
        $texts.$to."disk.why.$w" -f $(switch ($w) { 'wear' { $disk.Wear } 'hot' { $disk.Temperature } 'moved' { $disk.Moved } 'full' { @($disk.Volumes | Where-Object { $_.Full } | ForEach-Object { "$($_.Letter):" }) -join ', ' } default { '' } })
    }
}
