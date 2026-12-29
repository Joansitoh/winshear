<p align="center">
  <img src="docs/img/logo.svg" width="96" height="96" alt="">
</p>

<h1 align="center">winshear</h1>

<p align="center">
  <b>The Windows 10 and 11 debloater that tells you what you lose before it touches anything, and knows the way back.</b>
</p>

<p align="center">
  <a href="https://github.com/Joansitoh/winshear/actions/workflows/check.yml"><img alt="Checks" src="https://github.com/Joansitoh/winshear/actions/workflows/check.yml/badge.svg"></a>
  <img alt="Windows: 10 | 11" src="https://img.shields.io/badge/Windows-10%20%7C%2011-0078D4">
  <img alt="PowerShell: 5.1" src="https://img.shields.io/badge/PowerShell-5.1-5391FE?logo=powershell&logoColor=white">
  <a href="LICENSE"><img alt="license: MIT" src="https://img.shields.io/badge/license-MIT-2ea44f"></a>
  <img alt="language: EN | ES" src="https://img.shields.io/badge/language-EN%20%7C%20ES-8250df">
  <img alt="dependencies: none" src="https://img.shields.io/badge/dependencies-none-555555">
</p>

<p align="center">
  <a href="#what-you-gain">What you gain</a> ·
  <a href="#stock-windows-and-a-cleared-one">Before and after</a> ·
  <a href="#the-four-levels">Levels</a> ·
  <a href="#how-to-use-it">How to use it</a> ·
  <a href="#disk">Disk</a> ·
  <a href="#going-back">Going back</a> ·
  <a href="#how-far-to-trust-it">How far to trust it</a> ·
  <a href="#working-on-it">Contribute</a>
</p>

<p align="center">
  <b>English</b> · <a href="README.es.md">Español</a>
</p>

<p align="center">
  <img src="docs/img/start-en.png" width="820" alt="Start page with the four levels">
</p>

Ads, telemetry, AI features, preinstalled apps, Edge, OneDrive and services that work on their own: winshear takes out what you never asked for, as far as you want to go.

- 🧹 **471 changes in four levels**, from the harmless to the extreme, and single choices apart.
- 🧭 **Guided mode**: thing by thing (Edge, Camera, Xbox...), with a meter of what your list changes and what you lose.
- ↩️ **Undo puts back your value**, the one that was there, not a guessed "default".
- 🔍 **It checks itself**: after each change it reads Windows again, and says so if it did not work.
- 📚 **Evidence in every entry**: no placebo. What we leave out is written down with the reason.
- 💽 **A whole disk section**: health, what takes up space in seconds, leftovers, duplicates, compression and clean-ups.
- 🎮 **Games**: what holds them back on your PC, from the screen to the memory, and only settings with something behind them.
- 📊 **What uses resources**: memory and processor by program, and what starts with Windows.
- 🛡️ **Honest about security**: what weakens it is in no level, and warns you in plain words.
- 📦 **No dependencies**: Windows PowerShell and JSON files that anyone can read.

> [!NOTE]
> First version. Tried on Windows 11 24H2 and 26H2, not yet on Windows 10, Home or Pro: see [How far to trust it](#how-far-to-trust-it).

## What you gain

Measured by us on a full Windows 11 26H2, new and up to date, with a restart before every reading:

<!-- GAINS -->
| measured | Balanced | Strong | Extreme |
|---|---:|---:|---:|
| Changes applied | 116 | 176 | 212 |
| Disk space freed | 3,100 to 3,105 MB | 4,292 to 4,297 MB | 11,541 to 11,546 MB |
| App packages removed | 3 | 24 | 50 |
| Processes fewer at rest | 3 to 7 | 3 to 7 | 15 to 19 |
| Services switched off | 3 | 13 | 28 |
| Scheduled tasks off | 15 | 20 | 21 |
<!-- /GAINS -->

- **Memory is not in the table.** Read right after a start it moves more by itself than what a level changes. In Windows Sandbox, which has little running, it went down between 38 and 195 MB. A PC with Teams, OneDrive, Copilot, widgets and
  the maker's software has more to remove, but we have not measured that and will not make the number up.
- These figures were taken when the levels still removed 2, 8 and 12 old Windows features that are now a separate choice, so today each level makes that many changes fewer and frees slightly less.
- **Disk space** is what Windows itself reports, leftovers of its last update included. In Extreme, a good part is the space Windows reserves for updates.

The apps that take the most, installed one by one:

<!-- SIZES -->
| app | MB | level |
|---|---:|---|
| Power Automate | 1253 | Strong |
| Snipping Tool | 585 | Extreme |
| Photos | 527 | Extreme |
| Paint | 436 | Strong |
| Microsoft Teams | 392 | Strong |
| Xbox app | 358 | Strong |
| Microsoft 365 Copilot app | 326 | Balanced |
| Copilot app | 311 | Balanced |
| Get Help | 272 | Strong |
| Phone Link | 178 | Strong |
<!-- /SIZES -->

On top of that, depending on your PC:

- **Hibernation** (Strong): deletes `hiberfil.sys`, a file of several GB that grows with the memory you have.
- **Space reserved for updates** (Extreme, already in the table): about 7 GB according to [Microsoft](https://techcommunity.microsoft.com/blog/windows-itpro-blog/managing-reserved-storage-in-windows-10-environments/1297070),
  which gave that figure for Windows 10. It may differ on Windows 11.

Every reading is in [docs/GAINS.md](docs/GAINS.md).

### What you will not gain

**We do not promise more FPS.** We found no serious measurement showing that registry "gaming tweaks" give any on current Windows, and some make things
worse. They are rejected, with the reasons, in [docs/research/gaming.md](docs/research/gaming.md).

## Stock Windows and a cleared one

The same Windows 11 26H2, before and after "Extreme" and a restart. Searching for "edge": the Bing suggestions are gone.

![Search with Bing suggestions, and without them](docs/img/before-after-search-en.png)
![Start menu with ten pinned apps, and with four](docs/img/before-after-start-en.png)
![Taskbar with the weather and Task View, and without them](docs/img/before-after-taskbar-en.png)

| | Stock Windows | With "Balanced" | With "Extreme" |
|---|---|---|---|
| Ads in Start, lock screen, Explorer and Settings | Yes | No | No |
| Search in Start | Mixes in web results | Your PC only | Your PC only |
| Widgets and news | Yes | No | No |
| Copilot and Recall | Yes, where available | No | No |
| Diagnostic data | Required and optional | Required only | Telemetry service off |
| Edge | Prompts, shopping, rewards | No prompts or extras | The same; uninstalling it is a separate choice |
| OneDrive | Installed | Stays | Uninstalled, unless that puts files at risk |
| Teams, new Outlook, Xbox, Clipchamp | Installed | Stay | Gone |
| Photos, Calculator, Notepad | Installed | Stay | Gone |
| Security and security updates | On | **On** | **On** |

## The four levels

| Level | Who it is for |
|---|---|
| **Safe** | Anyone. You will not miss a thing and all of it can be undone. |
| **Balanced** (suggested) | Removes what nearly everyone considers unnecessary. Leaves alone apps you may have installed yourself. |
| **Strong** | People who know what they want: apps and features some people use go too. |
| **Extreme** | Little is left beyond what Windows needs to start, update, open apps, print by cable, connect and play sound. |

Each level includes the previous ones, and you can always tick or untick single entries. **No level lowers your security**: turning off Defender, User Account
Control or updates sits in a section of its own, is chosen one by one, and says what you expose yourself to.

## How to use it

Open PowerShell or Terminal and paste this:

```powershell
irm https://raw.githubusercontent.com/Joansitoh/winshear/main/get.ps1 | iex
```

It downloads the latest version, checks it, installs it in `C:\Program Files\winshear` and opens the window. Windows asks for administrator permission.
From then on it is an app like any other: search for **winshear** in Start.
Then pick a level, or press **Guide me** to choose thing by thing, go through the list and press **Review changes**. Nothing changes until you confirm.

![Guided mode: Edge, Chrome, Brave... with three buttons each, and the meter below](docs/img/guide-en.png)

**Updates**: when it opens, it asks GitHub whether there is a newer version and, if so, shows an **Update** button. It never updates by itself. It only asks for the number of the last version; GitHub sees your IP address, as when you open any page.
To stop it from asking, make a system environment variable `WINSHEAR_NO_UPDATE_CHECK` with the value `1`.

**Uninstall**: in *Settings > Apps*, like the rest. Undo first what you want back. [`get.ps1`](get.ps1) is short: read it before pasting the line if you like.

<details>
<summary>Without the command: download the zip</summary>

1. Download `winshear.zip` from [Releases](https://github.com/Joansitoh/winshear/releases). Before extracting it: right-click > Properties > **Unblock**. Extract it somewhere only you can write to.
   It is not digitally signed yet, so Windows may warn. To know the download is complete, compare `Get-FileHash winshear.zip` with the `.sha256` next to it.
2. Double-click **`winshear.cmd`** and accept the administrator prompt. This way nothing is installed: it does not appear in Start, and to remove it you delete the folder.

</details>

![An entry with its exact changes and its sources](docs/img/details-en.png)

From a terminal, in the folder of winshear:

```powershell
.\winshear.cmd status                               # what is already done (changes nothing)
.\winshear.cmd preview -Preset strong               # exactly what would change (changes nothing)
.\winshear.cmd apply   -Preset balanced             # do it; asks first (-Yes in scripts)
.\winshear.cmd apply   -Only apps.clipchamp,telemetry.*
.\winshear.cmd usage                                # what uses memory and processor (only looks)
.\winshear.cmd disk                                 # health and space of the disks
.\winshear.cmd scan    -Path C:\                    # which folders and files take the most (only looks)
.\winshear.cmd duplicates -Path D:\                 # files with the same content (only looks)
.\winshear.cmd compress -Path D:\Games\X           # says what it would save, then asks
.\winshear.cmd history                              # what can be undone
.\winshear.cmd undo                                 # put everything back
```

`-Json` makes it scriptable. Exit codes: 0 fine, 1 something failed, 2 wrong use or refused.

## Games

The page looks at what really holds games back: a screen running below the Hz it can do, a single memory module, memory below its speed, a power plan that slows the processor down, recording in the background.
It says what is fine too, and what you gain or risk with each thing.

![What holds games back, with sample data](docs/img/games-en.png)

The settings for games are few on purpose. Most of the "FPS tweaks" around have nobody who measured them, or do nothing on today's Windows: those are left out, with the reason. In our first measurements, in Fortnite, two of ours showed no provable gain ([what we measured](docs/TESTING.md)); the rest we have not measured yet. Each one says what little it promises.

## What uses resources

Before turning anything off, look at what really weighs: memory and processor by program over a few seconds, Windows apart from your programs, and the programs that start when you sign in.
It only looks. On most PCs it is the browser and the programs, not Windows.

![Memory by program, with sample data](docs/img/use-en.png)

## Disk

A section of its own to know how your disks are and get space back:

![Health of the disks, with sample data](docs/img/disk-en.png)

- **Health**: the state of each disk, its temperature, how much of its life is spent, hours of use and how much has been written to it. It asks the disk itself, and most
  answer without administrator permission.
- **Where the space is**: the folders and files that take the most. With administrator permission it reads the file table of the drive instead of opening folder by folder: in our test machine, 0.7 seconds instead of 12, and the total matches what Windows says to the byte.
- **What can go**: folders that come back by themselves when needed: build output, packages of projects, downloads kept by developer tools, caches of games and programs. A folder only
  appears with proof of what it is, never by its name alone.
- **Duplicates**: files with exactly the same content, compared byte by byte. One of each always stays.
- **Compress a folder**: a game or a program takes less and works as before, with the compression Windows uses for itself. It says first how much you would win, and you can leave it as it was.
- **Clean**: old temporary files and crash dumps, recycle bin, browser caches, update leftovers, the previous Windows and old copies of drivers. Each one says
  how much it frees on your PC before it is touched.
- **Optimize**: TRIM on SSDs and defragmenting on hard disks. Windows already does it every week; here you can ask for it at any time.

![What can go, with sample data](docs/img/disk-left-en.png)

What you tick goes to the recycle bin. If the bin is off, nothing is touched; if something is too big for it, Windows asks you first. Windows and installed programs are never on these lists.

There is no "registry cleaner" and no thumbnail wiping: you gain nothing from them.

## Going back

The value that was there is saved before every change. Undo restores **that** value, not a guessed "default". If something else changed it afterwards, it says so and leaves it alone.

What does not come back completely:

- Apps are reinstalled from the Store, without the data they kept only on your PC. A few that Microsoft has retired do not come back.
- Disk clean-ups are final.
- Old Windows features (the legacy media player, PowerShell ISE, handwriting...) are in no level: you pick them one by one. Windows has to download and rebuild them to bring them back, which takes many minutes, and in our test 10 of them failed when all came back at once.
- Windows brings some things back by itself: in our test it reinstalled the widgets app after a restart, although its button stayed off. After a large update, look at the status again.

Every entry says so before it is applied.

## What makes it different

- **It checks itself.** After each change it reads Windows again. If it did not work, it says it failed.
- **Every entry shows its evidence**, and the popular tweaks that are left out are written down with the reason.

## How far to trust it

Tested on two versions of Windows 11: 24H2 in Windows Sandbox and a full 26H2, with all its apps, in a virtual machine. With "Extreme" applied, Windows starts and the
desktop, network, sound, printing and updates keep working; after undoing it, the settings and services we check go back to what they were.
Whenever the engine or the catalogue changes, GitHub also applies "Balanced", undoes it and compares, on Windows 11 for ARM and on Windows Server 2025. No version comes out if that fails.

**Not tested yet:** Windows 10, the Home and Pro editions, more than Balanced on ARM, and installing a monthly update with a level applied.
Details in [docs/TESTING.md](docs/TESTING.md), entry by entry in [docs/TESTED.md](docs/TESTED.md). Back up what matters before you use it.

## Requirements

Windows 10 22H2 or Windows 11, 64-bit, and an administrator account. Nothing else to install.

## Working on it

- [docs/SCHEMA.md](docs/SCHEMA.md): how an entry is written. `pwsh tools/Test-Catalog.ps1` checks it.
- [docs/DECISIONS.md](docs/DECISIONS.md): why it is the way it is, known limits and what comes next.
- Tests that change Windows only run inside Windows Sandbox or a virtual machine.

To help: [CONTRIBUTING.md](CONTRIBUTING.md). A security problem: [SECURITY.md](SECURITY.md), in private.

## Licence

[MIT](LICENSE). It comes without any warranty: make a backup.
