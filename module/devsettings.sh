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

enabled_entries() {
	for s in $SWITCHES; do
		eval "v=\$config_dev_$s"
		[ "$v" = 1 ] && entries "$s"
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
