# What was proven, and what was not

In Windows Sandbox (Windows 11 Enterprise 24H2, 26100) and in a full Windows in Hyper-V (Windows 11 Enterprise 26H2, 26300.9457 and 26300.10251), in December 2026, both in Spanish.
Also, on every change to the engine or the catalogue, in GitHub's machines: Windows 11 Enterprise 25H2 on ARM (26200) and Windows Server 2025 (26100), in English.
On real PCs only what looks and changes nothing was tried. Entry by entry: [TESTED.md](TESTED.md). Numbers: [GAINS.md](GAINS.md).

## Proven

| what | how | result |
|---|---|---|
| Presets up to `extreme` | `tests/presets/extreme.ps1`: apply every entry of the level, check, apply again, undo; Windows' own tools (`reg`, `sc`, scheduled tasks) take a picture before and after | 580 targets identical after undo; the second run changed nothing |
| `balanced`, `strong` and `extreme` (twice) with real restarts | `tests/sandbox/Test-Restart.ps1` | Windows starts and signs in with each one applied; desktop, Start, DNS, HTTPS, sound, print service, firewall and update service work; after undo and another restart every target is identical (381, 507 and 539). |
| Every `optional` entry at once, security ones included | `tests/presets/optional.ps1` | 368 targets identical after undo. Only printing and updates stop meanwhile, which is what two of the entries are for |
| Undo in hard cases | `tests/engine/engine.tests.ps1` | Every registry type; keys created, shared and nested; Windows or the user changing the value in between; an interrupted change; a torn journal line; a locked key; services, per-user services and tasks that refuse administrators; a journal planted by someone else |
| Store apps, with the real Store | `tests/engine/store-apps.tests.ps1` | Terminal and Calculator removed and brought back by undo; 11 protected system apps removed and brought back |
| Store apps on a new Windows, with the winget it brings | command line, on 26300: Calculator, Weather, To Do, Game Bar and its speech window | Removed and all five back with undo, without help |
| `extreme` on a full Windows | `tests/presets/extreme.ps1` on 26300.10251: 203 applied, none failed; undo took 13 minutes: 379 of 386 back | Settings, services and features back. Not back by themselves: Solitaire (the Store refused it twice; the tool gives the link), two video codecs and a helper of the system. Get Help and Teams need App Installer, which was updating itself then: undo handles that now, and both were seen to come back |
| Every `optional` entry on a full Windows | `tests/presets/optional.ps1` on 26300.10251: 149 applied; the two Defender ones ask to turn off Tamper Protection first, as they should | 223 back. OpenSSH client and Hello face did not, because the update block was undone in the same run. The engine now tries again, and OpenSSH client came back that way without a restart; Hello face was not tried again. The Store cannot come back, as its entry says |
| `balanced` there and back on a full Windows | `tests/presets/roundtrip.ps1 -Set balanced` on 26300.10251 | 117 applied, 226 changes undone, all 400 targets identical, 0 failures, two and a half minutes |
| `balanced` there and back on ARM and on Windows Server | the same in GitHub's machines | ARM: 109 applied, all 400 targets identical after undo. Server: 100 applied, all 398 identical. No restart, and hardly any Store apps there |
| `balanced` and `strong` on a full Windows, with a restart | `tests/vm/Measure-Gains.ps1` | All 116 changes of balanced hold; of the 176 of strong, Windows put the widgets app back by itself |
| The apps a normal Windows comes with | `tests/presets/apps.ps1` | Installed from the Store one by one, measured, removed with their entries (list in GAINS.md) |
| OneDrive | `tests/engine/edge-onedrive.tests.ps1` | Uninstalled and reinstalled. Refuses when Documents lives inside it or a file is only in the cloud; its folder is never touched |
| Disk clean-ups | `tests/engine/temp.tests.ps1`, `disk.tests.ps1` | Old temporary files, recycle bin and browser caches go; recent, open and other people's files stay; links are not followed; profiles, cookies and passwords are not touched |
| Disk scanner | `disk.tests.ps1`; `space.tests.ps1` in the full Windows; a read-only run on a real PC | From the file table: 156,000 files in 0.7 s against 12 s folder by folder, and the total equals to the byte what Windows says is in use (its reserve apart). 1,170,000 files in 14 s on GitHub's Server, equal too. Folder by folder, on a real PC: 1.7 million files in 9 to 16 s |
| What can go, duplicates, recycle bin | `space.tests.ps1`, and the window's own buttons in the test machine | Finds a project's packages, build output and a cache, not folders that only share the name; two equal files yes, one that differs in one byte and a second name of the same file no. Goes to the bin with the person's rights; Windows, programs, `..` and `*` are refused. With the bin turned off nothing is touched; with a file too big for it, Windows asked before deleting for good (seen on screen, 26100) |
| Compressing a folder | same | 25.2 to 7.4 MB on a text file, 0.1% from the estimate, same content and date, back to the same size; DirectStorage refused |
| The one-line start, `get.ps1` | `get.tests.ps1` in the full Windows, against a web server of its own | From a console without administrator to the open window; a changed download, no download and a folder of somebody else change nothing; run again, it updates. It is in Start and in Settings > Apps; with a newer version published the window offers it, its button updates, and uninstalling leaves only the journal. Against GitHub, with v0.9.0: from that console to the open window in 16 s |
| Disk health | read-only on a real PC, without administrator | An NVMe and a SATA SSD gave life used, hours, temperature and data written |
| What uses resources | `ui/window.ps1 -Capture out/use -Part use` on a real PC, without administrator (it only looks) | 8 seconds; the parts never add up to more than Windows says is in use, nor the processor to more than 100 %. Not tried as administrator, on Windows 10 or in the sandbox |
| Start pins, Store search, Chrome AI, compatibility sampling, indexing on battery, Defender's scan limit | `extras.tests.ps1` in both | Applied, read with Windows' own tools, undone. Start stays empty on screen after a restart. The effect of the Store one was not seen: in Europe Windows does not suggest Store apps. What the last three save has not been measured |
| One program raising the timer precision for all | `tests/vm/Measure-Timer.ps1` on 26300, before and after a restart | While another program holds the timer at 1 ms, `Sleep(1)` goes from 15.4 to 1.75 ms. Alone it stays at 15.8 ms |
| Icons of the desktop after `extreme` and a restart | `tests/vm/desktop-icons.ps1` in the full Windows, with Firefox, VLC, Discord, Steam and 7-Zip installed | No program or shortcut loses its icon; shortcuts to removed apps go. `.mp3` and `.mp4` stay blank until another program is chosen |
| Kinds of text file and shortcuts of apps | `procedures.tests.ps1` | Types that another program has are left alone, before and after; shortcuts come back byte by byte |
| Power plans, DirectX switches, icons next to the clock, network adapter keywords | `values.tests.ps1` in the sandbox and in the full Windows | Every plan changes and comes back; the other DirectX switches in the same text stay; what the person changed, added or removed after applying is left. The network adapter was tried with another keyword (`*LsoV2IPv4`), the only kind a virtual adapter offers. On 26100 the icons came out next to the clock at once |
| `balanced` and `safe`, with restarts, and the desktop | `tests/vm/desktop-icons.ps1` in the full Windows | No icon lost, and the desktop as it was after undo |
| The Games page | `ui/window.ps1 -Capture out/use -Part use` on a real PC, without administrator (it only looks) | Two screens, memory and plan read right, in 2 seconds |
| Game Bar links | by hand on 26300 | Without the entry Windows asks for an app to open them; with it, nothing appears |
| Code planted by a program without administrator rights | `engine.tests.ps1` in both | Modules left in the person's folder do not run |
| Edge | `edge-onedrive.tests.ps1` in the full Windows, with a European and a US region | Refuses when it is the only browser. US: removed, also while open, and back with undo. Europe: Microsoft only lets Settings do it; the tool opens Settings, says what to press and leaves Edge working. Pressing it there removed Edge in a second ([details](research/edge-removal.md)) |
| Policies that Windows lets nobody write | `policy.tests.ps1` in both | On 26300 the widgets policy goes through the local policy file: the widget left the taskbar on screen, undo brings the value back and somebody else's policies in the file survive |
| Optional features and capabilities | `procedures.tests.ps1`, the presets, in the full Windows; the first also on ARM and Windows Server | In small groups, removed and brought back; of 13 removed together, ten failed to come back together, so they are in no level. Bringing one capability back took 7 minutes, three together 6: undo asks for all of them at once |
| Windows' own cleaner and old drivers | `disk-heavy.tests.ps1` in the full Windows | They run, end, leave no marks, and Windows' files stay healthy |
| The window | off-screen captures in both languages, light, dark and high contrast; 14 real changes applied and undone through it in the sandbox | Works; never stalled for more than 0.12 s |

The engine, the catalogue and the Disk code were also reviewed by somebody who had not written them, and what they found was fixed.

## Found by testing, and fixed

- One Windows task reports an error although it obeys; undo used to stop there and leave the rest disabled.
- Windows puts back `CopilotPWAPin` at every start: that value was dropped as a placebo.
- Defender and the telemetry service create some empty keys by themselves; the telemetry entries now only touch keys that already exist.
- winget cannot reach the Store on a PC without a region set, which is how a fresh sandbox comes.

Only seen on the full Windows:

- Edge's uninstaller refuses while Edge updates itself (the first 15 minutes of a new PC): now it waits. The registry mark often recommended for it does nothing.
- WebView2 cannot be uninstalled in any region we tried: the entry was dropped.
- `DisableWidgetsBoard` can be written and the widget stays in the taskbar: it stays rejected.
- Stopping the telemetry service switches its AutoLogger back on: services go before registry values now.
- While Defender updated itself, a command run as the person took more than a minute instead of one second, and undo gave it up: it waits up to five minutes now.
- App Installer (winget) is part of Windows in 26H2 and is what brings apps back: its removal was dropped. Text to speech cannot be removed in 26H2 either.
- After undoing the update block, Windows Update went on refusing for a while: it is started again.
- The winget of a new Windows expects a certificate the Store no longer uses, so no app came back: undo now turns on winget's own setting for that while it lasts.
- Each Windows feature was brought back on its own request, 7 to 30 minutes each: undo asks for all of them at once.
- 26H2 comes with an empty `Windows.old`, taken before for a previous Windows.

## Windows' own component clean-up

After `dism /StartComponentCleanup`, a healthy 26300.10251 (0 problems in a full scan) is reported as "repairable", **with and without winshear**.
What the scan finds is four icons, `StudioEffectsToastIcon*.svg`, of an old copy of the quick settings panel that an update had already replaced.
The clean-up freed 3.3 GB right after a monthly update.

## Not tested

- **Disk health** on hard disks, on disks behind USB or RAID, and with warnings of failure; **the search for file system errors**; and TRIM or defragmenting: the sandbox has no visible drive.
- **Compressing a real game**: only made-up files were compressed.
- **A monthly update or a version upgrade after applying a preset**, and what it brings back.
- **Windows 10, Windows 11 Home or Pro.** All the Windows 11 tried are Enterprise, where a few policies work that Home and Pro ignore; those entries say so.
- **Strong, Extreme, a restart and the window on ARM64.**
- **Copilot+ hardware**: Recall, Click to Do and the on-device models.
- **Maker software, several accounts on one PC, work accounts, and signing in with a Microsoft account and PIN.**
- **Printing on a real printer, Bluetooth.**
- **FPS and delay in real games**: little so far, with `Measure-Game.ps1`, always the same 45 seconds of a Fortnite replay on one desktop PC. The "High performance" power plan against "Balanced", 7 pairs: 406 and 400 FPS on average; the difference, -1.5 %, is between -3.4 % and +0.4 % (95 %), so there is no proof that either is faster. Game captures off and windowed games on, together, against Windows as it was, opening the game again each time, 3 pairs (6 were planned): 409 and 403 FPS, +1.6 %, between -0.5 % and +3.7 %: no proof. Windows recording in the background, 3 pairs: 386 against 403 FPS, -4.2 %, between -12.5 % and +4.1 %: its three runs were the lowest of the nine, but that is not proof either. A replay is not an online match, and the delay of the mouse was not measured. The settings for the network and GPU scheduling have not been measured by us.
- **Interrupt moderation and Energy Efficient Ethernet on a real network card**, and how long Wi-Fi takes to come back.
- **A real previous Windows** (`Windows.old`): the test machine has none.
- **Seeing each effect on screen**, beyond the pictures in the README. The tests prove that values change, stay and come back; that every ad or button really disappears rests on Microsoft's documentation or on the
  observations each entry links.
- **The administrator prompt of `winshear.cmd`, a real screen reader.**
- **Edge policies with a personal Microsoft account**: Microsoft's own pages contradict each other.
