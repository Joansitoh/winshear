# Changelog

## 0.11.0

- **Guided mode**: your PC thing by thing (Edge, Camera, Xbox, OneDrive...), each with three buttons: leave as is, recommended or maximum. It ticks the same changes as the levels.
- **A meter** above the review button: how much disk, how many apps and how much background work go with what you have ticked, and how many things you lose.
- **Games page**: looks at the PC and says what holds games back and what does not: a screen below the Hz it can do, a single memory module, memory below its speed, a power plan that slows it down, recording in the background.
- **Settings for games**, few and documented by who makes them. Do not expect more FPS: in our first measurements, in Fortnite, two of them showed no provable gain, and the rest are not measured yet. Less delay for games in a window, and a network adapter that delivers packets at once and does not doze. Each one says how much, or how little, to expect. 471 entries now.
- **Nothing wakes the PC by itself**: wake timers off in every power plan.
- **Show all the icons next to the clock** works on current Windows 11 too.
- **Blank icons after Extreme**: Windows 11 gives `.log`, `.ini` and `.inf` files only to the Notepad of the Store, and without it they had no icon and no program. They now go to the old Notepad. If you already applied it, apply "Notepad" again.
- **Shortcuts on the desktop** to apps that are removed go away with them instead of staying blank, and undo puts them back.
- **Slow PCs**: a step that takes too long is now stopped for real, so it cannot make its change later without a way back, and one that is only slow gets up to five minutes.
- Music and video files stay with a blank icon after removing Media Player until you choose another program. It says so before you apply it.

## 0.10.1

- **Clearer results**: after applying or undoing, the totals are cards with an icon, a colour and a number, and notices have a card of their own.
- **One restore point a day**: when Windows does not make another one, it is said once and in plain words, in the window and on the command line. Before, Windows' own text came out twice.

## 0.10.0

- **An app like any other**: the one-line start puts winshear in Start, where search finds it, and in Settings > Apps, where it is uninstalled. The zip still installs nothing.
- **New versions**: when it opens, it asks GitHub whether there is a newer one and offers to update. It never updates by itself. `WINSHEAR_NO_UPDATE_CHECK=1` stops the question.
- **Safer start**: while it installs or runs as administrator, it no longer takes modules, or the way to open programs, from places that any program of the person can write.
- If you have 0.9.0, paste the line of the README once more: that version does not tell you about new ones.

## 0.9.0

First version. 467 entries in four levels, a window in English and Spanish, a command line, and undo.

- **Levels**: Safe, Balanced, Strong and Extreme, and single choices apart. What lowers security is never in a level.
- **One line to start**: `irm ... | iex` downloads it, checks it and opens it. There is a zip too.
- **Undo** puts back the value that was there, from its own journal.
- **Disk**: health without administrator, what takes up space in seconds, what can go, duplicates, compressing a folder, cleaning and optimizing.
- **What uses resources**: memory and processor by program, and what starts with Windows.
- Tried on Windows 11 24H2 and 26H2, Enterprise edition, and Balanced on ARM. Not yet on Windows 10, Home or Pro: see [docs/TESTING.md](docs/TESTING.md).
