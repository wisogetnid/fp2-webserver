#!/bin/sh
# Temporary debugging tool, not part of the appliance's normal function:
# loops forever, dumping networking state straight to the physical console
# every 20s. Exists because every remote access path (Wi-Fi, USB
# networking) failed identically - ARP never answered, on any network,
# including the fully open main one - with no way to get a shell to look
# at *why*. This sidesteps that entirely: whoever is watching the phone's
# own screen catches it within 20 seconds, no network/serial/OTG needed.
#
# Remove once the actual networking problem is found and fixed - this is
# diagnostic scaffolding, not a feature.
while true; do
	{
		echo "=== netdiag $(date -u +%H:%M:%S) ==="
		echo "--- ip addr ---"
		ip addr show
		echo "--- iw wlan0 link ---"
		iw dev wlan0 link 2>&1
		echo "--- arp table (does the phone see anything at all?) ---"
		cat /proc/net/arp
		echo "--- dmesg (net/wifi/usb related, last 20 matching lines) ---"
		dmesg | grep -iE 'wcn|wlan|wifi|assoc|usb0|rndis|ncm|ether' | tail -20
		echo "=== end netdiag ==="
	} >/dev/console 2>&1
	sleep 20
done
