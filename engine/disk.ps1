# Disk: health, and a scanner that says where the space went. Loaded by winshear.psm1. What starts with Assert-MayChange or Assert-MayWrite can change something; the rest only reads.
# The parts that need speed or Windows calls are in disk.cs.

$script:Leftovers = $null
function Use-DiskCode { if (-not ('Winshear.Scan' -as [type])) { Add-Type -LiteralPath "$script:Root\engine\disk.cs" -ReferencedAssemblies System, System.Core } }

function Get-WinshearDisk {
    <# Every internal or external disk with its health, and its volumes. Reads only, and without administrator on NVMe disks and on SATA ones that keep statistics.
       Verdict: good | watch (Reasons say why) | bad #>
    Use-DiskCode; $admin = (Get-WinshearContext).Elevated
    $trim = try { [Microsoft.Win32.Registry]::GetValue('HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\FileSystem', 'DisableDeleteNotification', 0) -ne 1 } catch { $true }
    $volumes = @(Get-Volume | Where-Object { $_.DriveLetter -and [string]$_.DriveType -eq 'Fixed' -and $_.Size })
    $parts = @(Get-Partition -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter })
    foreach ($d in Get-PhysicalDisk | Sort-Object { [int]$_.DeviceId }) {
        $h = [Winshear.Health]::Read([int]$d.DeviceId)
        $c = if ($admin -and -not $h.Known) { try { $d | Get-StorageReliabilityCounter -ErrorAction Stop } catch { $null } }
        $mine = @($parts | Where-Object { [string]$_.DiskNumber -eq [string]$d.DeviceId } | ForEach-Object { [string]$_.DriveLetter })
        $why = @()
        # 0 is what many disks answer when they do not know the temperature or the hours
        $media = [string]$d.MediaType; $wear = $hot = $hours = $cut = $written = $spare = $moved = $null   # really null, or JSON shows them as {}
        if ($h.Known) {
            if ($h.Used -ge 0 -and $media -ne 'HDD') { $wear = $h.Used }; if ($h.Hours) { $hours = $h.Hours }; if ($h.Written) { $written = $h.Written }
            if ($h.Spare -ge 0) { $spare = $h.Spare }; if ($h.Moved -ge 0) { $moved = $h.Moved }
        } else { if ($media -eq 'SSD' -and $null -ne $c.Wear) { $wear = [int]$c.Wear }; if ($c.PowerOnHours) { $hours = [long]$c.PowerOnHours } }
        if ($h.Temperature) { $hot = $h.Temperature } elseif ($c.Temperature) { $hot = [int]$c.Temperature }
        # Any warning of an NVMe disk, or fewer spare blocks than its maker admits, is bad
        if ([string]$d.HealthStatus -ne 'Healthy' -or $h.Warning -or ($h.SpareLeast -in 1..100 -and $h.Spare -lt $h.SpareLeast)) { $why += 'health' }
        if ($wear -ge 80) { $why += 'wear' }
        if ($hot -ge 70) { $why += 'hot' }
        if ($h.Errors -gt 0 -or $c.ReadErrorsUncorrected -gt 0 -or $c.WriteErrorsUncorrected -gt 0) { $why += 'errors' }
        if ($moved -gt 0 -and $media -eq 'HDD') { $why += 'moved' }
        $v = @($volumes | Where-Object { [string]$_.DriveLetter -in $mine } | Sort-Object DriveLetter | ForEach-Object {
            [pscustomobject]@{ Letter = [string]$_.DriveLetter; Label = [string]$_.FileSystemLabel; Format = [string]$_.FileSystemType; Size = [long]$_.Size; Free = [long]$_.SizeRemaining
                Healthy = [string]$_.HealthStatus -eq 'Healthy'; Full = $_.SizeRemaining -lt $_.Size * 0.1; System = "$($_.DriveLetter):" -eq $env:SystemDrive } })
        if (@($v | Where-Object { -not $_.Healthy }).Count) { $why += 'volume' }
        if (@($v | Where-Object { $_.Full }).Count) { $why += 'full' }
        if ($media -eq 'SSD') { $cut = $trim }
        [pscustomobject]@{
            Number = [int]$d.DeviceId; Name = ([string]$d.FriendlyName).Trim(); Media = $media; Bus = [string]$d.BusType; Size = [long]$d.Size
            Verdict = $(if ('health' -in $why) { 'bad' } elseif ($why) { 'watch' } else { 'good' }); Reasons = $why
            Wear = $wear; Temperature = $hot; Hours = $hours; Written = $written; Spare = $spare; Moved = $moved; Trim = $cut; Volumes = $v
        }
    }
}

function Test-WinshearVolume {
    <# Looks for errors in the file system of a drive while Windows runs (the online scan of chkdsk). -> none | found (a restart with chkdsk fixes them) | failed #>
    param([Parameter(Mandatory)][ValidatePattern('^[A-Za-z]$')][string]$Letter)
    Assert-MayChange   # it may note down errors for a later repair
    switch ([string](Repair-Volume -DriveLetter $Letter -Scan)) { 'NoErrorsFound' { 'none' } { $_ -in 'ErrorsFound', 'SpotFixNeeded' -or $_ -like '*Error*Fix*' } { 'found' } default { "failed: $_" } }
}

function Start-WinshearScan {
    <# Starts measuring a folder or drive in the background and returns at once. The object has Files, Bytes, Denied, Done, Error and Stop();
       when Done, Root is a tree: Name, Path, Size, Files, Folders (largest first), Biggest lists the largest files and Large all those over 1 MB. Links and cloud-only files take no space and count as such.
       An NTFS drive is read from its file table when we are administrator (FromTable), which takes seconds; the rest, folder by folder. #>
    param([string]$Path = "$env:SystemDrive\", [int]$Biggest = 200, [switch]$NoTable)
    if (-not (Test-Path -LiteralPath $Path -PathType Container)) { throw "There is no folder $Path" }
    Use-DiskCode
    New-Object Winshear.Scan $Path, $Biggest, (-not $NoTable)
}

function Get-WinshearLeftover {
    <# What a finished scan holds that is made or downloaded again by itself: build output, packages, caches (leftovers.json). Reads only. Rule, Folder, Used (last touched), largest first #>
    param([Parameter(Mandatory)]$Scan, [long]$Least = 20MB)
    if (-not $script:Leftovers) { $script:Leftovers = [IO.File]::ReadAllText("$script:Root\engine\leftovers.json") | ConvertFrom-Json }
    $rules = [Winshear.Rule[]]@(foreach ($r in $script:Leftovers.rules) { $o = New-Object Winshear.Rule; $o.Id = $r.id; foreach ($k in 'Name', 'At', 'Beside', 'Inside') { if ($r.$k) { $o.$k = [string[]]$r.$k } }; $o.Program = [bool]$r.program; $o })
    [Winshear.Leftovers]::Find($Scan.Root, $rules, $Least)
}

function Start-WinshearTwins {
    <# Looks for files with exactly the same content among those over 1 MB of a finished scan, leaving out Windows, programs and what comes back by itself. Background, reads only: Done, Read, Total, Error, Stop(); Groups with the most to win first #>
    param([Parameter(Mandatory)]$Scan)
    $skip = [string[]]@(Get-WinshearLeftover $Scan 1MB | ForEach-Object { $_.Folder.Path })
    New-Object Winshear.Twins $Scan.Large, $skip, $(if ([Winshear.Health]::Seeks($Scan.Root.Path.Substring(0, 1))) { 1 } else { 4 })
}

function Test-Pressable([string]$path) {
    # -> '' or why this folder is not to be compressed
    $p = [IO.Path]::GetFullPath($path).TrimEnd('\')
    if (-not (Test-Path -LiteralPath $p -PathType Container)) { 'gone' }
    elseif ($p.Length -le 3 -or $p -eq $env:SystemRoot -or $p -like "$env:SystemRoot\*") { 'windows' }
    elseif ([IO.DriveInfo]::new($p.Substring(0, 3)).DriveFormat -ne 'NTFS') { 'format' } else { '' }
}
function Start-WinshearPress {
    <# Looks at a folder and estimates what compressing it would save, with samples of its files. Background, reads only: Done, Length, Now, After, Already, Worth, Stream (it uses DirectStorage), Error, Stop() #>
    param([Parameter(Mandatory)][string]$Path)
    $why = Test-Pressable $Path; if ($why) { throw 'This folder cannot be compressed: ' + $why }
    Use-DiskCode; New-Object Winshear.Press ([IO.Path]::GetFullPath($Path).TrimEnd('\'))
}
function Start-WinshearPressing {
    <# Compresses, or with -Undo leaves as they were, the files of a folder already looked at. Background: Moved of Todo, Failed, Done. The content does not change #>
    param([Parameter(Mandatory)]$Press, [switch]$Undo)
    Assert-MayWrite
    if ($Press.Stream -and -not $Undo) { throw 'This program loads its files with DirectStorage, which does not work with compressed files' }
    $Press.Go([bool]$Undo)
}

function Send-WinshearToBin {
    <# Moves files or folders to the recycle bin with the rights of the signed-in person, never as administrator. Returns those still there.
       -Twin: for each path, the equal file that stays. The two are compared again just before: if they are no longer the same, or that one is gone too, nothing happens to the path #>
    param([Parameter(Mandatory)][string[]]$Path, [string[]]$Twin)
    Assert-MayWrite; Use-DiskCode
    foreach ($p in $Path) { if ($p -notmatch '^[A-Za-z]:\\[^\\]' -or $p -match '[\x00-\x1f"<>|*?/]|[. ](\\|$)' -or [Winshear.Guard]::Theirs($p)) { throw "Not one of your folders: $p" } }
    $go = $Path
    if ($Twin) {
        if ($Twin.Count -ne $Path.Count) { throw 'Each file needs the one that stays' }
        $go = @(for ($i = 0; $i -lt $Path.Count; $i++) { if ($Twin[$i] -notin $Path -and [Winshear.Twins]::Same($Path[$i], $Twin[$i])) { $Path[$i] } })
    }
    if ($go -and (Get-WinshearContext).Elevated) {
        # The list travels as Base64, never as code: PowerShell takes four other characters for quotes. A few at a time, because a command has a limit
        for ($i = 0; $i -lt $go.Count; $i = $to) {
            $to = $i; $n = 0; while ($to -lt $go.Count -and ($to -eq $i -or $n + $go[$to].Length -lt 2500)) { $n += $go[$to].Length + 1; $to++ }
            $list = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes((@("$script:Root\engine\disk.cs") + $go[$i..($to - 1)]) -join "`n"))
            try { Invoke-AsUser "`$all = [Text.Encoding]::Unicode.GetString([Convert]::FromBase64String('$list')).Split([char]10); Add-Type -LiteralPath `$all[0] -ReferencedAssemblies System, System.Core; exit [Winshear.Bin]::Send([string[]]`$all[1..(`$all.Length - 1)])" (Get-WinshearContext).UserSid 3600 } catch { Write-Verbose $_.Exception.Message }
        }
    } elseif ($go) { [void][Winshear.Bin]::Send($go) }
    $Path | Where-Object { [IO.File]::Exists($_) -or [IO.Directory]::Exists($_) }
}
