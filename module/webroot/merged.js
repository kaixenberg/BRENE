// Features merged from kaixenberg's modules (CgroupUidHide, ServiceHiderZygisk,
// PropSerial, NoAdbRoot) and SuSFS feature gating. script.js keeps writing the
// config_* keys for the switches; this file adds what each switch does right
// away, the app lists, and greys out options the installed SuSFS can't do.
import { exec, toast } from './assets/kernelsu.js'

const MODDIR = '/data/adb/modules/brene'
const PERSISTENT_DIR = '/data/adb/brene'
const CONFIG = `${PERSISTENT_DIR}/config.sh`
const SUSFS = '/data/adb/ksu/bin/susfs'
const CUH = `${PERSISTENT_DIR}/cgroupuidhide`
const SH_LIST = `${PERSISTENT_DIR}/service_hider_targets.txt`
const PKG_RE = /^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)+$/

const $ = (id) => document.getElementById(id)
const esc = (s) => String(s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c])
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

// Splits "@name" sections of a script's output into { name: [lines] }.
function sections(stdout) {
	const sec = {}
	let cur = null
	for (const line of stdout.split('\n')) {
		if (line.startsWith('@')) sec[(cur = line.slice(1))] = []
		else if (cur) sec[cur].push(line)
	}
	return sec
}

async function readConfig() {
	const r = await exec(`cat ${CONFIG}`)
	const cfg = {}
	for (const line of r.stdout.split('\n')) {
		const i = line.indexOf('=')
		if (i > 0) cfg[line.slice(0, i).trim()] = line.slice(i + 1).trim()
	}
	return cfg
}

// Sets a config key before acting on it: script.js writes it too, but without
// waiting, and the scripts below read the file.
const setKey = (key, on) => `sed -i "s/^config_${key}=.*/config_${key}=${on ? 1 : 0}/" ${CONFIG}`

// Starts cgroupuidhide.sh detached (from modules_update before the first reboot
// after an install). It replaces a running watcher, or just stops it when the
// feature is off. The subshell returns at once so exec isn't left waiting.
const startWatcher = `for d in /data/adb/modules_update/brene /data/adb/modules/brene; do
	if [ -f $d/cgroupuidhide.sh ]; then (setsid sh $d/cgroupuidhide.sh </dev/null >/dev/null 2>&1 &); exit 0; fi
done; echo "cgroupuidhide.sh not found" >&2; exit 1`

// ---------------------------------------------------------------------------
// SuSFS feature detection and gating

const CAPS = {
	sus_path_loop: 'SUS_PATH with add_sus_path_loop',
	sus_path_uid_filter: 'SUS_PATH_UID_FILTER (SuSFS 2.4.0+)',
	priority_uid_filter: 'PRIORITY_UID_FILTER',
	open_redirect: 'OPEN_REDIRECT (uid scheme)',
}

// Switches that call a uid-based susfs subcommand, by the capability they need.
const GATED_SWITCHES = {
	priority_uid_filter: ['hide_all_apps_with_uid_10000_and_above'],
	sus_path_uid_filter: ['expose_sus_paths_to_root_allowed_apps'],
	open_redirect: ['spoof_hosts', 'spoof_libstagefright', 'hide_lineage_strings'],
	sus_path_loop: ['cgroup_uid_hide'],
}

// Whether apps can look into /sys/fs/cgroup/apps at all, which is what Cgroup
// UID Hide guards against. Asks the kernel's SELinux decision interface
// (/sys/fs/selinux/access) whether the app domains may search the folder's
// label; an unknown domain is rejected there, so it can't give a false answer.
// Prints: open <domain> | closed | absent | unknown.
const CGROUP_PROBE = `(
	A=/sys/fs/cgroup/apps
	[ -d $A ] || { echo absent; exit; }
	[ "$(getenforce)" = Enforcing ] || { echo "open permissive"; exit; }
	c=$(cat /sys/fs/selinux/class/dir/index) s=$(cat /sys/fs/selinux/class/dir/perms/search) || { echo unknown; exit; }
	n=0
	for d in untrusted_app untrusted_app_25 untrusted_app_27 untrusted_app_29 untrusted_app_30 untrusted_app_32 untrusted_app_34 untrusted_app_36; do
		for t in $(stat -c %C /sys/fs/cgroup $A | sort -u); do
			exec 3<>/sys/fs/selinux/access || continue
			printf '%s' "u:r:$d:s0:c512,c768 $t $c" >&3 2>/dev/null || { exec 3>&-; continue; }
			read -r av x1 x2 x3 x4 fl <&3
			exec 3>&-
			n=$((n + 1))
			if [ $(( (0x$av >> (s - 1)) & 1 )) = 1 ] || [ $(( 0x$fl & 1 )) = 1 ]; then echo "open $d"; exit; fi
		done
	done
	[ $n -gt 0 ] && echo closed || echo unknown
)`

async function detectSusfs() {
	const r = await exec(`
		echo "@version"; ${SUSFS} show version 2>/dev/null
		echo "@features"; ${SUSFS} show enabled_features 2>/dev/null
		echo "@config"; { zcat /proc/config.gz 2>/dev/null || /data/adb/ksu/bin/busybox zcat /proc/config.gz 2>/dev/null; } | grep '^CONFIG_KSU_SUSFS.*=y'
		echo "@help"; ${SUSFS} 2>&1 | grep -oE '(add|set|enable|hide|show|update)_[a-z_]+' | sort -u
		echo "@lkm"; [ -e /proc/susfs_path ] && echo yes
		echo "@cgroup"; ${CGROUP_PROBE}
		true`)
	const sec = sections(r.stdout)
	const features = new Set([...(sec.features || []), ...(sec.config || []).map((l) => l.replace(/=y$/, ''))].map((l) => l.trim()).filter(Boolean))
	const help = new Set((sec.help || []).map((l) => l.trim()))
	const version = ((sec.version || [])[0] || '').trim()
	const [maj, min] = (version.match(/(\d+)\.(\d+)/) || [0, 0, 0]).slice(1).map(Number)
	const has = (f) => features.has(`CONFIG_KSU_SUSFS_${f}`)
	const lkm = (sec.lkm || [])[0] === 'yes'
	return {
		version,
		lkm,
		cgroup: ((sec.cgroup || [])[0] || 'unknown').trim(),
		caps: {
			sus_path_loop: has('SUS_PATH') && (help.has('add_sus_path_loop') || lkm),
			sus_path_uid_filter: has('SUS_PATH') && help.has('set_sus_path_uid_filter') && (maj > 2 || (maj === 2 && min >= 4)),
			priority_uid_filter: has('PRIORITY_UID_FILTER') && help.has('set_priority_uid_filter'),
			open_redirect: has('OPEN_REDIRECT') && help.has('add_open_redirect'),
		},
	}
}

function hint(row, text) {
	row.classList.add('susfs-unsupported')
	const body = row.querySelector('.card-row__body')
	if (body && !body.querySelector('.susfs-hint')) {
		body.insertAdjacentHTML('beforeend', `<span class="susfs-hint">${esc(text)}</span>`)
	}
}

// Greys out a switch. One that is on stays usable, so it can still be switched off.
function gateSwitch(sw, cfg, text) {
	hint(sw.closest('.card-row'), text)
	sw.disabled = cfg[`config_${sw.id}`] !== '1'
	sw.addEventListener('change', () => {
		if (!sw.selected) sw.disabled = true
	})
}

function gateCuhButtons() {
	document.querySelectorAll('[data-susfs-group="sus_path_loop"] md-outlined-button, [data-susfs-group="sus_path_loop"] md-filled-button, [data-susfs-group="sus_path_loop"] md-filled-tonal-button').forEach((b) => {
		b.disabled = true
	})
}

const CGROUP_TEXT = {
	open: 'Apps can look into /sys/fs/cgroup/apps on this ROM: Cgroup UID Hide is useful',
	closed: "Not needed here: SELinux stops apps from looking into /sys/fs/cgroup/apps on this ROM",
	absent: 'Not needed here: this ROM has no /sys/fs/cgroup/apps',
	unknown: "Couldn't check whether apps can look into /sys/fs/cgroup/apps",
}

const unsupported = new Set()

async function applyGating() {
	const [{ version, lkm, cgroup, caps }, cfg] = await Promise.all([detectSusfs(), readConfig()])
	const cgroupState = cgroup.split(' ')[0]
	$('susfs-caps').innerText =
		`SuSFS ${version || 'unknown'}${lkm ? ' (LKM)' : ''}\n` +
		Object.entries(CAPS)
			.map(([k, label]) => `${caps[k] ? '✓' : '✗'} ${label}`)
			.join('\n') +
		`\n${cgroupState === 'open' ? '!' : '·'} ${CGROUP_TEXT[cgroupState] || CGROUP_TEXT.unknown}`

	for (const [cap, ok] of Object.entries(caps)) {
		if (ok) continue
		unsupported.add(cap)
		for (const id of GATED_SWITCHES[cap] || []) {
			if ($(id)) gateSwitch($(id), cfg, `Not supported by your SuSFS (needs ${CAPS[cap]})`)
		}
	}

	if (unsupported.has('sus_path_loop')) {
		gateCuhButtons()
	} else if (cgroupState === 'closed' || cgroupState === 'absent') {
		// Apps can't see the uid_N folders anyway, so there is nothing to hide.
		gateSwitch($('cgroup_uid_hide'), cfg, CGROUP_TEXT[cgroupState])
		if (cfg.config_cgroup_uid_hide !== '1') gateCuhButtons()
	}

	// SUS PATH LOOP / OPEN_REDIRECT / SUS_PATH_UID_FILTER tabs of the manual editor
	const tabFields = {
		2: ['sus_path_loop', 'custom_sus_path_loop_text_field'],
		3: ['open_redirect', 'custom_open_redirect_text_field'],
		4: ['sus_path_uid_filter', 'custom_sus_path_uid_filter_field'],
	}
	for (const [, [cap, fieldId]] of Object.entries(tabFields)) {
		if (!unsupported.has(cap)) continue
		const field = $(fieldId)
		field.disabled = true
		field.supportingText = `Not supported by your SuSFS (needs ${CAPS[cap]})`
	}
	// Runs before script.js's apply handler, which is on the button itself.
	document.addEventListener(
		'click',
		(e) => {
			if (!e.target.closest || !e.target.closest('#unified_apply_button')) return
			const entry = tabFields[$('sus_tabs').activeTabIndex]
			if (entry && unsupported.has(entry[0])) {
				e.stopImmediatePropagation()
				e.preventDefault()
				toast(`Not supported by your SuSFS (needs ${CAPS[entry[0]]})`)
			}
		},
		true,
	)
}

applyGating()

// ---------------------------------------------------------------------------
// App info (KernelSU manager's ksu.listPackages / ksu.getPackagesInfo)

const infoCache = {}
const isMain = (i) => !i.isClone && !(i.userId > 0)

function pkgInfo(pkgs) {
	const want = pkgs.filter((p) => !(p in infoCache))
	if (want.length && typeof ksu !== 'undefined' && typeof ksu.getPackagesInfo === 'function') {
		try {
			for (const i of JSON.parse(ksu.getPackagesInfo(JSON.stringify(want)))) {
				if (!i || !i.packageName) continue
				const prev = infoCache[i.packageName]
				// A package can be listed once per user: keep the main user's entry.
				if (!prev || (isMain(i) && !isMain(prev))) infoCache[i.packageName] = i
			}
		} catch (e) {
			/* older manager: package names only */
		}
	}
	return pkgs.map((p) => infoCache[p] || { packageName: p, appLabel: p, missing: true })
}

function appRow(info, trailing) {
	return `<div class="app" data-pkg="${esc(info.packageName)}">
		<img src="ksu://icon/${esc(info.packageName)}" loading="lazy" onerror="this.replaceWith(Object.assign(document.createElement('div'),{className:'ph'}))">
		<div class="meta"><div class="l">${esc(info.appLabel || info.packageName)}</div><div class="p">${esc(info.packageName)}</div></div>
		${trailing}</div>`
}

const TRASH = '<svg viewBox="0 0 24 24"><path d="M6 19c0 1.1.9 2 2 2h8c1.1 0 2-.9 2-2V7H6v12zM19 4h-3.5l-1-1h-5l-1 1H5v2h14V4z"/></svg>'

// A package list kept in a text file (one name per line, # comments).
class AppList {
	constructor({ container, file, header, empty, onSaved, note = '' }) {
		Object.assign(this, { container, file, header, empty, onSaved, note, list: [] })
		container.addEventListener('click', (e) => {
			const b = e.target.closest('[data-remove]')
			if (b) this.save(this.list.filter((p) => p !== b.dataset.remove), `Removed ${b.dataset.remove}`)
		})
	}

	async load() {
		const r = await exec(`sed -e 's/#.*//' -e 's/[[:space:]]//g' ${this.file} 2>/dev/null | grep -v '^$'`)
		this.list = [...new Set(r.stdout.split('\n').filter((p) => PKG_RE.test(p)))]
		this.render()
	}

	render() {
		if (!this.list.length) {
			this.container.innerHTML = `<div class="empty">${esc(this.empty)}</div>`
			return
		}
		this.container.innerHTML = pkgInfo(this.list)
			.map((i) =>
				appRow(
					i.missing ? { ...i, appLabel: `${i.packageName} (not installed)` } : i,
					`<md-icon-button data-remove="${esc(i.packageName)}" aria-label="Remove">${TRASH}</md-icon-button>`,
				),
			)
			.join('')
	}

	async save(list, msg) {
		list = [...new Set(list)].filter((p) => PKG_RE.test(p))
		// Every line is checked against PKG_RE or is a fixed header, so single-quoting is safe.
		const body = [...this.header, ...list].map((l) => `'${l.replace(/'/g, '')}'`).join(' ')
		const dir = this.file.slice(0, this.file.lastIndexOf('/'))
		const r = await exec(`mkdir -p ${dir} && printf '%s\\n' ${body} > ${this.file}.tmp && mv -f ${this.file}.tmp ${this.file}`)
		if (r.errno) {
			toast(`Couldn't save: ${r.stderr || r.errno}`)
			return
		}
		this.list = list
		this.render()
		if (this.onSaved) await this.onSaved()
		toast(msg + this.note)
	}

	add(pkg) {
		if (this.list.includes(pkg)) return toast('Already in the list')
		this.save([...this.list, pkg], `Added ${infoCache[pkg]?.appLabel || pkg}`)
	}
}

// ---------------------------------------------------------------------------
// App picker (one sheet shared by both lists)

const picker = { apps: null, type: 'user', target: null }

async function loadApps() {
	$('picker-list').innerHTML = '<div class="empty">Loading apps…</div>'
	let pkgs = []
	if (typeof ksu !== 'undefined' && typeof ksu.listPackages === 'function') {
		try {
			pkgs = JSON.parse(ksu.listPackages(picker.type))
		} catch (e) {
			pkgs = []
		}
	}
	if (!pkgs.length) {
		const r = await exec(`pm list packages ${picker.type === 'user' ? '-3' : ''} </dev/null 2>/dev/null | cat`)
		pkgs = r.stdout
			.split('\n')
			.map((l) => l.replace('package:', '').trim())
			.filter(Boolean)
	}
	// listPackages and getPackagesInfo can return one entry per user (Second
	// Space, clones): list each package once, preferring its main-user entry.
	pkgs = [...new Set(pkgs.map((p) => (typeof p === 'string' ? p : p && p.packageName)).filter(Boolean))]
	const byPkg = new Map()
	for (const i of pkgInfo(pkgs)) {
		const prev = byPkg.get(i.packageName)
		if (!prev || (isMain(i) && !isMain(prev))) byPkg.set(i.packageName, i)
	}
	picker.apps = [...byPkg.values()]
		.map((i) => ({ ...i, appLabel: i.missing ? i.packageName : i.appLabel || i.packageName }))
		.sort((a, b) => a.appLabel.localeCompare(b.appLabel))
	renderApps()
}

function renderApps() {
	if (!picker.apps) return
	const q = $('picker-q').value.trim().toLowerCase()
	const chosen = picker.target ? picker.target.list : []
	let html = ''
	if (q && PKG_RE.test(q) && !picker.apps.some((a) => a.packageName === q)) {
		html += appRow({ packageName: q, appLabel: 'Add this package name' }, '')
	}
	html += picker.apps
		.filter((a) => !q || a.appLabel.toLowerCase().includes(q) || a.packageName.toLowerCase().includes(q))
		.slice(0, 300)
		.map((a) => appRow(a, chosen.includes(a.packageName) ? '<span class="added">Added</span>' : ''))
		.join('')
	$('picker-list').innerHTML = html || '<div class="empty">No matching apps.</div>'
}

function openPicker(target) {
	picker.target = target
	$('picker').classList.add('open')
	$('picker-q').value = ''
	if (!picker.apps) loadApps()
	else renderApps()
}

function closePicker() {
	$('picker').classList.remove('open')
}

$('picker-list').addEventListener('click', (e) => {
	const row = e.target.closest('.app')
	if (!row || !picker.target) return
	closePicker()
	picker.target.add(row.dataset.pkg)
})
$('picker-q').addEventListener('input', renderApps)
$('picker-close').addEventListener('click', closePicker)
$('picker-bg').addEventListener('click', closePicker)
document.querySelectorAll('#picker md-filter-chip').forEach((chip) => {
	chip.addEventListener('click', () => {
		document.querySelectorAll('#picker md-filter-chip').forEach((c) => (c.selected = c === chip))
		picker.type = chip.dataset.type
		loadApps()
	})
})

// ---------------------------------------------------------------------------
// Cgroup UID Hide (Hiding page)

const cuhTargets = new AppList({
	container: $('cuh-targets'),
	file: `${CUH}/targets.txt`,
	header: ['# Apps that scan /sys/fs/cgroup/apps for UIDs with no visible package.', '# One package name per line. Edited by the WebUI.'],
	empty: 'No apps watched. Add the apps that check for hidden UIDs.',
	onSaved: () => setTimeout(loadCuh, 7000), // the watcher picks the change up within seconds
})
let watcherPid = null
const cuhState = { status: {} }

async function loadCuh() {
	const r = await exec(`
		cd ${CUH} 2>/dev/null || exit 0
		echo "@status"; cat status 2>/dev/null
		echo "@hidden"; echo $(( $(wc -l < hidden 2>/dev/null || echo 1) - 1 ))
		echo "@proc"; read -r b p _ < pid 2>/dev/null
		[ "$b" = "$(cat /proc/sys/kernel/random/boot_id)" ] && grep -q cgroupuidhide /proc/$p/cmdline 2>/dev/null && echo "running $p" || echo stopped
		echo "@log"; tail -n 30 log 2>/dev/null`)
	const sec = sections(r.stdout)
	const st = (cuhState.status = Object.fromEntries((sec.status || []).filter((l) => l.includes('=')).map((l) => [l.slice(0, l.indexOf('=')), l.slice(l.indexOf('=') + 1)])))
	const proc = (sec.proc || ['stopped'])[0]
	const running = proc.startsWith('running')
	watcherPid = running ? proc.split(' ')[1] : null

	let text = st.text || 'No status yet'
	if (!running && st.state !== 'error' && st.state !== 'stopped') text = "Watcher isn't running"
	const icon = running ? { active: '✅', waiting: '⏳', error: '❌' }[st.state] || '⏳' : st.state === 'error' ? '❌' : '⏸️'
	$('cuh-status').innerText = `${icon} ${text}`
	$('cuh-facts').innerText = [
		running ? `Watcher pid ${watcherPid}` : 'Watcher not running',
		`UIDs hidden this boot: ${(sec.hidden || ['0'])[0] || 0}`,
		st.time ? `Last check: ${new Date(st.time * 1000).toLocaleTimeString()}` : '',
	]
		.filter(Boolean)
		.join('\n')
	$('cuh-restart').textContent = running ? 'Restart watcher' : 'Start watcher'
	$('cuh-log').innerText = (sec.log || []).filter(Boolean).reverse().join('\n') || 'Nothing logged this boot.'
}

$('cuh-add').addEventListener('click', () => openPicker(cuhTargets))
// The watcher picks up the rescan request (inotify, or its 30 s poll) and
// writes a fresh status; wait for that instead of guessing.
$('cuh-rescan').addEventListener('click', async () => {
	await loadCuh()
	if (!watcherPid) return toast("The watcher isn't running; tap Start watcher")
	const before = cuhState.status.time
	await exec(`mkdir -p ${CUH} && touch ${CUH}/rescan`)
	toast('Checking…')
	for (let i = 0; i < 24; i++) {
		await sleep(1500)
		await loadCuh()
		if (cuhState.status.time !== before) return toast(cuhState.status.text || 'Checked')
	}
	toast("The watcher didn't answer; try Restart watcher")
})
$('cuh-restart').addEventListener('click', async () => {
	const cfg = await readConfig()
	if (cfg.config_cgroup_uid_hide !== '1') return toast('Switch on "Hide cgroup UID folders" first')
	const btn = $('cuh-restart')
	const old = watcherPid
	btn.disabled = true
	toast('Starting the watcher…')
	// Judge by whether a new watcher shows up, not by exec's result: the start
	// command can report an error (the old watcher being killed under it) while
	// the new watcher comes up fine.
	const r = await exec(startWatcher)
	for (let i = 0; i < 12; i++) {
		await sleep(1500)
		await loadCuh()
		if (watcherPid && watcherPid !== old) {
			toast(`Watcher running (pid ${watcherPid})`)
			btn.disabled = false
			return
		}
	}
	toast(r.errno && r.stderr ? `Couldn't start: ${r.stderr}` : "The watcher didn't start; see the log")
	btn.disabled = false
})
$('cgroup_uid_hide').addEventListener('change', async (e) => {
	const on = e.target.selected
	// Started with the feature off, the script stops the running watcher and exits.
	const r = await exec(`${setKey('cgroup_uid_hide', on)} && mkdir -p ${CUH} && ${startWatcher}`)
	toast(r.errno ? r.stderr : on ? 'Watcher started, reboot not required' : 'Watcher stopped; hidden UIDs stay hidden until reboot')
	setTimeout(loadCuh, 3000)
})

cuhTargets.load()
loadCuh()
setInterval(() => {
	const panel = document.querySelector('.tab-panel[data-panel="hiding"]')
	if (!document.hidden && panel && panel.classList.contains('active') && !$('picker').classList.contains('open')) loadCuh()
}, 10000)

// ---------------------------------------------------------------------------
// ServiceHider (ROM page)

const syncServiceHider = () => exec(`sh ${MODDIR}/servicehider.sh`)

const shTargets = new AppList({
	container: $('sh-targets'),
	file: SH_LIST,
	header: ['# Apps that ServiceHider hides LineageOS services from. One package name per line.'],
	empty: 'No apps. Add the apps that list LineageOS services.',
	note: ', reboot to apply',
	onSaved: syncServiceHider,
})
$('sh-add').addEventListener('click', () => openPicker(shTargets))
$('service_hider').addEventListener('change', async (e) => {
	const r = await exec(`${setKey('service_hider', e.target.selected)} && sh ${MODDIR}/servicehider.sh`)
	toast(r.errno ? r.stderr : 'Reboot to apply')
})
shTargets.load()

// ---------------------------------------------------------------------------
// PropSerial and NoAdbRoot (ROM page)

async function loadPropSerialLog() {
	const r = await exec(`tail -n 1 ${PERSISTENT_DIR}/propserial.log 2>/dev/null`)
	$('propserial-log').innerText = r.stdout.trim() || 'Nothing logged yet.'
}
$('prop_serial').addEventListener('change', async (e) => {
	const on = e.target.selected
	if (!on) {
		await exec(setKey('prop_serial', false))
		return toast('Off from the next boot')
	}
	const r = await exec(`${setKey('prop_serial', true)} && ${MODDIR}/tools/propserial >> ${PERSISTENT_DIR}/propserial.log 2>&1; tail -n 1 ${PERSISTENT_DIR}/propserial.log`)
	toast(r.stdout.trim() || r.stderr || 'Done')
	loadPropSerialLog()
})
loadPropSerialLog()

$('no_adb_root').addEventListener('change', async (e) => {
	const on = e.target.selected
	if (!on) {
		await exec(setKey('no_adb_root', false))
		return toast('Reboot to restore the shell -> su transition')
	}
	const r = await exec(`${setKey('no_adb_root', true)} && ksud sepolicy patch "deny shell su process transition"`)
	toast(r.errno ? r.stderr || 'Failed' : 'Applied, reboot not required')
})

// ---------------------------------------------------------------------------
// Device settings enforcer (Android page, merged from Dev Settings Enforcer)

const DEV_SWITCHES = [
	'dev_cached_apps_freezer',
	'dev_grammatical_gender',
	'dev_tether_offload',
	'dev_mobile_data_always_on_off',
	'dev_back_animation',
	'dev_screen_share_protections_off',
	'dev_force_resizable',
	'dev_non_resizable_multi_window',
]
const applyDevSettings = () => exec(`sh ${MODDIR}/devsettings.sh now`)

// Grey out switches whose setting this ROM doesn't have (devsettings.sh looks
// for the key in the framework, Settings and SystemUI code; it skips them too).
;(async () => {
	const [r, cfg] = await Promise.all([exec(`sh ${MODDIR}/devsettings.sh support`), readConfig()])
	for (const line of r.stdout.split('\n')) {
		const [name, ok] = line.trim().split(' ')
		const sw = $(`dev_${name}`)
		if (!sw || ok !== '0') continue
		const on = cfg[`config_dev_${name}`] === '1'
		gateSwitch(sw, cfg, on ? "This ROM doesn't have this setting, so it isn't applied; switch it off" : "This ROM doesn't have this setting")
		if (name === 'grammatical_gender') $('dev_grammatical_gender_value').disabled = true
	}
})()

async function loadDevSettingsLog() {
	const r = await exec(`grep -v '^===' ${PERSISTENT_DIR}/devsettings.log 2>/dev/null | tail -n 12`)
	$('devsettings-log').innerText = r.stdout.trim() || 'Nothing logged yet.'
}

for (const id of DEV_SWITCHES) {
	$(id).addEventListener('change', async (e) => {
		const on = e.target.selected
		await exec(setKey(id, on))
		if (!on) return toast('No longer enforced; the current value stays')
		const r = await applyDevSettings()
		toast(r.errno ? r.stderr || 'Failed' : id === 'dev_grammatical_gender' ? 'Applied, reboot to take effect' : 'Applied, reboot not required')
		loadDevSettingsLog()
	})
}

;(async () => {
	const select = $('dev_grammatical_gender_value')
	const cfg = await readConfig()
	select.value = /^[0-3]$/.test(cfg.config_dev_grammatical_gender_value || '') ? cfg.config_dev_grammatical_gender_value : '0'
	select.addEventListener('change', async () => {
		if (!/^[0-3]$/.test(select.value)) return
		await exec(`sed -i "s/^config_dev_grammatical_gender_value=.*/config_dev_grammatical_gender_value=${select.value}/" ${CONFIG}`)
		if ($('dev_grammatical_gender').selected) {
			await applyDevSettings()
			toast('Saved, reboot to take effect')
			loadDevSettingsLog()
		} else toast('Saved')
	})
	loadDevSettingsLog()
})()

// ---------------------------------------------------------------------------
// SuSFS LKM rule ledger (lkm.sh): with the LKM, BRENE's rules can be removed
// at runtime, so a switch turned off takes its rules away at once.

const LKM = `sh ${MODDIR}/lkm.sh`
let lkmOn = false
const KIND = { path: 'sus_path', map: 'sus_map', redirect: 'open_redirect', kstat: 'kstat' }

async function loadLkm() {
	const r = await exec(`${LKM} status`)
	const sec = sections(r.stdout)
	lkmOn = (sec.lkm || [])[0] === '1'
	$('lkm-section').hidden = !lkmOn
	if (!lkmOn) return
	const nodes = Object.fromEntries((sec.nodes || []).filter(Boolean).map((l) => l.split(' ')))
	const mine = {}
	for (const l of (sec.ledger || []).filter(Boolean)) {
		const [, kind, n] = l.split(' ')
		mine[kind] = (mine[kind] || 0) + Number(n)
	}
	$('lkm-status').innerText = Object.keys(KIND)
		.map((k) => `${KIND[k]}: ${mine[k] || 0} from BRENE, ${nodes[k] || '?'} in the kernel`)
		.join('\n')
}

// Any switch turned off: drop the rules its feature added (script.js saves the key)
document.addEventListener('change', async (e) => {
	const sw = e.target
	if (!lkmOn || sw.tagName !== 'MD-SWITCH' || sw.selected || !/^[a-z0-9_]+$/.test(sw.id || '')) return
	const r = await exec(`${LKM} drop ${sw.id}`)
	const n = Number((r.stdout.match(/dropped (\d+)/) || [])[1] || 0)
	if (n) {
		toast(`Removed ${n} SuSFS rule${n > 1 ? 's' : ''} now`)
		loadLkm()
	}
})

$('lkm-refresh').addEventListener('click', loadLkm)
$('lkm-sync').addEventListener('click', async () => {
	const r = await exec(`${LKM} sync`)
	toast(r.errno ? r.stderr || 'Failed' : r.stdout.match(/dropped \d+/)?.[0]?.replace('dropped', 'Removed') + ' rule(s)')
	loadLkm()
})
loadLkm()
