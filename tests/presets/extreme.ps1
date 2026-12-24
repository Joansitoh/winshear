# Everything up to extreme, except the clean-ups tested in tests/engine/disk-heavy.tests.ps1
& "$PSScriptRoot\roundtrip.ps1" -Set extreme -Skip disk.component-cleanup*; exit $LASTEXITCODE
