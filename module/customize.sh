#!/bin/bash
# shellcheck disable=SC2154
KSU_BIN=/data/adb/ksud
KSU_MODULES_DIR=/data/adb/modules
SUSFS_BIN=/data/adb/ksu/bin/susfs
PERSISTENT_DIR=/data/adb/brene
DEST_BIN_DIR=/data/adb/ksu/bin

# Load utils
[[ -e "${MODPATH}/utils.sh" ]] && source "${MODPATH}/utils.sh"

echo ""
echo "██████╗ ██████╗ ███████╗███╗   ██╗███████╗"
echo "██╔══██╗██╔══██╗██╔════╝████╗  ██║██╔════╝"
echo "██████╔╝██████╔╝█████╗  ██╔██╗ ██║█████╗  "
echo "██╔══██╗██╔══██╗██╔══╝  ██║╚██╗██║██╔══╝  "
echo "██████╔╝██║  ██║███████╗██║ ╚████║███████╗"
echo "╚═════╝ ╚═╝  ╚═╝╚══════╝╚═╝  ╚═══╝╚══════╝"
echo ""

# Check Compatibility
if [[ -z "${KSU}" ]]; then
	abort '[❌] SUSFS is only for KernelSU or forks!'
fi

if [[ "${ARCH}" != "arm64" ]]; then
	abort '[❌] Only arm64 is supported!'
fi

# if [[ "${KSU_KERNEL_VER_CODE}" -ge 32336 ]]; then
# 	echo "[✅] Detected KernelSU kernel version: ${KSU_KERNEL_VER_CODE}"
# else
# 	abort "[❌] Unsupported KernelSU kernel version: ${KSU_KERNEL_VER_CODE}!"
# fi

if [[ ! -d "${DEST_BIN_DIR}" ]]; then
	abort "[❌] '${DEST_BIN_DIR}' not existed, installation aborted!"
fi

cp -f "${MODPATH}/tools/susfs" "${DEST_BIN_DIR}"
chmod +x "${MODPATH}/inotify.sh"
chmod +x "${MODPATH}/post-boot.sh"
chmod +x "${MODPATH}/remove_sus_dir.sh"
chmod +x "${MODPATH}/remove_ksu_directory.sh"
chmod +x "${MODPATH}/cgroupuidhide.sh"
chmod +x "${MODPATH}/servicehider.sh"
chmod +x "${MODPATH}/devsettings.sh"
chmod +x "${MODPATH}/lkm.sh"
chmod +x "${MODPATH}/service.sh"
chmod 755 "${MODPATH}/tools/propserial"
chmod 755 "${DEST_BIN_DIR}/susfs"
ln -sf "${DEST_BIN_DIR}/susfs" "${DEST_BIN_DIR}/sus"       # For development
ln -sf "${DEST_BIN_DIR}/susfs" "${DEST_BIN_DIR}/ksu_susfs" # For compatibility

susfs_version=$(${SUSFS_BIN} show version)
if [[ "${susfs_version}" == "v2.5.0" || "${susfs_version}" == "v2.4.0" || "${susfs_version}" == "v2.3.0" || "${susfs_version}" == "v2.2.0" ]]; then
	echo "[✅] Detected SUSFS version: ${susfs_version}"
else
	abort "[❌] Not supported SUSFS version ${susfs_version}!"
fi

# Disable other SUSFS modules
[[ -e "${KSU_MODULES_DIR}/susfs4ksu" ]] && {
	touch "${KSU_MODULES_DIR}/susfs4ksu/disable" && echo '[✅] Disabling other SUSFS module'
}
[[ -e "${KSU_MODULES_DIR}/susfs_manager" ]] && {
	touch "${KSU_MODULES_DIR}/susfs_manager/disable" && echo '[✅] Disabling other SUSFS module'
}
[[ -e "${KSU_MODULES_DIR}/ReSuSFS" ]] && {
	touch "${KSU_MODULES_DIR}/ReSuSFS/disable" && echo '[✅] Disabling other SUSFS module'
}

echo "[✅] Preparing brene persistent directory (${PERSISTENT_DIR})"
mkdir -p "${PERSISTENT_DIR}"

# Backup SUSFS binary
cp -pf "${DEST_BIN_DIR}/susfs" "${PERSISTENT_DIR}"

files="
custom_sus_map.txt
custom_kernel_umount.txt
custom_sus_path.txt
custom_sus_path_loop.txt
custom_open_redirect.txt
custom_sus_path_uid_filter.txt
remove_sus_dir_sdcard_android_data_media_obb.txt
hide_data_local_tmp_exceptions.txt
hide_non_standard_sdcard_paths_exceptions.txt
"
for file in ${files}; do
	if [[ ! -f "${PERSISTENT_DIR}/${file}" ]]; then
		touch "${PERSISTENT_DIR}/${file}" && echo "[✅] Added ${file}"
	fi
done

# Merged features whose config key is new on this device (see below)
new_keys=""
for key in config_cgroup_uid_hide config_service_hider config_prop_serial config_no_adb_root config_dev_cached_apps_freezer; do
	grep -q "^${key}=" "${PERSISTENT_DIR}/config.sh" 2> /dev/null || new_keys="${new_keys} ${key}"
done

if [[ ! -f "${PERSISTENT_DIR}/config.sh" ]]; then
	cp "${MODPATH}/config.sh" "${PERSISTENT_DIR}" && echo '[✅] Added config.sh'
else
	while IFS='=' read -r key value || [[ -n "${key}" ]]; do

		# Skip empty lines or comments
		[[ -z "${key// /}" || "${key// /}" == "#"* ]] && continue

		if grep -q "^${key}=" "${PERSISTENT_DIR}/config.sh"; then
			:
		else
			echo "${key}=${value}" >> "${PERSISTENT_DIR}/config.sh"
			echo "[➕] Added missing key=value: ${key}=${value}"
		fi

	done < "${MODPATH}/config.sh"
fi

update_config_date

# Upstream v0.0.78 dropped "Hide third party apps" for "Hide all app uids >= 10000",
# on by default. An existing config keeps the latter's old value (0), so carry
# the setting over once instead of silently hiding nothing.
if grep -q "^config_hide_third_party_apps=1" "${PERSISTENT_DIR}/config.sh"; then
	sed -i -e "s/^config_hide_all_apps_with_uid_10000_and_above=.*/config_hide_all_apps_with_uid_10000_and_above=1/" \
		-e "s/^config_hide_third_party_apps=.*/config_hide_third_party_apps=0/" "${PERSISTENT_DIR}/config.sh"
	echo '[✅] "Hide third party apps" is now "Hide all app uids >= 10000"'
fi

## Features merged from kaixenberg's modules. Each is off by default. The first
## time this BRENE is installed over an enabled standalone copy, the feature is
## switched on, its settings are carried over, and the standalone module is
## disabled so the two don't run side by side.
standalone_active() {
	[[ -d "${KSU_MODULES_DIR}/$1" && ! -e "${KSU_MODULES_DIR}/$1/disable" && ! -e "${KSU_MODULES_DIR}/$1/remove" ]]
}
adopt() { # adopt <config key> <standalone module id>
	case " ${new_keys} " in *" $1 "*) ;; *) return 1 ;; esac
	standalone_active "$2" || return 1
	sed -i "s/^$1=.*/$1=1/" "${PERSISTENT_DIR}/config.sh"
	touch "${KSU_MODULES_DIR}/$2/disable"
	echo "[✅] Took over $2: enabled it in BRENE and disabled the standalone module"
}

# Cgroup UID Hide: target apps
mkdir -p "${PERSISTENT_DIR}/cgroupuidhide"
if [[ ! -f "${PERSISTENT_DIR}/cgroupuidhide/targets.txt" ]]; then
	if [[ -f /data/adb/cgroupuidhide/targets.txt ]]; then
		cp /data/adb/cgroupuidhide/targets.txt "${PERSISTENT_DIR}/cgroupuidhide/targets.txt"
		echo '[✅] Copied Cgroup UID Hide targets from /data/adb/cgroupuidhide'
	else
		printf '%s\n' '# Apps that scan /sys/fs/cgroup/apps for UIDs with no visible package.' \
			'# One package name per line. Edited by the WebUI.' net.one97.paytm in.org.npci.upiapp \
			> "${PERSISTENT_DIR}/cgroupuidhide/targets.txt"
		echo '[✅] Added cgroupuidhide/targets.txt'
	fi
fi
adopt config_cgroup_uid_hide cgroupuidhide

# ServiceHider: target apps (replaces the standalone module's packages/<pkg> files)
if [[ ! -f "${PERSISTENT_DIR}/service_hider_targets.txt" ]]; then
	{
		echo '# Apps that ServiceHider hides LineageOS services from. One package name per line.'
		if [[ -d "${KSU_MODULES_DIR}/servicehiderzygisk/packages" ]]; then
			ls "${KSU_MODULES_DIR}/servicehiderzygisk/packages"
		else
			printf '%s\n' com.eltavine.duckdetector com.chunqiunativecheck com.rem01gaming.disclosure com.reveny.nativecheck
		fi
	} > "${PERSISTENT_DIR}/service_hider_targets.txt"
	echo '[✅] Added service_hider_targets.txt'
fi
adopt config_service_hider servicehiderzygisk

adopt config_prop_serial propserial
adopt config_no_adb_root noadbroot

# Dev Settings Enforcer: switch on each setting its settings.conf enforces
DSE="${KSU_MODULES_DIR}/dev_settings_enforcer"
case " ${new_keys} " in *" config_dev_cached_apps_freezer "*) dse_new=1 ;; *) dse_new=0 ;; esac
if [[ "${dse_new}" == 1 ]] && standalone_active dev_settings_enforcer && [[ -f "${DSE}/settings.conf" ]]; then
	conf=$(grep -v '^[[:space:]]*#' "${DSE}/settings.conf" | awk 'NF { $1 = $1; print }')
	for s in cached_apps_freezer tether_offload mobile_data_always_on_off back_animation screen_share_protections_off force_resizable non_resizable_multi_window; do
		ok=1
		for line in $(sh "${MODPATH}/devsettings.sh" entries "${s}" | tr ' ' '|'); do
			echo "${conf}" | grep -qxF "$(echo "${line}" | tr '|' ' ')" || ok=0
		done
		[[ "${ok}" == 1 ]] && sed -i "s/^config_dev_${s}=.*/config_dev_${s}=1/" "${PERSISTENT_DIR}/config.sh"
	done
	gender=$(echo "${conf}" | awk '$1 == "prop" && $2 == "persist.sys.grammatical_gender" { print $3 }' | tail -n 1)
	case "${gender}" in
		0 | 1 | 2 | 3)
			sed -i "s/^config_dev_grammatical_gender=.*/config_dev_grammatical_gender=1/" "${PERSISTENT_DIR}/config.sh"
			sed -i "s/^config_dev_grammatical_gender_value=.*/config_dev_grammatical_gender_value=${gender}/" "${PERSISTENT_DIR}/config.sh"
			;;
	esac
	touch "${DSE}/disable"
	echo "[✅] Took over dev_settings_enforcer: its settings are now BRENE switches (Android page), standalone module disabled"
fi

# Load the merged config to apply what doesn't need a reboot
source "${PERSISTENT_DIR}/config.sh"
sh "${MODPATH}/servicehider.sh" > /dev/null
if [[ "${config_no_adb_root}" == "1" ]]; then
	${KSU_BIN} sepolicy patch "deny shell su process transition" > /dev/null 2>&1 && echo '[✅] Dropped the shell -> su transition'
fi
if [[ "${BOOTMODE}" == true ]]; then
	if [[ "${config_prop_serial}" == "1" ]]; then
		"${MODPATH}/tools/propserial" > "${PERSISTENT_DIR}/propserial.log" 2>&1 && echo '[✅] Cleared ro.* property serial counters'
	fi
	if [[ "${config_cgroup_uid_hide}" == "1" ]]; then
		setsid sh "${MODPATH}/cgroupuidhide.sh" < /dev/null > /dev/null 2>&1 &
		echo '[✅] Started the Cgroup UID Hide watcher'
	fi
fi

# Reset fake_files folder, on the next boot: until then the running kernel still
# redirects apps to these files, and a hot install may not be followed by a reboot
mkdir -p "${PERSISTENT_DIR}/fake_files"
touch "${PERSISTENT_DIR}/.reset_fake_files"

# Hot install support
if [[ "${KSU_HAS_HOT_INSTALL}" == true ]]; then
	export MODULE_HOT_INSTALL_REQUEST=true
fi

update_module_description "Waiting for reboot ⏱️"
