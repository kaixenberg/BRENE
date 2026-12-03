#!/system/bin/sh
# ServiceHider (merged from kaixenberg/ServiceHiderZygisk v1.2): a ZygoteLoader
# Zygisk library that hides LineageOS binder services from selected apps.
#
# ZygoteLoader loads <module>/zygisk/<abi>.so into zygote, and in each app it
# checks for a marker file <module>/packages/<package name>; only those apps
# get <module>/classes.dex. BRENE keeps the files in servicehider/ and the app
# list in /data/adb/brene/service_hider_targets.txt, and this script puts them
# in place when config_service_hider=1, or removes them all when it's 0, so
# with the feature off no Zygisk library is loaded at all.
#
# Zygote reads the library at start, so changes apply after a reboot.
# Run from post-fs-data.sh (before zygote) and from the WebUI.

MODDIR=${0%/*}
PERSISTENT_DIR=${BRENE_DIR:-/data/adb/brene}
LIST=$PERSISTENT_DIR/service_hider_targets.txt

if grep -qx "config_service_hider=1" "$PERSISTENT_DIR/config.sh" 2>/dev/null; then
	mkdir -p "$MODDIR/zygisk"
	for abi in arm64-v8a armeabi-v7a; do
		[ -f "$MODDIR/servicehider/$abi.so" ] && cp -f "$MODDIR/servicehider/$abi.so" "$MODDIR/zygisk/$abi.so"
	done
	cp -f "$MODDIR/servicehider/classes.dex" "$MODDIR/classes.dex"

	rm -rf "$MODDIR/packages.new"
	mkdir -p "$MODDIR/packages.new"
	n=0
	if [ -f "$LIST" ]; then
		for pkg in $(sed -e 's/#.*//' -e 's/[[:space:]]//g' "$LIST"); do
			case "$pkg" in
				'' | *[!A-Za-z0-9._]* | .*) continue ;;
			esac
			touch "$MODDIR/packages.new/$pkg" && n=$((n + 1))
		done
	fi
	rm -rf "$MODDIR/packages"
	mv "$MODDIR/packages.new" "$MODDIR/packages"

	chmod 0755 "$MODDIR/zygisk" "$MODDIR/packages"
	chmod 0644 "$MODDIR"/zygisk/* "$MODDIR/classes.dex" 2> /dev/null
	chmod 0644 "$MODDIR"/packages/* 2> /dev/null
	chcon -R --reference="$MODDIR/module.prop" "$MODDIR/zygisk" "$MODDIR/packages" "$MODDIR/classes.dex" 2> /dev/null
	echo "on: $n app(s)"
else
	rm -rf "$MODDIR/zygisk" "$MODDIR/packages" "$MODDIR/packages.new" "$MODDIR/classes.dex"
	echo "off"
fi
