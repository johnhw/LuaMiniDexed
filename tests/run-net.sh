#!/bin/bash
#
# Phase I equivalence test of the network bring-up: with LuaSynth=1, C++
# leaves it to lua/net.lua. For several network settings, a C++ start and a
# LuaSynth start must take the same steps ("net" trace lines, traced from
# boot with trace=64 on the kernel command line, by the C++ steps whoever
# calls them) and leave the same screen (the last "lcd" line).
#
#   static     static address, FTP, syslog, UDP MIDI; the link goes down,
#              up, down and back (tests/cmd/net-link.cmd)
#   dhcp       DHCP (QEMU's answer does not reach Circle: never ready; the
#              link is not forced up, as C++ stops (LOGPANIC) when mDNS
#              cannot publish without an address, where net.lua goes on)
#   noaddr     neither DHCP nor an address: DHCP, as above
#   minimal    static address, FTP off, syslog on without a server
#   nodevice   ethernet, but no network device
#   badtype    an unknown NetworkType
#   disabled   NetworkEnabled=0
#
# QEMU's usb-net does not receive with Circle without a patched QEMU (see
# circle/doc/qemu.txt), so the protocols themselves are not exercised.
#
# Usage: tests/run-net.sh   (after qemu/build.sh; CASES="..." for some)
#
TESTS=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$TESTS/.." && pwd)
OUT=$REPO/qemu/out

STATIC="NetworkIPAddress=10.0.2.15 NetworkSubnetMask=255.255.255.0 NetworkDefaultGateway=10.0.2.2 NetworkDNSServer=10.0.2.3"

settings() {
	case $1 in
	static)   echo "NetworkEnabled=1 NetworkType=ethernet NetworkDHCP=0 $STATIC NetworkFTPEnabled=1 NetworkSyslogEnabled=1 NetworkSyslogServerIPAddress=10.0.2.2 UDPMIDIEnabled=1" ;;
	dhcp)     echo "NetworkEnabled=1 NetworkType=ethernet NetworkDHCP=1 NetworkFTPEnabled=1" ;;
	noaddr)   echo "NetworkEnabled=1 NetworkType=ethernet NetworkDHCP=0 NetworkIPAddress= NetworkSubnetMask=" ;;
	minimal)  echo "NetworkEnabled=1 NetworkType=ethernet NetworkDHCP=0 $STATIC NetworkFTPEnabled=0 NetworkSyslogEnabled=1 NetworkSyslogServerIPAddress=" ;;
	nodevice) echo "NetworkEnabled=1 NetworkType=ethernet NetworkDHCP=0 $STATIC" ;;
	badtype)  echo "NetworkEnabled=1 NetworkType=token-ring NetworkDHCP=1" ;;
	disabled) echo "NetworkEnabled=0" ;;
	esac
}

STATUS=0
for case in ${CASES:-static dhcp noaddr minimal nodevice badtype disabled}; do
	OPTS="-a trace=68"			# net and lcd
	[ $case == nodevice ] || OPTS="$OPTS -n none"
	CMD=$TESTS/cmd/net-link.cmd
	case $case in dhcp|noaddr) CMD=$TESTS/cmd/net-wait.cmd ;; esac
	NAME=$(basename "$CMD" .cmd)
	for start in cpp lua; do
		if [ $start == lua ]; then LUA=LuaSynth=1; else LUA=; fi
		# shellcheck disable=SC2046
		"$REPO/qemu/make-sd.sh" $(settings $case) $LUA >/dev/null
		RUN_OPTS="$OPTS" "$TESTS/run-qemu.sh" -t 60 "$CMD" >/dev/null || STATUS=1
		{
			grep '^net ' "$OUT/$NAME.trace"
			grep '^lcd ' "$OUT/$NAME.trace" | tail -1
		} > "$OUT/net-$case-$start.trace"
		cp "$OUT/$NAME.log" "$OUT/net-$case-$start.log"
	done
	if [ $case != disabled ] && ! grep -q '^net start' "$OUT/net-$case-cpp.trace"; then
		echo "$case: the network was not started" >&2
		STATUS=1
	elif diff "$OUT/net-$case-cpp.trace" "$OUT/net-$case-lua.trace" >&2; then
		echo "$case: the LuaSynth bring-up matches C++'s ($(grep -c '^net ' "$OUT/net-$case-lua.trace") net lines)"
	else
		echo "$case: the LuaSynth bring-up DIFFERS" >&2
		STATUS=1
	fi
done
"$REPO/qemu/make-sd.sh" >/dev/null	# back to the default settings
exit $STATUS
