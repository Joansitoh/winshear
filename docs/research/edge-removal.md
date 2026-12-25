# Removing Edge: what the uninstaller really checks

Observed on 2026-12-24 in the test machine: Windows 11 Enterprise 26H2 (26300.9457), a region of the EEA, Edge 152 updating itself to 159.0.4402.78.
Source: Edge's own log, `C:\Windows\SystemTemp\msedge_installer.log`, and trying each variant on its own.

| tried | result |
|---|---|
| `setup.exe --uninstall ... --force-uninstall` while Edge updates itself | code 60, "Setup singleton acquisition failed". A new Windows does this for its first 15 minutes |
| The same later, from PowerShell or `cmd.exe` | code 532, "Stable is not uninstallable for process" |
| ... with `EdgeUpdateDev\AllowUninstall` (text or number, 32 and 64-bit views) | 532 |
| ... with an empty `SystemApps\Microsoft.MicrosoftEdge_8wekyb3d8bbwe\MicrosoftEdge.exe` | 532 |
| ... with both, and with `windir` written as on disk | 532 |
| **Settings > Apps > Installed apps > Microsoft Edge > Uninstall** | **allowed ("Parent process: ...SystemSettings.exe"), Edge gone in a second, 3 files and 5 MB left** |
| WebView2, with `--silent` | code 53, unsupported switch |
| WebView2, with and without the marks | code 93, "Browser/WebView is sticky, uninstall not allowed" |

So the mark and the empty file often recommended do nothing here: the uninstaller looks at which program started it.

Microsoft's `Uninstall{56EB18F8-...}` policy would remove Edge by itself, but [only on PCs joined to a domain, in the EEA](https://learn.microsoft.com/en-us/deployedge/microsoft-edge-update-policies#uninstall).
Others report the same: [works from Settings, 532 from the command line](https://learn.microsoft.com/en-us/answers/questions/2136213/edge-uninstallation-fails-through-command-line-but).

Not done on purpose: passing as Settings, changing the PC's region (Windows protects it), or deleting the files by hand (updates break or bring it back).
