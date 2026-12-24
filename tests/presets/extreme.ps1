# Everything up to extreme, except what needs a download to come back (tested in tests/engine/edge-onedrive.tests.ps1)
& "$PSScriptRoot\roundtrip.ps1" -Set extreme -Skip browsers.edge-uninstall, components.component-cleanup*; exit $LASTEXITCODE
