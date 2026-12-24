# Every optional entry at once, security ones included
& "$PSScriptRoot\roundtrip.ps1" -Set optional -Skip browsers.edge-uninstall, disk.component-cleanup*, disk.compact-os, disk.disk-cleanup; exit $LASTEXITCODE
