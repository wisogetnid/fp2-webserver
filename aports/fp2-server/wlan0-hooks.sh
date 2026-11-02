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
# Writes to /dev/tty1, not /dev/console - see netdiag.sh's own header for
# why: real hardware's login banner confirms tty1 is the visible
# framebuffer display, while /dev/console resolves to this platform's
# primary console (almost certainly the serial UART), invisible without a
# USB-serial adapter. A build using /dev/console produced none of these
# breadcrumbs at all, despite ifupdown-ng's own "wlan0 ..." status line and
# udhcpc's messages (both inherited-stdout, not an explicit /dev/console
# open) showing up fine in the same boot.
CONF=/etc/wpa_supplicant/wpa_supplicant.conf
PIDFILE=/run/wpa_supplicant.wlan0.pid

log() {
	echo "netdiag: wlan0 $1 $(date -u +%H:%M:%S)" >/dev/tty1
}

case "$1" in
pre-up)
	log "pre-up: starting wpa_supplicant"
	timeout -s KILL 20 /sbin/wpa_supplicant -qq -B -iwlan0 -c"$CONF" -P"$PIDFILE" >/dev/tty1 2>&1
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
	if [ -f "$PIDFILE" ]; then
		pid=$(cat "$PIDFILE" 2>/dev/null)
		[ -n "$pid" ] && kill -9 "$pid" 2>/dev/null
		rm -f "$PIDFILE"
	fi
	;;
esac

exit 0
