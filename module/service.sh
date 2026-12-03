#!/system/bin/sh
# Device settings enforcer: settings and device_config as soon as `settings` works,
# before boot completes (merged from Dev Settings Enforcer). Does nothing when its
# switches are all off.
MODDIR=${0%/*}
sh "$MODDIR/devsettings.sh" settings > /dev/null 2>&1 &
