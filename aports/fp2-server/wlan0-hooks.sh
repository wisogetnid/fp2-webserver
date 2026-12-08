#!/bin/sh
# Diagnostic replacement for ifupdown-ng's own `wifi` executor (confirmed by
# reading /usr/libexec/ifupdown-ng/wifi directly, not assumed). That
# executor's pre-up phase runs exactly:
#   wpa_supplicant -qq -B -i$IFACE -c$WIFI_CONFIG_PATH -P$PIDFILE
# unwrapped and unbounded. Real hardware hangs the ENTIRE boot, silently,
# right there - every boot after the first flash, 100% reproducible (an
# isolation build with `networking boot` disabled entirely booted reliably
# across repeated power-cycles, confirming this step and nothing else -
# see fp2-server.post-install's git history for that test).
#
# This wraps the identical wpa_supplicant invocation with a timeout and
# console breadcrumbs - two things ifupdown-ng's own executor doesn't give
# us: visibility into exactly how far bring-up gets before it stalls, and a
# bound so a hang here can't silently freeze the rest of boot again. That
# bound holds even if `timeout`/SIGKILL can't actually interrupt the
# underlying stall (e.g. a true uninterruptible-sleep hang inside the
# wcn36xx driver) - see the belt-and-braces pidfile check below, and the
# fact that this script exits 0 unconditionally either way.
#
# Busybox's `timeout` (confirmed via `busybox timeout --help`, not GNU
# coreutils' - this is a busybox userland) takes SECS before PROG, and
# `-s KILL` sends SIGKILL directly at that deadline rather than TERM:
#   timeout [-s SIG] [-k KILL_SECS] SECS PROG ARGS
#
# Temporary debug tooling - revert to ifupdown-ng's own `use wifi` +
# `wifi-config-path` (see interfaces.wlan0's git history for the prior
# version) once the real wcn36xx/wpa_supplicant issue is found and fixed.
#
# Writes to /dev/tty1, not /dev/console: real hardware's login banner
# confirms tty1 is the visible framebuffer display, while /dev/console
# resolves to this platform's primary console (almost certainly the serial
# UART), invisible without a USB-serial adapter. A build using /dev/console
# produced none of these breadcrumbs at all, despite ifupdown-ng's own
# "wlan0 ..." status line and udhcpc's messages (both inherited-stdout, not
# an explicit /dev/console open) showing up fine in the same boot.
#
# The image ships NO Wi-Fi config (tasks/spec-wifi-post-flash.md): until
# `fp2-wifi` writes one after flashing, pre-up skips wpa_supplicant entirely
# instead of starting it against a missing file. DHCP (`use dhcp` in
# interfaces) still runs, but as `udhcpc -b` - backgrounded, so it can't
# block boot (confirmed on hardware, tasks/todo.md Task 1).
#
# The FP2_* overrides exist only so ci/tests/wlan0-hooks.test.sh can run this
# on macOS - same pattern as content-sync.sh's CONTENT_SYNC_CONFD. The
# defaults are exactly the installed behaviour.
CONF="${FP2_WIFI_CONF:-/etc/wpa_supplicant/wpa_supplicant.conf}"
PIDFILE="${FP2_WPA_PIDFILE:-/run/wpa_supplicant.wlan0.pid}"
WPA_SUPPLICANT="${FP2_WPA_SUPPLICANT:-/sbin/wpa_supplicant}"
WPA_CLI="${FP2_WPA_CLI:-wpa_cli}"
PGREP="${FP2_PGREP:-pgrep}"
PKILL="${FP2_PKILL:-pkill}"
OUT="${FP2_NETDIAG_OUT:-/dev/tty1}"
# Matches this hook's own wpa_supplicant invocation below, by command line.
WPA_PATTERN="wpa_supplicant .*-iwlan0"

log() {
	echo "netdiag: wlan0 $1 $(date -u +%H:%M:%S)" >>"$OUT"
}

# Stop wlan0's wpa_supplicant WITHOUT trusting the pidfile. Real hardware
# (tasks/todo.md Task 6): a second instance that failed to start (control
# socket already taken) deleted the pidfile on exit, leaving the first one
# running on an OLD config. A pidfile-only kill then did nothing, `ifdown`
# still returned 0, and every config fp2-wifi wrote afterwards was silently
# ignored. So: ask it to exit via its control socket (clean - also removes
# the socket), give it a few seconds, then kill whatever still matches by
# command line. Each step is a no-op when nothing is running.
stop_wpa() {
	timeout -s KILL 5 "$WPA_CLI" -i wlan0 terminate >/dev/null 2>&1
	i=0
	while [ "$i" -lt 3 ] && "$PGREP" -f "$WPA_PATTERN" >/dev/null 2>&1; do
		sleep 1
		i=$((i + 1))
	done
	if [ -f "$PIDFILE" ]; then
		pid=$(cat "$PIDFILE" 2>/dev/null)
		[ -n "$pid" ] && kill -9 "$pid" 2>/dev/null
		rm -f "$PIDFILE"
	fi
	"$PKILL" -9 -f "$WPA_PATTERN" >/dev/null 2>&1
	return 0
}

case "$1" in
pre-up)
	# Before anything else: no leftover instance may survive into this
	# bring-up (it would keep the old config and block the new start).
	stop_wpa
	if ! grep -q '^[[:space:]]*network=' "$CONF" 2>/dev/null; then
		log "pre-up: no Wi-Fi configured (run fp2-wifi), skipping wpa_supplicant"
		exit 0
	fi
	log "pre-up: starting wpa_supplicant"
	timeout -s KILL 20 "$WPA_SUPPLICANT" -qq -B -iwlan0 -c"$CONF" -P"$PIDFILE" >>"$OUT" 2>&1
	rc=$?
	log "pre-up: wpa_supplicant invocation returned $rc"

	# `-B` daemonizes: the wrapped command forks and the parent exits in
	# well under a second, every time, regardless of the 20s timeout -
	# confirmed on real hardware (console4.jpg: "returned 0" and "done"
	# land in the same second as "starting"). So rc==0 here just means
	# "forked successfully", NOT "20s elapsed" - treating it as the latter
	# meant we `kill -9`'d our own freshly-backgrounded daemon about a
	# second after launching it, before it had any chance to associate.
	# That false positive, not the driver/firmware (both load cleanly per
	# dmesg), is why wlan0 stayed NO-CARRIER/DOWN. Only kill when `timeout`
	# itself actually fired: busybox `timeout -s KILL` exits 137 (128+9)
	# when it had to signal the wrapped command, vs 0 for a normal exit.
	if [ "$rc" -eq 137 ] && [ -f "$PIDFILE" ]; then
		pid=$(cat "$PIDFILE" 2>/dev/null)
		if [ -n "$pid" ] && [ -d "/proc/$pid" ]; then
			log "pre-up: pid $pid still alive after real timeout, killing"
			kill -9 "$pid" 2>/dev/null
		fi
	fi
	log "pre-up: done"
	;;
post-down)
	stop_wpa
	log "post-down: wpa_supplicant stopped"
	;;
esac

exit 0
