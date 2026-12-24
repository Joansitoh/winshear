# Every optional entry at once, security ones included
& "$PSScriptRoot\roundtrip.ps1" -Set optional -Skip browsers.webview2-uninstall, disk.component-cleanup*, disk.compact-os, disk.disk-cleanup; exit $LASTEXITCODE
