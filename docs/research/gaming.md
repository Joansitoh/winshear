# Gaming tweaks that do nothing, and why

No entry of winshear promises more FPS: no source we could check measures a gain from any registry "gaming tweak" on current Windows.

## Left out

- **NetworkThrottlingIndex**: limits how many packets are processed [while audio or video plays](https://learn.microsoft.com/en-us/archive/blogs/markrussinovich/vista-multimedia-playback-and-network-throughput), so that the sound does not stutter. We found no published measurement of a gain in games without it.
- **SystemResponsiveness = 0**: [Microsoft](https://learn.microsoft.com/en-us/windows/win32/procthread/multimedia-class-scheduler-service) says values below 10 count as 20, the default. The famous "0" does nothing.
- **MMCSS "Games" task (GPU Priority, SFIO Priority, Clock Rate...)**: the same page says GPU Priority is not yet used, SFIO Priority is not used and the clock rate guarantee was removed in Windows 7. The rest only applies to programs that register that task.
- **TcpAckFrequency / TCPNoDelay**: [Microsoft](https://learn.microsoft.com/en-us/troubleshoot/windows-server/networking/registry-entry-control-tcp-acknowledgment-behavior) advises against changing the ACK behaviour without careful study. It is TCP only; a lot of game traffic is UDP.
- **Win32PrioritySeparation**: the client default (2) already behaves like the dialog's "Programs" value 0x26 ([Microsoft archive](https://learn.microsoft.com/en-us/archive/blogs/embedded/master-your-quantum), XP era). We found no published measurement of a gain in games.
- **LargeSystemCache / DisablePagingExecutive**: XP and Server 2003 settings; no current Microsoft guidance or measurement.
- **SvcHostSplitThresholdInKB**: since Windows 10 1703 services are split on PCs with more than 3.5 GB, for [reliability and security](https://learn.microsoft.com/en-us/windows/application-management/svchost-service-refactoring). Undoing it saves a little memory and loses that.
- **Timer resolution**: since Windows 10 2004 a program's request [no longer affects the others](https://learn.microsoft.com/en-us/windows/win32/api/timeapi/nf-timeapi-timebeginperiod). Environment variables such as `TIMER_RESOLUTION` or `*_MAX_PENDING_INTERRUPTS` are read by nothing.
- **Shorter shutdown timeouts / AutoEndTasks**: they kill programs before they save.
- **StartupDelayInMSec**: undocumented, no published measurement; it reorders sign-in, it does not speed up boot. Revisit if someone measures it.
- **Fullscreen optimisation flags (`GameDVR_FSE*`)**: undocumented. Disabling ["Optimizations for windowed games"](https://support.microsoft.com/en-us/topic/3f006843-2c7e-4ed0-9a5e-f9389e535952) goes the wrong way for latency.
- **MPO / OverlayTestMode**: a flicker workaround, not performance, so there is no entry for it.
- **High / Ultimate performance plan, disabling CPU idle states, core parking**: no published game measurement, and more heat and power. Disabling idle states can also hurt boost clocks and single-thread speed.
- **Mouse curves and queue sizes, RawMouseThrottle**: Windows 11 [throttles only background mouse listeners](https://blogs.windows.com/windowsdeveloper/2023/05/26/delivering-delightful-performance-for-more-than-one-billion-users-worldwide/).
- **StorNVMe, DXGKrnl, DWM and Direct3D value packs**: invented or undocumented names.
- **Game Mode**: on by default, and [Microsoft](https://learn.microsoft.com/en-us/training/modules/optimize-windows-gaming/4-performance-gaming-features) describes it as helping games. Left alone.
- **Turning IPv6 off**: [Microsoft](https://learn.microsoft.com/en-us/troubleshoot/windows-server/networking/configure-ipv6-in-windows) says not to; preferring IPv4 is the recommended value.

## What breaks, by build

- `GlobalTimerResolutionRequests` exists only in Windows 11 and Server 2022+ kernels.
- HAGS needs Windows 10 2004 (19041) plus GPU and driver support.
- Modern Standby policies only matter on S0 hardware, and today only restrict Wi-Fi.
- AllowGameDVR is documented for Pro, Enterprise, Education and IoT. On Home the per-user values in the same entry do the job.
- Removing Game Bar is in `apps.game-bar`: games may then ask for an app for `ms-gamingoverlay`, and some AMD X3D processors rely on it. `gaming.game-captures` does not remove it.
