#!/bin/bash
#
# Network bring-up test (lua/net.lua): for several network settings, the
# steps taken ("net" trace lines, traced from boot with trace=64 on the
# kernel command line, by the C++ steps) and the last screen (the last
# "lcd" line) are compared with the expected ones (tests/expected/net-*.gz,
# frozen from the C++ bring-up; see tests/expected.sh).
#
#   static     static address, FTP, syslog, UDP MIDI; the link goes down,
#              up, down and back (tests/cmd/net-link.cmd)
#   dhcp       DHCP (QEMU's answer does not reach Circle: never ready; the
#              link is not forced up: mDNS cannot publish without an address)
#   noaddr     neither DHCP nor an address: DHCP, as above
#   minimal    static address, FTP off, syslog on without a server
#   nodevice   ethernet, but no network device
#   disabled   NetworkEnabled=0
#
# An unknown network.type is refused by the settings (lua/config.lua, the
# configlua test), and so never reaches the bring-up.
#
# QEMU's usb-net does not receive with Circle without a patched QEMU (see
# circle/doc/qemu.txt), so the protocols themselves are not exercised.
#
# Usage: tests/run-net.sh   (after qemu/build.sh; CASES="..." for some;
#        FREEZE=1 to accept)
#
TESTS=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$TESTS/.." && pwd)
OUT=$REPO/qemu/out
. "$TESTS/expected.sh"

STATIC="NetworkIPAddress=10.0.2.15 NetworkSubnetMask=255.255.255.0 NetworkDefaultGateway=10.0.2.2 NetworkDNSServer=10.0.2.3"

settings() {
	case $1 in
	static)   echo "NetworkEnabled=1 NetworkType=ethernet NetworkDHCP=0 $STATIC NetworkFTPEnabled=1 NetworkSyslogEnabled=1 NetworkSyslogServerIPAddress=10.0.2.2 UDPMIDIEnabled=1" ;;
	dhcp)     echo "NetworkEnabled=1 NetworkType=ethernet NetworkDHCP=1 NetworkFTPEnabled=1" ;;
	noaddr)   echo "NetworkEnabled=1 NetworkType=ethernet NetworkDHCP=0 NetworkIPAddress= NetworkSubnetMask=" ;;
	minimal)  echo "NetworkEnabled=1 NetworkType=ethernet NetworkDHCP=0 $STATIC NetworkFTPEnabled=0 NetworkSyslogEnabled=1 NetworkSyslogServerIPAddress=" ;;
	nodevice) echo "NetworkEnabled=1 NetworkType=ethernet NetworkDHCP=0 $STATIC" ;;
	disabled) echo "NetworkEnabled=0" ;;
	esac
}

STATUS=0
for case in ${CASES:-static dhcp noaddr minimal nodevice disabled}; do
	OPTS="-a trace=68"			# net and lcd
	[ $case == nodevice ] || OPTS="$OPTS -n none"
	CMD=$TESTS/cmd/net-link.cmd
	case $case in dhcp|noaddr) CMD=$TESTS/cmd/net-wait.cmd ;; esac
	NAME=$(basename "$CMD" .cmd)
	# shellcheck disable=SC2046,SC2086
	"$REPO/qemu/make-sd.sh" $(settings $case) >/dev/null
	RUN_OPTS="$OPTS" "$TESTS/run-qemu.sh" -t 60 "$CMD" >/dev/null || STATUS=1
	{
		grep '^net ' "$OUT/$NAME.trace"
		grep '^lcd ' "$OUT/$NAME.trace" | tail -1
	} > "$OUT/net-$case"
	expect "net-$case" "$OUT/net-$case" "net $case" || STATUS=1
done
"$REPO/qemu/make-sd.sh" >/dev/null	# back to the default settings
exit $STATUS
