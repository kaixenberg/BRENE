# BRENE - Root hiding module for KernelSU with SUSFS support and more

This module is used for installing a userspace helper tool called ksu_susfs and susfs (They are the same binary) into /data/adb/ksu/bin/ to communicate with SUSFS kernel.

More information soon.

## BRENE+ (this fork)

BRENE+ is a fork of [rrr333nnn333/BRENE](https://github.com/rrr333nnn333/BRENE) that absorbs five
small modules. It keeps `id=brene`, so it installs over upstream BRENE, and its
`updateJson` points here. Every merged feature has its own switch and is off by
default; with all of them off, BRENE behaves exactly like upstream.

| Switch (WebUI page) | From | What it does |
| --- | --- | --- |
| Hide cgroup UID folders (Hiding) | [CgroupUidHide](https://github.com/kaixenberg/CgroupUidHide) v3.4 | Only useful where SELinux lets apps look into `/sys/fs/cgroup/apps` (e.g. HyperOS); the WebUI asks the kernel (`/sys/fs/selinux/access`) and greys it out elsewhere. Watcher (`cgroupuidhide.sh`) that adds SuSFS `sus_path_loop` entries for `/sys/fs/cgroup/apps/uid_N` of every app the watched apps can't see. Targets, status, Check now, Restart watcher and log are on the Hiding page. State lives in `/data/adb/brene/cgroupuidhide/`. |
| Hide LineageOS services (ROM) | [ServiceHiderZygisk](https://github.com/kaixenberg/ServiceHiderZygisk) v1.2 | ZygoteLoader Zygisk library + dex (`servicehider/`, source in `src/servicehider/`). The app list (`/data/adb/brene/service_hider_targets.txt`) replaces the `packages/<pkg>` marker files; `servicehider.sh` puts the library and markers in place at post-fs-data, or removes them when off. Reboot to apply. |
| Clear ro.* property serials (ROM) | [PropSerial](https://github.com/kaixenberg/PropSerial) v1 | Runs `tools/propserial` (source in `src/propserial/`) at post-fs-data, after the post-boot stage, and 60 s later. Log: `/data/adb/brene/propserial.log`. |
| Android > Advanced: cached apps freezer, tethering offload, mobile data always on off, predictive back, screen share protections off, force resizable, non-resizable multi-window, grammatical gender | Dev Settings Enforcer v2.0 | `devsettings.sh` applies each switched-on entry: props at post-fs-data, settings/device_config as soon as `settings` works (service.sh) and again after boot. Switching one off stops enforcing it and leaves the value as is. Log: `/data/adb/brene/devsettings.log`. |
| Drop shell → su transition (ROM) | [NoAdbRoot](https://github.com/kaixenberg/NoAdbRoot) v1 | `ksud sepolicy patch "deny shell su process transition"` at post-fs-data. Switching it off takes a reboot. |

On the SuSFS LKM ([susfs4ksu-for-lkm](https://github.com/inforcqb/susfs4ksu-for-lkm)),
rules outlive a soft reboot and a hot install, and the `ksu_susfs` CLI can only
add them. BRENE+ deletes each of its rules through the LKM's `/proc/susfs_*`
nodes before adding it again, and records it in `/data/adb/brene/lkm_rules`
with the feature that added it. `lkm.sh` drops a feature's rules when its switch
goes off (no reboot), and post-fs-data drops them all before post-boot adds back
the ones still on. Rules other modules add are never touched.

Installing this over a device that has one of those modules enabled switches the
matching feature on, carries its settings over (CgroupUidHide's `targets.txt`,
ServiceHider's `packages/`), and disables the standalone module.

The WebUI also checks what the installed SuSFS supports (`ksu_susfs show
enabled_features`, `/proc/config.gz`, the CLI's usage text, the LKM's
`/proc/susfs_path`) and greys out options that need a missing feature:
PRIORITY_UID_FILTER (hide all app uids ≥ 10000), SUS_PATH_UID_FILTER (expose
sus paths to root allowed apps), OPEN_REDIRECT with its uid scheme (hosts, libstagefright,
LineageOS strings), and `add_sus_path_loop` (Cgroup UID Hide, PATH LOOP tab).

Build the zip with `./build.sh` (needs `python3`; set `ANDROID_NDK_HOME` to rebuild `propserial`).

## Screenshots

<table>
  <tr>
    <td><img src="./images/1.jpg"></td>
    <td><img src="./images/2.jpg"></td>
    <td><img src="./images/3.jpg"></td>
  <tr>
  <tr>
    <td><img src="./images/4.jpg"></td>
    <td><img src="./images/5.jpg"></td>
    <td><img src="./images/6.jpg"></td>
  <tr>
  <tr>
    <td><img src="./images/7.jpg"></td>
    <td><img src="./images/8.jpg"></td>
    <td><img src="./images/9.jpg"></td>
  <tr>
  <tr>
    <td><img src="./images/10.jpg"></td>
  <tr>
</table>

## Supported Versions

- `susfs4ksu` 2.2.0, 2.3.0 and 2.3.0+

## Hiding Features

- Hide All Items in `/data/local/tmp`
- Hide All Items in `/sdcard/Android/[data|media|obb]`
- Hide Folders of `Rooted Apps`
- Hide Folders of `Custom Recovery`
- Hide some traces caused by some `Custom Kernels`
- Hide some map traces caused by `Font Modules`
- Hide some map traces caused by `Zygisk Modules`
- Hide Suspicious Mounts For Non Su Processes

## Spoofing Features

- Spoof some `Android System Properties`
- Spoof the sus `'su'` tcontext shown in avc log

## Credits

- [`Magisk`](https://github.com/topjohnwu/Magisk)
- [`KernelSU`](https://github.com/tiann/KernelSU)
- [`susfs4ksu`](https://gitlab.com/simonpunk/susfs4ksu)
- [`KOWX712`](https://github.com/KOWX712)

## License

BRENE is licensed under [AGPL 3.0](./LICENSE). You can read more about it on [Open Source Initiative](https://opensource.org/licenses/AGPL-3.0).
