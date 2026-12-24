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
