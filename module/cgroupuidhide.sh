#!/system/bin/sh
# Hides /sys/fs/cgroup/apps/uid_N for every app UID that a target app cannot see.
#
# Android keeps a uid_N cgroup folder for every app that has run since boot,
# including apps hidden from the target (Hide My Applist etc.) and apps
# uninstalled since boot. A target that walks uid_10000..uid_19999 and finds a
# folder whose UID has no visible package knows something is hidden.
#
# For each target, this lists the packages the target's own UID can see. It
# adds a SuSFS sus_path_loop entry for the UID of every package the target
# can't see, whether or not its folder exists yet, and for every existing
# folder with no visible package (apps uninstalled since boot).
#
# Android deletes a uid_N folder when the app's last process dies and creates
# a new one (new inode) when it starts again. Built-in SuSFS re-flags loop
# entries by path on each app spawn, but the SuSFS LKM (susfs4ksu-for-lkm)
# pins the inode a rule first resolved to, and stops retrying unresolved rules
# after 2 minutes. So the watcher also watches /sys/fs/cgroup/apps and
# re-registers a hidden UID's rule the moment its folder is created.
#
# Otherwise it sleeps until something changes: the installed package list,
# Hide My Applist's config, targets.txt, a `rescan` request, or the module
# being disabled. A full check also runs every 10 minutes as a backstop.
# It writes its state into $CONF/status, which BRENE's WebUI shows.
#
# Merged from kaixenberg/CgroupUidHide v3.4. BRENE starts it from
# boot-completed.sh and the WebUI when config_cgroup_uid_hide=1; it exits
# when that is switched off or BRENE is disabled or removed.

ID=brene
PERSISTENT_DIR=/data/adb/brene
CONF=$PERSISTENT_DIR/cgroupuidhide
SUSFS=/data/adb/ksu/bin/susfs
CG=/sys/fs/cgroup/apps
BACKSTOP=600     # seconds between checks when nothing happens
SETTLE=3         # seconds to wait for a burst of events to finish

# Leave the cgroups of whatever started this. Started from the manager's
# installer or WebUI, the watcher would sit in the manager app's cgroup, which
# Android freezes when the app goes to the background and kills with the app.
for f in /sys/fs/cgroup/cgroup.procs /dev/memcg/cgroup.procs /dev/cpuset/cgroup.procs \
         /dev/cpuctl/cgroup.procs /dev/stune/cgroup.procs; do
    [ -e "$f" ] && echo $$ > "$f" 2>/dev/null
done

mkdir -p "$CONF"
BOOT=$(cat /proc/sys/kernel/random/boot_id)
LOG=$CONF/log
HIDDEN=$CONF/hidden   # first line is the boot id, then one UID per line
FIFO=$CONF/.events.$$
LKM_CTL=/proc/susfs_path   # control node of the SuSFS LKM, absent with built-in SuSFS

log() { echo "$(date '+%m-%d %H:%M:%S') $*" >> "$LOG"; }

# status <state> <text>: state is one of active, waiting, error, stopped.
status() {
    printf 'state=%s\ntext=%s\npid=%s\ntime=%s\n' "$1" "$2" "$$" "$(date +%s)" > "$CONF/status"
}

# 0 = usable, 1 = no ksu_susfs, 2 = kernel lacks SUS_PATH (or SuSFS not loaded),
# 3 = ksu_susfs too old for add_sus_path_loop.
susfs_check() {
    [ -x "$SUSFS" ] || return 1
    "$SUSFS" show enabled_features 2>/dev/null | grep -qx CONFIG_KSU_SUSFS_SUS_PATH || return 2
    "$SUSFS" 2>&1 | grep -q add_sus_path_loop || return 3
    return 0
}

for bb in /data/adb/ksu/bin/busybox /data/adb/ap/bin/busybox /data/adb/magisk/busybox; do
    [ -x "$bb" ] && break
done

# One watcher per boot: a new one (install or update) replaces the old one.
# The pid file holds "<boot id> <watcher pid> [<inotifyd pid>]".
if read -r b pid ino 2>/dev/null < "$CONF/pid" && [ "$b" = "$BOOT" ]; then
    # SIGKILL: an old watcher may be frozen (see above), and frozen tasks never
    # run a TERM trap. Its inotifyd goes with it.
    grep -q cgroupuidhide "/proc/$pid/cmdline" 2>/dev/null && kill -9 "$pid" 2>/dev/null
    [ -n "$ino" ] && grep -q inotifyd "/proc/$ino/cmdline" 2>/dev/null && kill -9 "$ino" 2>/dev/null
fi
rm -f "$CONF"/.events.*
echo "$BOOT $$" > "$CONF/pid"

# Started to replace a running watcher after the feature was switched off.
if ! grep -qx "config_cgroup_uid_hide=1" "$PERSISTENT_DIR/config.sh" 2>/dev/null; then
    status stopped "Switched off · UIDs hidden this boot stay hidden until reboot"
    exit 0
fi

# SuSFS can't remove entries, so the list of UIDs added this boot is kept to
# avoid adding the same path twice.
if [ "$(head -n 1 "$HIDDEN" 2>/dev/null)" != "$BOOT" ]; then
    echo "$BOOT" > "$HIDDEN"
    : > "$LOG"
fi

# The package manager answers `cmd package` (as root and as the target's UID).
pm_ready() {
    cmd package list packages -U android < /dev/null 2>/dev/null | grep -q '^package:android uid:'
}

status waiting "Waiting for boot to finish"
until [ "$(getprop sys.boot_completed)" = 1 ]; do sleep 5; done
# sys.boot_completed stays 1 across a soft reboot (only userspace restarts), so
# also wait for the new system_server's package manager.
status waiting "Waiting for the package manager"
i=0
until pm_ready; do
    sleep 2; i=$((i + 1))
    [ "$i" = 150 ] && log "package manager not answering after 5 min; going on"
    [ "$i" -ge 150 ] && break
done
[ -d "$CG" ] || { status error "$CG doesn't exist on this ROM"; log "$CG missing, exiting"; exit 1; }

# SuSFS may be a module that loads late, so keep checking instead of giving up.
logged=""
while :; do
    susfs_check; rc=$?
    [ "$rc" = 0 ] && break
    case "$rc" in
        1) msg="ksu_susfs not found" ;;
        2) msg="SuSFS SUS_PATH isn't available in this kernel" ;;
        3) msg="ksu_susfs is too old (no add_sus_path_loop)" ;;
    esac
    status error "$msg"
    [ "$logged" = "$rc" ] || { log "$msg; checking again every 30 s"; logged=$rc; }
    sleep 30
done

targets() {
    sed -e 's/#.*//' -e 's/[[:space:]]//g' "$CONF/targets.txt" 2>/dev/null | grep -v '^$'
}

uids_of() {   # package list on stdin -> sorted unique UIDs
    sed -n 's/.* uid://p' | tr ',' '\n' | sort -u
}

# UIDs (one per line) that some target can't see, in the target's own user
# range: every package UID plus every existing uid_N folder, minus what the
# target sees. Also records watched targets in $CONF/.watched.
invisible() {
    ls "$CG" | sed -n 's/^uid_\([0-9]*\)$/\1/p' > "$CONF/.folders"
    for user in $(ls /data/user 2>/dev/null); do
        case "$user" in *[!0-9]*) continue ;; esac
        # Always pipe cmd: it passes its stdout to system_server, which SELinux
        # won't let write to a file under /data/adb.
        cmd package list packages -U --user "$user" < /dev/null 2>/dev/null | cat > "$CONF/.all"
        for pkg in $(targets); do
            uid=$(grep -m 1 "^package:$pkg uid:" "$CONF/.all" | sed 's/.* uid://; s/,.*//')
            [ -n "$uid" ] || continue
            echo "$pkg" >> "$CONF/.watched"
            lo=$((user * 100000 + 10000)); hi=$((user * 100000 + 19999))
            "$bb" setuidgid "$uid" cmd package list packages -U --user "$user" < /dev/null 2>/dev/null |
                uids_of > "$CONF/.visible"
            [ -s "$CONF/.visible" ] || continue   # don't hide everything if the call failed
            { uids_of < "$CONF/.all"; cat "$CONF/.folders"; } |
                awk -v lo="$lo" -v hi="$hi" '$1 >= lo && $1 <= hi' | sort -u |
                comm -23 - "$CONF/.visible"
        done
    done | sort -u
    rm -f "$CONF/.visible" "$CONF/.all" "$CONF/.folders"
}

# Point a hidden UID's rule at its folder's current inode (no-op if the folder
# doesn't exist). The LKM keeps a rule on the inode it first saw, so drop and
# re-add the rule; built-in SuSFS just needs the new inode flagged.
refresh() {
    p="$CG/uid_$1"
    [ -d "$p" ] || return 0
    if [ -e "$LKM_CTL" ]; then
        echo "del $p" > "$LKM_CTL" 2>/dev/null
        echo "add $p" > "$LKM_CTL" 2>/dev/null ||
            "$SUSFS" add_sus_path_loop "$p" >/dev/null 2>&1
    else
        "$SUSFS" add_sus_path "$p" >/dev/null 2>&1
    fi
}

check() {
    # An empty list means the package manager isn't answering (soft reboot,
    # system_server restart): not "no targets installed". Ask to retry soon.
    if ! pm_ready; then
        RETRY=1
        status waiting "Waiting for the package manager"
        return
    fi
    RETRY=0
    : > "$CONF/.watched"
    n=0; failed=0; NEW=""
    for uid in $(invisible); do
        grep -qx "$uid" "$HIDDEN" && continue
        if "$SUSFS" add_sus_path_loop "$CG/uid_$uid" >/dev/null 2>&1; then
            echo "$uid" >> "$HIDDEN"
            NEW="$NEW $uid"
            n=$((n + 1))
        else
            failed=$((failed + 1))
            log "add_sus_path_loop failed for uid_$uid"
        fi
    done
    # Folders recreated while nobody was watching (soft reboot, watcher restart)
    # still have rules on their old inodes.
    for uid in $(tail -n +2 "$HIDDEN"); do
        case " $NEW " in *" $uid "*) continue ;; esac
        refresh "$uid"
    done
    total=$(($(wc -l < "$HIDDEN") - 1))
    apps=$(sort -u "$CONF/.watched" | wc -l)
    rm -f "$CONF/.watched"
    [ "$n" -gt 0 ] && log "hid $n more UIDs ($total this boot)"
    if [ "$failed" -gt 0 ]; then
        status error "SuSFS refused $failed UIDs · $total hidden"
    elif [ "$apps" -eq 0 ]; then
        status waiting "None of the target apps are installed · $total UIDs hidden"
    else
        status active "Watching $apps app(s) · $total UIDs hidden"
    fi
}

enabled() {
    grep -qx "config_cgroup_uid_hide=1" "$PERSISTENT_DIR/config.sh" 2>/dev/null
}
stopped() {
    [ -e /data/adb/modules/$ID/disable ] || [ -e /data/adb/modules/$ID/remove ] || ! enabled
}

# Event source: busybox inotifyd, one line per event ("<events> <dir> <name>").
# /sys/fs/cgroup/apps: a uid_N folder was created (handled right away).
# /data/system: packages.list is rewritten on every install, update and removal.
# Hide My Applist's folder: its config changes. $CONF: targets.txt or rescan.
# The module folder: disable or remove flags. BRENE's folder: config.sh, so
# switching the feature off stops the watcher.
INO=""
RETRY=0
start_inotifyd() {
    [ -n "$INO" ] && kill "$INO" 2>/dev/null
    set -- "$CG:n" /data/system:wy "$CONF:wyn" "$PERSISTENT_DIR:wyn"
    # inotifyd gives up if any folder is missing, so only pass ones that exist.
    [ -d "/data/adb/modules/$ID" ] && set -- "$@" "/data/adb/modules/$ID:n"
    for d in /data/misc/hide_my_applist_*; do
        [ -d "$d" ] && set -- "$@" "$d:wy"
    done
    "$bb" inotifyd - "$@" < /dev/null > "$FIFO" 2>/dev/null &
    INO=$!
    echo "$BOOT $$ $INO" > "$CONF/pid"
}
# inotifyd still running? (kill -0 succeeds on a zombie; its cmdline is empty)
ino_alive() {
    grep -q inotifyd "/proc/$INO/cmdline" 2>/dev/null
}
# Handle one event. Returns 0 when it calls for a full check.
on_event() {   # $1 = dir, $2 = name
    if [ "$1" = "$CG" ]; then
        case "$2" in
            uid_*) grep -qx "${2#uid_}" "$HIDDEN" && refresh "${2#uid_}" ;;
        esac
        return 1
    fi
    case "$1:$2" in
        /data/system:packages.list|*/hide_my_applist_*:config.json) return 0 ;;
        "$CONF":targets.txt|"$CONF":rescan) return 0 ;;
        /data/adb/modules/$ID:disable|/data/adb/modules/$ID:remove) return 0 ;;
        "$PERSISTENT_DIR":config.sh) enabled || return 0 ;;
    esac
    return 1
}
cleanup() {
    [ -n "$INO" ] && kill "$INO" 2>/dev/null
    rm -f "$FIFO"
}
trap 'cleanup; exit 0' TERM INT HUP
trap cleanup EXIT

rm -f "$FIFO"; mkfifo "$FIFO"
exec 3<> "$FIFO"   # held open read-write so inotifyd never blocks on a missing reader
start_inotifyd
log "watcher started (pid $$, event-driven)"

while :; do
    if stopped; then
        log "switched off, or BRENE disabled or removed; exiting"
        status stopped "Stopped until reboot · hidden UIDs stay hidden until then"
        exit 0
    fi
    rm -f "$CONF/rescan"
    # stdin must not be the event FIFO: `cmd` returns nothing when it is.
    check </dev/null
    ino_alive || { log "inotifyd exited, restarting it"; start_inotifyd; }

    # Sleep until a relevant event or the backstop timeout (5 s while the
    # package manager isn't answering). After one, wait for the burst to settle
    # so an install or a config save is handled once. Wake every 30 s anyway, so
    # a `rescan` request or a dead inotifyd is seen even if no event comes.
    if [ "$RETRY" = 1 ]; then deadline=$((SECONDS + 5)); else deadline=$((SECONDS + BACKSTOP)); fi
    while left=$((deadline - SECONDS)); [ "$left" -gt 0 ]; do
        [ "$left" -gt 30 ] && left=30
        if ! read -t "$left" -r ev dir name <&3; then
            [ -e "$CONF/rescan" ] && break
            ino_alive || break
            continue
        fi
        on_event "$dir" "$name" </dev/null || continue
        # Let the burst settle, still handling folder creations as they come.
        while read -t "$SETTLE" -r ev dir name <&3; do
            on_event "$dir" "$name" </dev/null
        done
        break
    done
done
