#!/system/bin/sh
# Device settings enforcer (merged from Dev Settings Enforcer v2.0).
# Each config_dev_* switch enforces one setting, prop or device_config flag on
# every boot; switched off, BRENE leaves that setting alone.
#
# usage: devsettings.sh prop      props only (post-fs-data, before system_server)
#        devsettings.sh settings  settings and device_config, once settings works (service stage)
#        devsettings.sh boot      settings and device_config again after boot completes
#        devsettings.sh now       everything, from the WebUI
#        devsettings.sh entries <switch>   print a switch's entries (used by customize.sh)
#        devsettings.sh support   print "<switch> 1|0": does this ROM know the setting (WebUI)

PERSISTENT_DIR=${BRENE_DIR:-/data/adb/brene}
LOG=$PERSISTENT_DIR/devsettings.log
STAGE=$1

[ -f "$PERSISTENT_DIR/config.sh" ] && . "$PERSISTENT_DIR/config.sh"

# The entries of one switch, one per line: prop|global|secure|system|config ...
entries() {
	case "$1" in
		cached_apps_freezer)
			echo "global cached_apps_freezer enabled"
			echo "config activity_manager_native_boot use_freezer true"
			echo "prop persist.device_config.activity_manager_native_boot.use_freezer true"
			;;
		grammatical_gender)
			case "$config_dev_grammatical_gender_value" in 0 | 1 | 2 | 3) ;; *) config_dev_grammatical_gender_value=0 ;; esac
			echo "prop persist.sys.grammatical_gender $config_dev_grammatical_gender_value"
			;;
		tether_offload) echo "global tether_offload_disabled 0" ;;
		mobile_data_always_on_off) echo "global mobile_data_always_on 0" ;;
		back_animation) echo "global enable_back_animation 1" ;;
		screen_share_protections_off) echo "global disable_screen_share_protections_for_apps_and_notifications 1" ;;
		force_resizable) echo "global force_resizable_activities 1" ;;
		non_resizable_multi_window) echo "global enable_non_resizable_multi_window 1" ;;
	esac
}
SWITCHES="cached_apps_freezer grammatical_gender tether_offload mobile_data_always_on_off back_animation screen_share_protections_off force_resizable non_resizable_multi_window"

# Does the ROM know a switch's setting? Settings keys and props are plain
# strings in the code that reads them, so search the dex of framework.jar,
# services.jar, the Settings app and SystemUI for the switch's first key (a
# key in `settings list` proves nothing: this script may have written it).
# Cached per build in $SUPPORT; until it exists every switch counts as known.
SUPPORT=$PERSISTENT_DIR/devsettings_support
key_of() { entries "$1" | head -n 1 | awk '{ print $2 }'; }
build_support() {
	fp=$(getprop ro.build.fingerprint)
	[ "$(head -n 1 "$SUPPORT" 2> /dev/null)" = "$fp" ] && return 0
	uz=unzip
	[ -x /data/adb/ksu/bin/busybox ] && uz="/data/adb/ksu/bin/busybox unzip"
	srcs="/system/framework/framework.jar /system/framework/services.jar"
	for pkg in com.android.settings com.android.systemui; do
		srcs="$srcs $(pm path "$pkg" < /dev/null 2> /dev/null | head -n 1 | sed 's/^package://')"
	done
	keys=$PERSISTENT_DIR/.devsettings_keys
	for s in $SWITCHES; do key_of "$s"; done > "$keys"
	# one streamed pass over all the dex for every key
	found=$(for j in $srcs; do
		[ -f "$j" ] || continue
		for d in $($uz -l "$j" 2> /dev/null | awk '$4 ~ /^classes[0-9]*\.dex$/ { print $4 }'); do
			$uz -p "$j" "$d" 2> /dev/null
		done
	done | grep -aoF -f "$keys" | sort -u)
	rm -f "$keys"
	# no key at all: the code couldn't be read, so don't grey anything out
	[ -n "$found" ] || return 1
	{
		echo "$fp"
		for s in $SWITCHES; do
			echo "$found" | grep -qxF "$(key_of "$s")" && echo "$s 1" || echo "$s 0"
		done
	} > "$SUPPORT.new" && mv -f "$SUPPORT.new" "$SUPPORT"
}
supported() {
	[ "$(head -n 1 "$SUPPORT" 2> /dev/null)" = "$(getprop ro.build.fingerprint)" ] || return 0
	! grep -qx "$1 0" "$SUPPORT"
}

enabled_entries() {
	for s in $SWITCHES; do
		eval "v=\$config_dev_$s"
		[ "$v" = 1 ] && supported "$s" && entries "$s"
	done
}

apply() { # apply <stage label> <prop|settings|all>
	enabled_entries | while read -r type a b c; do
		case "$type" in
			prop)
				[ "$2" = settings ] && continue
				resetprop -n "$a" "$b" 2> /dev/null || setprop "$a" "$b"
				echo "$1: prop $a=$(getprop "$a")" >> "$LOG"
				;;
			global | secure | system)
				[ "$2" = prop ] && continue
				settings put "$type" "$a" "$b" < /dev/null
				echo "$1: $type $a=$(settings get "$type" "$a" < /dev/null)" >> "$LOG"
				;;
			config)
				[ "$2" = prop ] && continue
				device_config put "$a" "$b" "$c" < /dev/null
				echo "$1: config $a/$b=$(device_config get "$a" "$b" < /dev/null)" >> "$LOG"
				;;
		esac
	done
}

if [ "$STAGE" = entries ]; then
	entries "$2"
	exit 0
fi
if [ "$STAGE" = support ]; then
	build_support
	for s in $SWITCHES; do
		supported "$s" && echo "$s 1" || echo "$s 0"
	done
	exit 0
fi

[ -n "$(enabled_entries)" ] || exit 0

case "$STAGE" in
	prop)
		echo "=== boot $(date) ===" > "$LOG"
		apply post-fs-data prop
		;;
	settings)
		i=0
		until settings get global adb_enabled < /dev/null > /dev/null 2>&1; do
			sleep 0.2
			i=$((i + 1))
			[ $i -ge 900 ] && break
		done
		build_support
		apply settings-ready settings
		;;
	boot)
		sleep 5
		apply boot-completed settings
		;;
	now)
		apply webui all
		;;
esac
