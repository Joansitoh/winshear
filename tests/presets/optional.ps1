# Every optional entry at once, security ones included
& "$PSScriptRoot\roundtrip.ps1" -Set optional -Skip browsers.webview2-uninstall, components.component-cleanup*, components.compact-os, components.disk-cleanup; exit $LASTEXITCODE
