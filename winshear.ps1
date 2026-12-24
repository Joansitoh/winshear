<#
.SYNOPSIS
winshear: removes what you do not want from Windows, and can put it back.
.DESCRIPTION
Without arguments it opens the window. From the command line:
  winshear.ps1 list                          every entry, by area and level
  winshear.ps1 status  [-Preset x] [-Only y] what is already done on this PC (reads only)
  winshear.ps1 preview -Preset x             exactly what would change (reads only)
  winshear.ps1 apply   -Preset x [-Yes]      do it
  winshear.ps1 history                       runs that can be undone
  winshear.ps1 undo    [-Run r] [-Only y]    put back what was there before (everything, back to before a run, or some entries)
  winshear.ps1 measure                       processes, services, memory and disk in use (reads only)
Presets: safe, balanced, strong, extreme. Each includes the previous ones. None lowers security: those entries only run when named with -Only.
Exit code: 0 all good, 1 something failed, 2 wrong use or refused.
.PARAMETER Only
Entry ids, * allowed: -Only telemetry.*,apps.clipchamp. Entries that lower security or cannot be undone need their exact id.
.PARAMETER Skip
Entry ids to leave out of a preset.
.PARAMETER Force
undo: also restore values that something else changed after winshear, and stop listing what only you can put back.
.PARAMETER Json
Results as JSON, for scripts.
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)][ValidateSet('gui', 'list', 'status', 'preview', 'apply', 'undo', 'history', 'measure')][string]$Command = 'gui',
    [ValidateSet('safe', 'balanced', 'strong', 'extreme')][string]$Preset,
    [string[]]$Only, [string[]]$Skip, [string]$Run,
    [switch]$Yes, [switch]$Force, [switch]$Json, [switch]$NoRestorePoint,
    [ValidateSet('en', 'es')][string]$Lang
)
$ErrorActionPreference = 'Stop'
# "powershell -File" passes a,b as one text
$Only = @($Only | ForEach-Object { "$_".Split(',') } | Where-Object { $_ }); $Skip = @($Skip | ForEach-Object { "$_".Split(',') } | Where-Object { $_ })

if ($PSVersionTable.PSEdition -eq 'Core' -or ([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess)) {
    $ps = "$env:SystemRoot\$(if ([Environment]::Is64BitProcess) { 'System32' } else { 'Sysnative' })\WindowsPowerShell\v1.0\powershell.exe"
    $pass = @($Command); foreach ($p in $PSBoundParameters.GetEnumerator()) { if ($p.Key -ne 'Command' -and -not ($p.Value -is [switch] -and -not $p.Value)) { $pass += "-$($p.Key)"; if ($p.Value -isnot [switch]) { $pass += @($p.Value) -join ',' } } }
    & $ps -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath @pass
    exit $LASTEXITCODE
}
if (-not $Lang) { $Lang = if ((Get-UICulture).TwoLetterISOLanguageName -in 'es', 'ca', 'gl', 'eu') { 'es' } else { 'en' } }
Import-Module "$PSScriptRoot\engine\winshear.psm1"
. "$PSScriptRoot\ui\messages.ps1"   # Get-Reason
$es = $Lang -eq 'es' -and -not $Json   # scripts always get English
function T($en, $sp) { if ($es) { $sp } else { $en } }
function Say([string]$text) { if ($Json) { $text } else { Get-Reason $text $Lang } }
filter Show-Warning { if ($_ -is [Management.Automation.WarningRecord]) { [Console]::Error.WriteLine((Say $_.Message)) } else { $_ } }   # use after 3>&1
function Out($o) { if ($Json) { ConvertTo-Json -InputObject $o -Depth 12 } else { $o } }

if ($Command -eq 'gui') { & "$PSScriptRoot\ui\window.ps1" -Lang $Lang; exit }

$words = @{
    applied = (T 'done' 'hecho'); already = (T 'already done' 'ya estaba'); partial = (T 'partly' 'a medias'); available = (T 'can be applied' 'se puede aplicar'); absent = (T 'not on this PC' 'no está en este PC')
    unsupported = (T 'not for this Windows' 'no es para este Windows'); unknown = (T 'needs administrator' 'requiere administrador'); failed = (T 'FAILED' 'FALLÓ')
    restored = (T 'restored' 'restaurado'); manual = (T 'you have to do it' 'tienes que hacerlo tú'); 'changed-since' = (T 'changed since, left alone' 'cambiado después, no se toca')
}
function Get-Size([long]$b) { if ($b -ge 1000MB) { '{0:n1} GB' -f ($b / 1GB) } else { '{0:n0} MB' -f ($b / 1MB) } }
function Show-Entry($e, $status) {
    $flags = @(if ($e.security) { T 'LOWERS SECURITY' 'BAJA LA SEGURIDAD' }; if ($e.undo -eq 'none') { T 'CANNOT BE UNDONE' 'NO SE PUEDE DESHACER' } elseif ($e.undo -eq 'partial') { T 'undo is partial' 'se deshace en parte' })
    "  $($e.id)  $($e.title.$Lang)$(if ($status) { "  [$($words[$status])]" })$(if ($flags) { "  ($($flags -join '; '))" })"
}

try {
    [void](Get-WinshearContext 3>&1 | Show-Warning)
    switch ($Command) {
        'measure' { Out (Get-WinshearMeasure); exit 0 }
        'history' {
            $h = @(Get-WinshearHistory)
            if ($Json) { Out $h } elseif ($h) { $h | ForEach-Object { "$($_.Run)  $($_.Time)  $($_.Changes) $(T 'changes' 'cambios')  $($_.Entries -join ', ')" } } else { T 'Nothing to undo.' 'No hay nada que deshacer.' }
            exit 0
        }
        'undo' {
            $h = @(Get-WinshearHistory); if (-not $h) { T 'Nothing to undo.' 'No hay nada que deshacer.'; exit 0 }
            if (-not $Yes) {
                if ($Json) { throw 'Add -Yes to undo with -Json.' }
                if ((Read-Host (T 'Put back the previous settings? (y/n)' '¿Restaurar lo que había antes? (s/n)')) -notmatch '^[ysYS]') { exit 2 }
            }
            $r = @(Invoke-WinshearUndo -Only $Only -Run $Run -Force:$Force 3>&1 | Show-Warning)
            if ($Json) { Out @($r | ForEach-Object { [ordered]@{ entry = $_.Entry; action = Get-ActionText $_.Action; status = $_.Status; error = $_.Error; notes = @($_.Notes) } }) }
            else { $r | ForEach-Object { "$($words[$_.Status])  $($_.Entry)  $(Get-ActionText $_.Action)$(if ($_.Error) { "  -> $(Say $_.Error)" })"; $_.Notes | ForEach-Object { "      $(Say $_)" } }
                $later = @($r | Where-Object { $_.Status -eq 'changed-since' } | ForEach-Object { $_.Entry })   # -Force would overwrite these too
                $mine = @($r | Where-Object { $_.Status -eq 'manual' -and $_.Entry -notin $later } | ForEach-Object { $_.Entry } | Select-Object -Unique)
                if ($mine -and -not $Force) { "`n$(T 'To stop listing what you have to do yourself' 'Para que no se te recuerde lo que tienes que hacer tú'): winshear.ps1 undo -Only $($mine -join ',') -Force" }
            }
            exit [int][bool]@($r | Where-Object { $_.Status -eq 'failed' }).Count
        }
    }

    $catalog = @(Get-WinshearCatalog)
    if ($Command -in 'preview', 'apply' -and -not $Preset -and -not $Only) { throw (T 'Say what: -Preset safe|balanced|strong|extreme or -Only <ids>.' 'Di qué: -Preset safe|balanced|strong|extreme o -Only <ids>.') }
    $picked = if ($Preset -or $Only) { @(Select-WinshearEntry $catalog -Preset $Preset -Only $Only -Skip $Skip) } else { @($catalog | Where-Object { $id = $_.id; -not @($Skip | Where-Object { $id -like $_ }).Count }) }

    if ($Command -eq 'list') {
        if ($Json) { Out $picked } else { $picked | Group-Object area | ForEach-Object { "`n$($_.Group[0].areaTitle.$Lang)"; $_.Group | ForEach-Object { "$(Show-Entry $_)  <$($_.level)>" } } }
        exit 0
    }
    if ($Command -in 'status', 'preview' -or -not $Yes) {
        $st = @($picked | Get-WinshearStatus)
        if ($Command -ne 'status') { $st = @($st | Where-Object { $_.Status -in 'available', 'partial', 'unknown' }); foreach ($s in $st) { $s | Add-Member Space ([long]($s.Entry | Get-WinshearSpace)) } }
        if ($Json -and $Command -ne 'apply') {
            Out @($st | ForEach-Object { [ordered]@{ id = $_.Id; status = $_.Status; level = $_.Entry.level; actions = @($_.Details | ForEach-Object { [ordered]@{ action = Get-ActionText $_.Action; state = $_.State; error = $_.Error } }) } })
            exit 0
        }
        $st | Group-Object { $_.Entry.area } | ForEach-Object {
            "`n$($_.Group[0].Entry.areaTitle.$Lang)"
            foreach ($s in $_.Group) {
                Show-Entry $s.Entry $s.Status
                $s.Details | Where-Object { $_.Error } | ForEach-Object { "      ! $(Say $_.Error)" }
                if ($Command -ne 'status') {
                    if ($s.Space -ge 1MB) { "      $(T 'Frees about' 'Libera unos') $(Get-Size $s.Space)" }
                    if ($s.Entry.breaks) { "      $(T 'You lose' 'Pierdes'): $($s.Entry.breaks.$Lang)" }
                    if ($s.Entry.undoNote) { "      $(T 'Undo' 'Deshacer'): $($s.Entry.undoNote.$Lang)" }
                    $s.Details | Where-Object { $_.State -eq 'off' } | ForEach-Object { "      - $(Get-ActionText $_.Action)" }
                }
            }
        }
        "`n" + (($st | Group-Object Status | ForEach-Object { "$($_.Count) $($words[$_.Name])" }) -join ', ')
        if ($Command -ne 'apply') { exit 0 }
        if (-not $st) { T 'Nothing left to do.' 'No queda nada por hacer.'; exit 0 }
    }

    if (-not $Yes) {
        if ($Json) { throw 'Add -Yes to apply with -Json.' }
        if ((Read-Host "`n$(T 'Apply these changes? (y/n)' '¿Aplicar estos cambios? (s/n)')") -notmatch '^[ysYS]') { exit 2 }
    }
    if (-not $Json) { $picked | Where-Object { $_.security -or $_.undo -eq 'none' } | ForEach-Object { Show-Entry $_; if ($_.breaks) { "      $(T 'You lose' 'Pierdes'): $($_.breaks.$Lang)" } } }   # said even with -Yes
    $r = @(Invoke-WinshearApply -Entries $picked -RestorePoint:(-not $NoRestorePoint) -OnProgress $(if (-not $Json) { { param($n, $of, $e, $res) if ($res) { Write-Host ("[{0}/{1}] {2}  {3}" -f $n, $of, $words[$res.Status], $e.title.$Lang); $res.Details | Where-Object { $_.Error } | ForEach-Object { Write-Host "      $(Get-ActionText $_.Action): $(Say $_.Error)" }; $res.Notes | ForEach-Object { Write-Host "      $(Say $_)" } } } }) 3>&1 | Show-Warning)
    if ($Json) { Out @($r | ForEach-Object { [ordered]@{ id = $_.Id; status = $_.Status; errors = $_.Errors; notes = $_.Notes; restart = $_.Restart } }) }
    else {
        "`n" + (($r | Group-Object Status | ForEach-Object { "$($_.Count) $($words[$_.Name])" }) -join ', ')
        if ('reboot' -in $r.Restart) { T 'Restart the PC to finish.' 'Reinicia el PC para terminar.' } elseif ('signout' -in $r.Restart) { T 'Sign out and in again to finish.' 'Cierra sesión y vuelve a entrar para terminar.' } elseif ('explorer' -in $r.Restart) { T 'Sign out, or restart Explorer, to see every change.' 'Cierra sesión, o reinicia el Explorador, para ver todos los cambios.' }
        # clean-ups leave nothing to put back
        if ($r -and @(Get-WinshearHistory | Where-Object { $_.Run -eq $r[0].Run })) { "$(T 'To go back' 'Para volver atrás'): winshear.ps1 undo -Run $($r[0].Run)" }
    }
    exit [int][bool]@($r | Where-Object { $_.Status -in 'failed', 'partial' }).Count
} catch { [Console]::Error.WriteLine((Say $_.Exception.Message)); exit 2 }
