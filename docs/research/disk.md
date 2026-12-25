# The disk: how it is read

Facts found out while writing `engine/disk.cs`, and what was left out on purpose.

## Facts worth keeping

- `Get-Volume` counts as used the storage **reserved** for updates (6.2 GB in the test machine), which is in no file. `FSCTL_GET_NTFS_VOLUME_DATA` gives it (`TotalReserved`).
- The size of a stream compressed or with holes is at offset 64 of its header (`TotalAllocated`), not at 40. A WOF file has its data in the stream `WofCompressedData` and zero in the usual one: adding up every stream is right without special cases.
- `$BadClus` claims the size of the whole drive: leave it out.
- NVMe: property 49 with protocol 3, type 2, value 2. ATA statistics: property **50**, protocol 2, type 2, value 4, page in the last number (1 general, 3 surface, 4 errors, 7 SSD wear). Bits 7 and 6 of the last byte of each value say whether it is there and valid.
- A COM object kept between calls dies with its thread: background work that caches one must not run in short-lived STA threads.
- **`SHFileOperation` deletes for good, without a word, when the recycle bin is turned off**, even with `FOF_WANTNUKEWARNING`, which Microsoft documents as asking first (seen on 26100, 2026-12-25). `IFileOperation` with `FOFX_RECYCLEONDELETE` tells before each item whether it goes to the bin (`TSF_DELETE_RECYCLE_IF_POSSIBLE`); without that mark we refuse. A file too big for the bin does have the mark, and there Windows asks.

## Left out, and why

- **Old chats, sessions and history of programs**: they are the person's, and do not come back.
- **Logs of a few KB, recent-file lists and settings of programs**: it frees little and loses things people want.
- **Installer cache (`C:\Windows\Installer`) orphans**: Microsoft says not to delete from there; repairing or uninstalling a program can fail later.
- **LZX compression**: smaller, but costs processor on every read. Microsoft offers it for files that are hardly ever read.
- **Erasing free space, "SSD boosters", registry cleaners, prefetch**: no gain, or wear.
- **Deduplication with hard links or block clones**: changing one file would change the other, or needs ReFS.
- **ATA SMART by vendor tables**: the standard statistics log covers the modern disks. An old disk without it falls back to what Windows says.
- **A disk speed test**: it writes gigabytes to tell a number nobody can act on.
