# Changelog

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
