<# Fails when the engine can say something that ui/strings.json has no words for, or whose words lose a name, path or link. Only reads files. #>
$ErrorActionPreference = 'Stop'
$root = Split-Path (Split-Path $PSScriptRoot)
. "$root\ui\messages.ps1"
$bad = 0; $n = 0; $used = @{}
function Bad([string]$what) { $script:bad++; "FAIL $what" }

function Test-Message([string]$where, [string]$text, [string[]]$keep) {
    $script:n++
    foreach ($l in 'en', 'es') {
        $r = Find-Reason $text $l
        if (-not $r) { Bad "$where has no entry: $text"; return }
        if ($r -match '\$\d|\{app\}') { Bad "$where [$l] has an unfilled gap: $r" }
        foreach ($k in $keep) { if (-not $r.Contains($k)) { Bad "$where [$l] loses '$k': $r" } }
    }
    # the entries this message uses, also behind "name: "
    for ($t = $text; $t; $t = if ($t -match '(?s)^.+?: (.+)$') { $Matches[1] }) { foreach ($e in $texts.engine) { if ([regex]::IsMatch($t, $e.match, 'IgnoreCase, CultureInvariant, Singleline')) { $used[$e.match] = 1; return } } }
}

foreach ($m in [regex]::Matches([IO.File]::ReadAllText("$root\engine\disk.cs"), 'Exception\("([^"]+)"')) { Test-Message 'disk.cs' $m.Groups[1].Value }
foreach ($f in 'winshear.psm1', 'procedures.ps1', 'disk.ps1') {
    $errors = $null
    $ast = [Management.Automation.Language.Parser]::ParseFile("$root\engine\$f", [ref]$null, [ref]$errors)
    if ($errors) { Bad "$f does not parse"; continue }
    $says = $ast.FindAll({
        param($a)
        $a -is [Management.Automation.Language.ThrowStatementAst] -or
        ($a -is [Management.Automation.Language.CommandAst] -and $a.GetCommandName() -in 'Stop-Manual', 'Add-Note', 'Write-Warning') -or
        ($a -is [Management.Automation.Language.AssignmentStatementAst] -and ($a.Left.Extent.Text -like '*.Error' -or ($a.Left.Extent.Text -eq '$left' -and $a.Operator -eq 'PlusEquals')))
    }, $true)
    foreach ($s in $says) {
        $where = "${f}:$($s.Extent.StartLineNumber)"
        $strings = $s.FindAll({ param($a) $a -is [Management.Automation.Language.StringConstantExpressionAst] -or $a -is [Management.Automation.Language.ExpandableStringExpressionAst] }, $true)
        foreach ($x in $strings) {
            if ($x -is [Management.Automation.Language.StringConstantExpressionAst] -and $x.StringConstantType -eq 'BareWord') { continue }   # command and property names
            $p = $x.Parent; while ($p -ne $s -and $p -isnot [Management.Automation.Language.ExpandableStringExpressionAst]) { $p = $p.Parent }
            if ($p -ne $s) { continue }   # a piece of a longer text
            if (-not $x.Value.Trim()) { continue }   # a line break
            $text = $x.Value; $keep = @(); $i = 0
            foreach ($h in $x.NestedExpressions) {
                $i++; $v = if ($h.Extent.Text -eq '$link') { 'https://apps.microsoft.com/detail/9ABCDEFGHIJK' } else { "Gap$i" }
                $at = $text.IndexOf($h.Extent.Text); $text = $text.Remove($at, $h.Extent.Text.Length).Insert($at, $v)
                if ($h.Extent.Text -ne '$sid') { $keep += $v }   # an account number means nothing to a person
            }
            if ($text -match '^Gap\d+: Gap\d+$') { continue }   # a name and an error that is checked where it is thrown
            $keep += [regex]::Matches($text, 'https://\S+') | ForEach-Object { $_.Value }
            Test-Message $where $text $keep
        }
    }
}
# Texts the engine puts together from two pieces
Test-Message 'a second restore point in a day' "No restore point: Windows' own words, in its language, 'SystemRestorePointCreationFrequency'."
Test-Message 'app without a Store page' 'Some.App: other accounts on this PC had it too. Each has to install it from the Store' 'Some.App'
Test-Message 'task refused' 'Some task: As SYSTEM, C:\Windows\System32\schtasks.exe ended with code 1' 'Some task', 'C:\Windows\System32\schtasks.exe'
Test-Message 'clean-up refused' 'As the signed-in user, C:\Windows\System32\powershell.exe ended with code 1' 'C:\Windows\System32\powershell.exe'

# Clean-ups never reach the undo history, so their entries must say that they cannot be undone
$oneWay = [regex]::Matches([IO.File]::ReadAllText("$root\engine\procedures.ps1"), "(?m)^    '([\w-]+)' = @\{[^\r\n]*\r?\n\s+OneWay = \`$true") | ForEach-Object { $_.Groups[1].Value }
if (-not $oneWay) { Bad 'no clean-up procedures found' }
foreach ($c in Get-ChildItem "$root\catalog\*.json") { foreach ($e in ([IO.File]::ReadAllText($c.FullName) | ConvertFrom-Json).entries) { if ($e.undo -ne 'none' -and @($e.actions | Where-Object { $_.type -eq 'procedure' -and $_.name -in $oneWay })) { Bad "$($e.id) promises an undo" } } }

if ($n -lt 60) { Bad "only $n messages found: the search is broken" }
foreach ($e in $texts.engine) { if (-not $used[$e.match]) { Bad "no engine message uses the entry $($e.match)" } }
if ((Get-Reason 'Acceso denegado: C:\x' 'es') -ne 'Acceso denegado: C:\x') { Bad "Windows' own texts must stay as they are" }
"$n engine messages, $($texts.engine.Count) entries, $bad problems"
exit [int][bool]$bad
