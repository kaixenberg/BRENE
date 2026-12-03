#!/system/bin/sh
# SuSFS LKM (susfs4ksu-for-lkm) rule ledger. With the LKM, rules outlive a soft
# reboot and a hot install, and /proc/susfs_{path,map,open_redirect,kstat}
# can delete them. utils.sh records each rule BRENE adds in $LEDGER as
# "<feature> <path|map|redirect|kstat> <path>"; the feature is the config key
# (without config_) or custom_* list that added it.
#
# usage: lkm.sh drop <feature>  delete the rules a feature added (WebUI, switch off)
#        lkm.sh drop-all        delete every recorded rule (post-fs-data: post-boot.sh adds them again)
#        lkm.sh sync            drop the rules of features that are switched off now
#        lkm.sh status          ledger counts per feature, and the LKM's own rule counts
#
# A rule two features share (same kind and path) stays while either still has it.
# Rules other modules (and BRENE's Cgroup UID Hide watcher) add are not in the
# ledger and are never touched.

PERSISTENT_DIR=${BRENE_DIR:-/data/adb/brene}
LEDGER=$PERSISTENT_DIR/lkm_rules

if [ ! -e /proc/susfs_path ]; then
	echo "@lkm"
	echo "0"
	exit 0
fi

node_of() {
	case "$1" in
		path) echo /proc/susfs_path ;;
		map) echo /proc/susfs_map ;;
		redirect) echo /proc/susfs_open_redirect ;;
		kstat) echo /proc/susfs_kstat ;;
	esac
}

# drop_where <awk condition on $1 (feature)>: delete matching rules, keep the rest
drop_where() {
	[ -f "$LEDGER" ] || { echo "dropped 0"; return 0; }
	sort -u "$LEDGER" | awk -v keep="$LEDGER.keep" -v drop="$LEDGER.drop" "{ if ($1) print > drop; else print > keep }"
	touch "$LEDGER.keep" "$LEDGER.drop"
	n=0
	while read -r feature kind path; do
		[ -n "$path" ] || continue
		# still wanted by a feature that stays
		awk -v k="$kind" -v p="$path" '{ sub(/^[^ ]+ /, ""); if ($0 == k " " p) { found = 1; exit } } END { exit !found }' "$LEDGER.keep" && continue
		node=$(node_of "$kind")
		[ -e "$node" ] || continue
		echo "del $path" > "$node" 2> /dev/null && n=$((n + 1))
	done < "$LEDGER.drop"
	mv -f "$LEDGER.keep" "$LEDGER"
	rm -f "$LEDGER.drop"
	echo "dropped $n"
}

case "$1" in
	drop)
		case "$2" in
			'' | *[!a-z0-9_]*) echo "bad feature" >&2; exit 1 ;;
		esac
		drop_where "\$1 == \"$2\""
		;;
	drop-all)
		drop_where 1
		;;
	sync)
		[ -f "$PERSISTENT_DIR/config.sh" ] && . "$PERSISTENT_DIR/config.sh"
		off=""
		for f in $(awk '{ print $1 }' "$LEDGER" 2> /dev/null | sort -u); do
			case "$f" in
				core) continue ;;
				custom_*) [ -e "$PERSISTENT_DIR/$f.txt" ] && continue ;;
				*) eval "v=\$config_$f"; [ "$v" = 1 ] && continue ;;
			esac
			off="$off $f"
		done
		echo "off:${off:- none}"
		cond=0
		for f in $off; do cond="$cond || \$1 == \"$f\""; done
		drop_where "$cond"
		;;
	status)
		echo "@lkm"
		echo "1"
		echo "@ledger"
		[ -f "$LEDGER" ] && sort -u "$LEDGER" | awk '{ c[$1 " " $2]++ } END { for (k in c) print k, c[k] }' | sort
		echo "@nodes"
		# the listing stops after one page (and says so); then the count is a minimum
		n=$(grep -c '^path=' /proc/susfs_path 2> /dev/null)
		grep -q '^(truncated' /proc/susfs_path 2> /dev/null && n="$n+"
		echo "path $n"
		echo "map $(sed -n 's/^rules: \([0-9]*\/[0-9]*\).*/\1/p' /proc/susfs_map 2> /dev/null)"
		echo "redirect $(grep -Evc '^(hooks:|\(empty\))' /proc/susfs_open_redirect 2> /dev/null)"
		echo "kstat $(grep -c ' flags=0x' /proc/susfs_kstat 2> /dev/null)"
		;;
	*)
		echo "usage: lkm.sh drop <feature> | drop-all | sync | status" >&2
		exit 1
		;;
esac
