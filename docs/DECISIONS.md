# Decisions and limits

Why winshear is the way it is. What was tested and what was not is in [TESTING.md](TESTING.md).

## Scope

- **It works on a Windows already installed.** No ISO and no image building.
- **PowerShell 5.1 engine, JSON catalogue, WPF window.** Nothing to install, and anyone can read it.
- **The catalogue is declarative** ([SCHEMA.md](SCHEMA.md)). Entries carry no code; the few special cases are named procedures in one file.
- **Not debloating, so not here**: repairing Windows Update or the network, installing programs, DNS, performance plans, and small preferences with their own switch in Settings.
- **New versions are offered, never installed alone.** winshear runs as administrator, so an update that installs itself would let whoever got into the repository run code on every PC without anybody pressing anything.
  The window asks GitHub for the number of the last version when it opens. GitHub sees the IP address and the name `winshear`, and nothing else is sent.

## Evidence

- **Anti-placebo check.** `tools/data/evidence.py` looks up each value in Microsoft's policy definitions and in the Windows binaries.
- **`editions` is set only when Microsoft says an edition ignores the value.** That Home is missing from a policy page is not enough, because those pages describe company management.

## Levels

- **Security is never in a level**, not even Extreme: it is a separate choice, and needs the exact id on the command line.
- **Balanced never removes an app a person may have chosen** (streaming, social, games): the engine cannot tell who installed it.
- **Windows capabilities are in no level**: of 13 removed together, ten failed to come back together. In groups of one to three they did.
- **Services that already start only on demand are left alone**: turning them off saves nothing.
- **After Extreme, memory has almost no margin left**: all processes together hold about 640 MB in a sandbox. More can only come from the programs of each PC, or from the disk.

## Undo

- **It works from the journal alone** (`%ProgramData%\winshear`, writable by administrators only): the values that were there, newest change first.
  A value something else changed later is left alone unless forced. What only a person can do is reported and stays listed.
- **System apps**: the end-of-life mark that lets Windows remove them is always taken away again; left behind, it breaks cumulative updates.

## Disk

- **Nothing is removed by itself.** Only two lists have boxes to tick: folders with proof that they come back by themselves (`engine/leftovers.json`) and files with the same content.
  They go to the recycle bin, after a question. Windows and program folders are refused by the engine too.
- **A person's files are touched with that person's rights**, not as administrator, so a folder swapped for a link gains nobody anything.
- **Compressing a folder is not in the undo list**: the same button, or `compress -Undo`, leaves it as it was. The content never changes.

## Rejected on purpose

- Blocking with the hosts file or the firewall, `/ResetBase`, bypasses of Tamper Protection, and undocumented feature-flag ids.
- Removing `Client.CBS` or `Client.Core` (Explorer or search die), and disabling DoSvc, BITS or WaaSMedicSvc.
- Registry values without proof: each one is in the catalogue, under `rejected`, with its reason.

## Known limits

- After a restart Windows installs the widgets app again with Strong and Extreme. The button stays off thanks to the policy.
- Accounts created later do not get the per-user settings: run it in each.
- Store apps come back only for the account that runs undo.
- The tool runs as administrator: do not extract it into a folder that others can write to.
- Edge policies for personal accounts are unproven, and each entry says so.

## Next

- A monthly update with Extreme applied, and the rest of "Not tested" in [TESTING.md](TESTING.md).
- Windows 10, Home and Pro in the test machine.
- Unused network drivers: Microsoft documents them as removable, but it needs a procedure that keeps every driver the PC could need.
