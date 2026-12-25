<#
.SYNOPSIS
Makes the zip people download, and its SHA-256, in out\release. Publishes nothing.
.DESCRIPTION
Only what is needed to run the tool goes in, taken from the last commit. The version is the file VERSION.
The names never change, because get.ps1 downloads them: upload winshear.zip and winshear.zip.sha256 to the release.
#>
#Requires -Version 7
$ErrorActionPreference = 'Stop'; $root = (Resolve-Path "$PSScriptRoot\..").Path; Set-Location $root
if (git status --porcelain) { throw 'Commit first: the zip is made from the last commit.' }
& pwsh -NoProfile -File tools/Check.ps1; if ($LASTEXITCODE) { throw 'tools/Check.ps1 found problems.' }
$v = (Get-Content VERSION -Raw).Trim(); $log = (Get-Content CHANGELOG.md -Raw) -replace "`r"
if ($log -notmatch "(?ms)^## $([regex]::Escape($v))(?: \([\d-]+\))?\n+(.+?)(?=^## |\z)") { throw "CHANGELOG.md has no section '## $v' with what is new" }; $notes = $Matches[1].Trim()
$name = 'winshear'; $dir = (New-Item -ItemType Directory -Force out\release).FullName; $zip = "$dir\$name.zip"
git archive --format=zip --prefix="$name/" -o $zip HEAD winshear.cmd winshear.ps1 uninstall.ps1 engine catalog ui README.md README.es.md docs LICENSE SECURITY.md CHANGELOG.md VERSION
if ($LASTEXITCODE) { throw 'git archive failed' }
# unpack it and see that it starts from there, reading only
$try = "$dir\try"; if (Test-Path $try) { Remove-Item $try -Recurse -Force }; Expand-Archive $zip $try; $env:WINSHEAR_NO_APPLY = '1'
$n = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$try\$name\winshear.ps1" list -Lang en | Measure-Object | ForEach-Object Count; if ($LASTEXITCODE -or $n -lt 400) { throw "The unpacked tool does not list its entries ($n lines)" }
Remove-Item $try -Recurse -Force
# links inside the repository do not work from the page of a release
$notes -replace '\]\((?!https?:)', "](https://github.com/Joansitoh/winshear/blob/v$v/" | Set-Content "$dir\notes.md"
$hash = (Get-FileHash $zip -Algorithm SHA256).Hash.ToLower(); [IO.File]::WriteAllText("$zip.sha256", "$hash  $name.zip`n")   # with that end of line, sha256sum -c reads it too
"{0}  {1:n1} MB`n{2}" -f $zip, ((Get-Item $zip).Length / 1MB), $hash
