# Dot-source first in every test that changes Windows: goes on only inside Windows Sandbox (its own account, 504) or our Hyper-V test machine.
$ErrorActionPreference = 'Stop'
$guest = [string](Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Virtual Machine\Guest\Parameters' -ErrorAction SilentlyContinue).VirtualMachineName
$throwaway = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value -match '-504$' -or ($guest -like 'winshear-test*' -and (Test-Path 'C:\winshear-test-machine'))
if (-not $throwaway -or -not (Test-Path 'C:\repo') -or $env:WINSHEAR_NO_APPLY -or $env:WINSHEAR_NO_APPLY) {
    throw 'Refusing: this only runs inside the sandbox or the test machine.'   # throw, not exit: from here, exit would let the test go on
}
