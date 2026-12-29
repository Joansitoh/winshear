# Contributing

Thanks for helping. The rules are in [AGENTS.md](AGENTS.md), and they are short; this page is the how. Changes written with AI are welcome, with the same rules and proofs.

## The golden rule

**Never apply a tweak on a real PC while developing.** Applying and undoing happen only in Windows Sandbox, in the Hyper-V test machine, or in the machines GitHub makes for one run.
Three things enforce it, and none of them may be removed or worked around:

- `WINSHEAR_NO_APPLY=1` makes the engine refuse to apply or undo. Set it in every shell you work from: `$env:WINSHEAR_NO_APPLY = 1`.
- `tests/guard.ps1`, first line of every test that loads the engine, stops unless it is inside the sandbox, a machine called `winshear-test` or one of GitHub's.
- `tools/Check.ps1` fails if a test lacks that line.

## What you need

| for | you need |
|---|---|
| Editing the catalogue, texts or docs | PowerShell 7, Python 3, git. Any Windows 10/11 |
| Testing changes in Windows | Windows 11 24H2 or later, Pro/Enterprise/Education, with the **Windows Sandbox** feature (the `wsb` command must exist) |
| What the sandbox cannot do | Hyper-V: `tools/vm/Enable-HyperV.ps1` once, as administrator, and a restart. Then 80 GB of disk, 8 GB of free memory and an official Windows ISO |

No dependencies to install: the tool itself runs on the Windows PowerShell 5.1 every Windows brings.

Write what your PC has in `LOCAL.md`: [AGENTS.md](AGENTS.md) says what goes in it. Git ignores it.

## Where things are

| path | what |
|---|---|
| `catalog/*.json` | What the tool can do, as data. Format: [docs/SCHEMA.md](docs/SCHEMA.md) |
| `engine/winshear.psm1` | Detects, applies, records and undoes |
| `engine/procedures.ps1` | The few things data cannot express, with detect, apply and undo |
| `engine/disk.ps1`, `disk.cs`, `leftovers.json`; `engine/usage.ps1` | Disk health, scanner, duplicates, compression, and the folders that come back by themselves; what uses memory and processor |
| `ui/`, `winshear.ps1`, `winshear.cmd` | Window, command line, double-click start. All texts in English and Spanish. `ui/guide.json` groups the entries by topic for guided mode; what matches none goes to the last topic |
| `tests/` | `sandbox/` and `vm/` run things; `engine/`, `presets/`, `ui/` are the tests |
| `tools/data/` | Looks values up in Microsoft's definitions and in Windows' files; writes TESTED and GAINS |
| `docs/DECISIONS.md` | Why things are the way they are, known limits and what comes next |
| `docs/TESTING.md` | What was proven, how, and what was not |
| `docs/research/` | Notes about Edge, gaming tweaks, the disk and the window |

## Checks: which ones, when

**1. Always, before every commit** (10 seconds, changes nothing, also runs on GitHub):

```powershell
pwsh tools/Check.ps1
```

It checks the catalogue, both languages, that generated docs are up to date, that scripts parse in Windows PowerShell 5.1, the guard, and that no personal data slipped in.

**2. By what you changed.** All must end in `0 failures`:

| you changed | run | takes |
|---|---|---|
| `engine/` | `pwsh tests/sandbox/Invoke-Sandbox.ps1 -As User -Script tests/engine/all.ps1` | 2 min |
| `engine/` or `catalog/` | the same with `tests/presets/extreme.ps1`, then `tests/presets/optional.ps1`: they apply everything, undo it and compare with Windows' own tools | 5 min each |
| a Store app entry | the same with `tests/engine/store-apps.tests.ps1` and `tests/presets/apps.ps1` | 8 min |
| a person's files, Start, Store search, Defender's preferences | the test machine: `tests/engine/extras.tests.ps1` | 2 min |
| the window or its texts | `powershell -File ui/window.ps1 -Capture out/ui`, and **look at the pictures** | 1 min |
| what uses resources and the Games page (`engine/usage.ps1`, `ui/usage.ps1`) | `powershell -File ui/window.ps1 -Capture out/use -Part use`: a real measurement that must add up, and its pictures | 1 min |
| the scanner, leftovers, duplicates, compression, the recycle bin | the test machine: `tests/engine/space.tests.ps1` | 1 min |
| `get.ps1`, the one-line start | the test machine: `tests/engine/get.tests.ps1` | 1 min |
| anything that promises more FPS or less delay | `tools/Measure-Game.ps1`: a real game, played by a person, with and without the change, in pairs. It changes nothing itself | 40 min |
| features, capabilities, Edge, WebView2, disk clean-ups | the test machine, below | |
| before a release | `pwsh tests/sandbox/Test-Restart.ps1` for each preset, and everything above | 8 min each |

**3. What GitHub runs by itself**, on every pull request and every push to `main` ([check.yml](.github/workflows/check.yml)). Only what the change touches:

| changed | runs |
|---|---|
| anything, a README too | `Check.ps1` |
| `engine/`, `catalog/`, their tests, `winshear.ps1` | the engine tests and Balanced there and back, on Windows Server 2025 and on Windows 11 ARM |
| `ui/`, `engine/`, `catalog/`, `winshear.ps1` | opens the window and leaves the pictures with the run: look at them |
| `get.ps1`, `winshear.cmd` | the one-line start |
| `VERSION`, the workflow | everything |

Those machines are not a normal Windows 11: they have hardly any Store apps, and every program runs as administrator, so what must happen without those rights is not proven there. They do not replace the table above.

**4. Write down what you proved.** `python tools/data/tested.py <extreme.json> <optional.json>` (files that the preset tests leave in `out/`), and the
table in `docs/TESTING.md`. What you could not test goes to "Not tested", in the same detail.

## The sandbox

`Invoke-Sandbox.ps1` starts a clean Windows, shares the repo as `C:\repo` (read-only) and `C:\out` (results), runs the scripts, brings the logs to `out/` and throws it away.

- **One at a time** on the whole PC. The runner queues, and waits up to 30 minutes for one it did not start. Do not close one you did not start.
- Several scripts in one call run in parallel in the same sandbox, so they must not touch the same state. The engine tests share the journal: `all.ps1` runs them in order.
- `-As User` has a desktop and is elevated; `-As System` needs no session.
- It is Windows 11 Enterprise 24H2 in the language of your PC, with network and **without Store apps** (`store-apps.tests.ps1` shows how to install winget and real ones).
- `wsb exec` gives an exit code and no output. The logs are in `out/`.
- It cannot remove Edge or Windows features, nor run DISM or `cleanmgr`: its base image is read-only. Use the test machine.

## The test machine

A whole Windows in Hyper-V, called `winshear-test`, installed without questions once; each test then starts from a clean copy of that disk. PowerShell 7, no administrator:

```powershell
Import-Module ./tests/vm/Vm.psm1
New-TestVm -Iso C:\path\to\windows.iso      # -Language es-ES if the ISO is not in the language of this PC
Save-VmScreen -Path out/vm.png              # look at it: it must be installing, not asking
Complete-TestVm                             # waits for the desktop and for Edge's first update, and keeps the disk as the base (30-40 min in all, only once)

Reset-TestVm                                # a clean machine, before each independent test
Invoke-TestVm -Script tests/engine/edge-onedrive.tests.ps1      # copies the repo in, runs it on the desktop, brings C:\out to out/vm
Restart-TestVm
```

- Official ISO: Microsoft's Evaluation Center (Windows 11 Enterprise, 90 days). Never an ISO from anywhere else.
- `Invoke-TestVm` sends what git knows about: **`git add` new files first**. `-Arguments` passes parameters, `-Keep` leaves the results of earlier steps in `C:\out`.
- Any command of the tool can be tried there: `Invoke-TestVm -Script winshear.ps1 -Arguments 'apply','-Preset','extreme','-Yes'`.
- What the timer value of `gaming.global-timer-resolution` does: `tests/vm/Measure-Timer.ps1`.
- Heavy clean-ups: `tests/engine/disk-heavy.tests.ps1`. Windows Update after a preset: `tests/vm/windows-update.ps1`, restart, and again until nothing is left.
- Two things at once: `-Name winshear-test-2` in every function makes and uses a second machine from the same base (4 GB of memory each). `Remove-TestVm` when done.
- The icons of the desktop after a level and a restart: `tests/vm/desktop-icons.ps1`, with `prepare`, `check` and `undone` around the apply, the restarts and the undo.
- What depends on the country the PC was set up in (Edge): `tests/vm/region.ps1`.
- Everything is in `C:\winshear-vm`, or where `WINSHEAR_VM_DIR` says.
- User `tester`; its random password is next to the machine's files.

## Adding a tweak

1. **Is it already there?** Search the registry path, service or package in `catalog/`, also under `rejected`: a target may appear only once.
2. **Find proof.** Microsoft's documentation, or an effect somebody measured. A plain removal, or a switch Windows itself has, needs only to say what it is.
   No proof means it goes to `rejected`, with the reason: that is a useful contribution too.
3. **Write the entry** as `docs/SCHEMA.md` says, title and description in English and Spanish, in words a person who is not technical understands. Say what breaks.
4. **Pick the level honestly.** If in doubt, the higher one. Whatever weakens security is `optional` with `security: true`. What cannot be undone is never `safe` or `balanced`.
5. If data cannot express it, add a procedure with detect, apply and undo, a test for it, and words for its messages in `ui/strings.json`.
6. Run the checks. An entry is proven when applying it, reading it with Windows' own tools and undoing it all work.

## Writing a test

- First line after the comments and `param`: `. "$PSScriptRoot\..\guard.ps1"`.
- Print `ok` or `FAIL` per check, end with `N failures`, and exit with that number. Results as files go to `C:\out`.
- Verify with Windows' tools (`reg`, `sc`, `schtasks`), not with the engine that made the change.
- Break the thing on purpose once and see the test fail. A test that has never failed proves nothing.
- Never assume English: use SIDs and numeric states, not names. Files with accents need a UTF-8 BOM, or Windows PowerShell 5.1 misreads them.
- Keep each under a few minutes; split it before that.

## Releasing

Up to the maintainer, and it is one change: the new number in `VERSION` and its section (`## 1.2.3`) in `CHANGELOG.md`.
When that reaches `main`, GitHub runs every test and, if all pass, publishes the release with its zip and SHA-256. A version that already has its release is never published again, so any other change releases nothing.
To see the zip before: `pwsh tools/New-Release.ps1` leaves it in `out/release`.

## What a pull request must say

- What changes for the person using the tool, in one or two sentences.
- The proof: links for a tweak, and **which checks you ran, on which Windows build, with their last line**. Say plainly what you did not run.
- If an AI wrote it, say so. The person who sends it answers for it.

One topic per pull request, commits in English. Code from other projects only under MIT and with attribution; facts (a path, a package name) from anywhere.
Never paste logs with user names, e-mails or serial numbers. A security problem goes in private: [SECURITY.md](SECURITY.md).

## When something goes wrong

| you see | it is |
|---|---|
| `Refusing: this only runs inside the sandbox or a test machine` | The guard doing its job. Use a runner |
| `CO_E_APPSINGLEUSE` | Another sandbox is open. The runner waits |
| `0x800F0831`, or `cleanmgr` never ends, in the sandbox | Its limits. Use the test machine |
| The installer stops on a question | `-Language` is not the one of the ISO, or image 1 of the ISO is another edition |
| `The machine is not ready` | Look at the screen with `Save-VmScreen` |
| Bringing a Windows feature back takes 7 to 30 minutes, or fails with 5 or `0x800F0950` | Windows rebuilds it with its patches. That is why they are in no level |
| Windows refuses to write a policy on build 26300 | Its UCPD driver. The engine goes through the local policy file: `Set-LocalPolicy` |
| winget ends with `0x8A15005E` | It is the old one a new Windows brings: `Install-StoreApp` handles it |
| Edge's uninstaller ends with 60, 93 or 532 | `docs/research/edge-removal.md` |
| Everything in the test machines is slow | Too many at once on one disk: two is the limit |
| A new test does not exist in the test machine | It was not in git: `git add` it |
| Undo says `changed-since` | Something else changed that value after us, and it is respected |
