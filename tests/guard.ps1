# Dot-source first in every test that changes Windows: goes on only inside Windows Sandbox (its own account, 504), our Hyper-V test machine,
# or a machine that GitHub makes for one run and throws away (its account, its variable, and the mark that .github/workflows/check.yml leaves).
$ErrorActionPreference = 'Stop'
$guest = [string](Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Virtual Machine\Guest\Parameters' -ErrorAction SilentlyContinue).VirtualMachineName
$throwaway = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value -match '-504$' -or ($guest -like 'winshear-test*' -and (Test-Path 'C:\winshear-test-machine')) -or
    ($env:RUNNER_ENVIRONMENT -eq 'github-hosted' -and $env:USERNAME -eq 'runneradmin' -and $env:GITHUB_REPOSITORY -like '*/winshear*' -and (Test-Path 'C:\winshear-test-machine'))
if (-not $throwaway -or -not (Test-Path 'C:\repo') -or $env:WINSHEAR_NO_APPLY -or $env:WINSHEAR_NO_APPLY) {
    throw 'Refusing: this only runs inside the sandbox or a test machine.'   # throw, not exit: from here, exit would let the test go on
}
