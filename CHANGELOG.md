# Changelog

# v0.0.79-kx1

- Merged upstream BRENE v0.0.78, v0.0.79 and the commits after it: Hide ADB socket, Expose sus paths to root allowed apps, verified boot hash spoofing (back, at post-fs-data), BreZygisk Unmount, all Vector Zygisk libraries hidden, com.resukisu.resukisu.dev directories, new entries in the detectable modules list
- "Hide third party apps" is gone upstream. If it was on, installing this switches on its replacement, "Hide all app uids >= 10000"
- The new rules are in the SuSFS LKM ledger, so switching Hide ADB socket or Hide Vector Injection off removes them at once
- webui: "Expose sus paths to root allowed apps" is greyed out where SuSFS has no SUS_PATH_UID_FILTER
- fix: installing without rebooting deleted the fake files (such as the spoofed hosts) that apps were still being redirected to; they are now reset on the next boot
- fix: "Expose sus paths to root allowed apps" passed empty entries to SuSFS when the allowlist or the custom list was empty

# v0.0.77-kx5

- fix: Cgroup UID Hide after a soft reboot said none of the target apps were installed. sys.boot_completed stays 1 across a soft reboot, so the watcher scanned before the new package manager answered; it now waits for it and retries every 5 s while it doesn't answer
- fix: Cgroup UID Hide "Check now" could do nothing; the watcher also checks for a rescan request and a dead inotifyd every 30 s, and the WebUI waits for the watcher's answer and shows it
- fix: Cgroup UID Hide "Restart watcher" could say it couldn't start while the new watcher came up; it now goes by whether a new watcher appears
- Android > Advanced: a setting this ROM doesn't have is greyed out and no longer applied. BRENE looks for its key in the framework, services, Settings and SystemUI code once per build (e.g. predictive back's enable_back_animation is gone on Android 16 / HyperOS 3)

# v0.0.77-kx4

- SuSFS LKM (susfs4ksu-for-lkm): BRENE deletes its previous rule through /proc/susfs_{path,map,open_redirect,kstat} before adding it again, so soft reboots and hot installs no longer stack rules (sus_map holds 64). Each rule is recorded in /data/adb/brene/lkm_rules with the feature that added it; post-fs-data drops them all and post-boot adds back the ones still switched on
- webui (LKM only): switching a feature off removes its rules at once; the SUSFS page shows BRENE's rule counts next to the kernel's and can remove the rules of every switched-off feature. Built-in SuSFS is unchanged
- webui: the Cgroup UID Hide, PropSerial and device settings logs moved to the Info page, next to BRENE's own logs
# v0.0.77-kx3

- add: device settings enforcer (from Dev Settings Enforcer v2.0) under Android > Advanced: cached apps freezer, tethering hardware acceleration, mobile data always active off, predictive back, screen share protections off, force resizable, non-resizable in multi-window, grammatical gender. All off by default; installing over an enabled Dev Settings Enforcer switches on what its settings.conf enforced and disables it

# v0.0.77-kx2

- Renamed to BRENE+, kaixenberg added to the authors
- webui: Cgroup UID Hide is greyed out where it isn't needed, i.e. where SELinux already stops apps from looking into /sys/fs/cgroup/apps (checked through /sys/fs/selinux/access for the untrusted_app domains); the SUSFS page says which applies
- Released on kaixenberg/BRENE, so the manager's update check works

# v0.0.77-kx1 (kaixenberg fork)

- add: Cgroup UID Hide (from CgroupUidHide v3.4) with targets, status, Check now, Restart watcher and log on the Hiding page
- add: ServiceHider (from ServiceHiderZygisk v1.2) with an app list instead of packages/ marker files
- add: PropSerial and NoAdbRoot switches on the ROM page
- webui: grey out options the installed SuSFS doesn't support (UID filters, open_redirect, sus_path_loop)
- install: take over enabled standalone copies of those modules
- updateJson points to kaixenberg/BRENE

# Supports SUSFS 2.2.0, 2.3.0, 2.4.0 and 2.4.0+ (2.5.0?)

- Revert "drop: Spoof verified boot hash property"
- improve: move Verified Boot Hash Property spoofing to post-fs-data stage
- add: BreZygisk Unmount toggle
- disable: Hide third party apps
- webui: fix: BreZygisk Unmount file not being created
- add: Hide ADB socket
- improve: Hide KernelSU directories: add com.resukisu.resukisu.dev package name
- webui: add BetterKnownInstalled (BKI) module (detectable module)
- webui: update the Integrity Box module id
- webui: minor changes
