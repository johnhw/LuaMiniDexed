#!/bin/bash
#
# Network bring-up test (lua/net.lua): for several network settings, the
# steps taken ("net" trace lines, traced from boot with trace=68 on the
# kernel command line: net and lcd, by the C++ steps) and the last screen (the last
# "lcd" line) are compared with the expected ones (tests/expected/net-*.gz,
# frozen from the C++ bring-up; see tests/lib.sh).
#
#   static     static address, FTP, syslog, UDP MIDI; the link goes down,
#              up, down and back (tests/cmd/net-link.cmd)
#   dhcp       DHCP (QEMU's answer does not reach Circle: never ready; the
#              link is not forced up: mDNS cannot publish without an address)
#   noaddr     neither DHCP nor an address: DHCP, as above
#   minimal    static address, FTP off, syslog on without a server
#   nodevice   ethernet, but no network device
#   disabled   NetworkEnabled=0
#   tcp        a computer talks to it: telnet, and a file there and back by FTP
#              (tests/nettcp.py; no hash)
#   pulled     the USB adapter pulled out while the network runs, and put back:
#              the link goes and comes, and the log says so (no hash)
#              Only when named (CASES=pulled): with nothing else to slow it, QEMU's
#              controller ends on an assert, as a receive waits for a device that
#              has gone. tests/host/xhci has the same on a controller that does not
#
# An unknown network.type is refused by the settings (lua/config.lua, the
# configlua test), and so never reaches the bring-up.
#
# The protocols themselves are exercised by tests/host/tcpip; here, in tcp, with Circle's USB under them.
#
# Usage: tests/run-net.sh   (after qemu/build.sh; CASES="..." for some;
#        FREEZE=1 to accept)
#
. "$(dirname "$0")/lib.sh"

STATIC="NetworkIPAddress=10.0.2.15 NetworkSubnetMask=255.255.255.0 NetworkDefaultGateway=10.0.2.2 NetworkDNSServer=10.0.2.3"

settings() {
	case $1 in
	static|pulled) echo "NetworkEnabled=1 NetworkType=ethernet NetworkDHCP=0 $STATIC NetworkFTPEnabled=1 NetworkSyslogEnabled=1 NetworkSyslogServerIPAddress=10.0.2.2 UDPMIDIEnabled=1" ;;
	dhcp)     echo "NetworkEnabled=1 NetworkType=ethernet NetworkDHCP=1 NetworkFTPEnabled=1" ;;
	noaddr)   echo "NetworkEnabled=1 NetworkType=ethernet NetworkDHCP=0 NetworkIPAddress= NetworkSubnetMask=" ;;
	minimal)  echo "NetworkEnabled=1 NetworkType=ethernet NetworkDHCP=0 $STATIC NetworkFTPEnabled=0 NetworkSyslogEnabled=1 NetworkSyslogServerIPAddress=" ;;
	nodevice) echo "NetworkEnabled=1 NetworkType=ethernet NetworkDHCP=0 $STATIC" ;;
	disabled) echo "NetworkEnabled=0" ;;
	tcp)      echo "NetworkEnabled=1 NetworkType=ethernet NetworkDHCP=0 $STATIC NetworkFTPEnabled=1 network.telnet=true" ;;
	esac
}

STATUS=0
for case in ${CASES:-static dhcp noaddr minimal nodevice disabled tcp}; do
	[ $case != pulled ] && [ $case != tcp ] || continue
	OPTS="-a trace=68"			# net and lcd
	[ $case == nodevice ] || OPTS="$OPTS -n none"
	CMD=$TESTS/cmd/net-link.cmd
	case $case in dhcp|noaddr) CMD=$TESTS/cmd/net-wait.cmd ;; esac
	NAME=$(basename "$CMD" .cmd)
	# shellcheck disable=SC2046,SC2086
	card $(settings $case)
	RUN_OPTS="$OPTS" "$TESTS/run-qemu.sh" -t 60 "$CMD" >/dev/null || STATUS=1
	{
		grep '^net ' "$OUT/$NAME.trace"
		# (how many problems: those there were as they were shown. The performance folders are read
		# beside the main loop, and what is wrong with them may be found before or after)
		grep '^lcd ' "$OUT/$NAME.trace" | tail -1 | sed -E 's/^lcd [0-9]+ problems?\|/lcd N problems|/'
	} > "$OUT/net-$case"
	expect "net-$case" "$OUT/net-$case" "net $case" || STATUS=1
done

case " ${CASES:-tcp} " in *" tcp "*)
	# shellcheck disable=SC2046
	card $(settings tcp)
	read -r TELNET FTP <<< "$(python3 -c "
import socket
s = [socket.create_server(('127.0.0.1', 0)) for _ in (1, 2)]
print(*(x.getsockname()[1] for x in s))")"
	# (it ends itself when the client is done: that says it by telnet, and at the latest after 90 s)
	"$TESTS/../qemu/run.sh" -t 90 -L 4 -n "hostfwd=tcp:127.0.0.1:$TELNET-:23,hostfwd=tcp:127.0.0.1:$FTP-:21" -l "$OUT/net-tcp.log" > /dev/null 2>&1 &
	python3 "$TESTS/nettcp.py" "$TELNET" "$FTP" > "$OUT/net-tcp.txt" 2>&1
	wait $!
	check "the console over telnet" "$OUT/net-tcp.txt" "^telnet: answered"
	check "a file by FTP, there and back" "$OUT/net-tcp.txt" "^ftp: the same file came back"
	;;
esac

# Pulled out and put back three times: what the hub's driver does then, called at its
# address in the kernel, as tests/hw/usbport.py does. (QEMU itself ends, on an assert,
# when a device goes that is being polled, by its device_del too: so the adapter is taken
# from the network first. While frames come and go: tests/host/xhci)
case " $CASES " in *" pulled "*)
	# shellcheck disable=SC2046
	card $(settings pulled)
	LOG=$OUT/net-pulled.log
	. "$TESTS/../tools/toolchain.sh"
	use_toolchain aarch64-none-elf || STATUS=1
	SYMBOLS=$(aarch64-none-elf-nm -C "$TESTS/../src/kernel8.elf")
	at() { echo "0x$(grep -F " T $1" <<< "$SYMBOLS" | head -1 | cut -d' ' -f1)"; }
	{
		echo 'wait until 30000 require("native").md_net_running() ~= 0'
		cat <<EOF
lua local c = require("ffi").cast _G.hub = c("void *(*) (void *, const char *, bool)", $(at "CDeviceNameService::GetDevice(char const*, bool)")) (c("void *(*) (void)", $(at "CDeviceNameService::Get()")) (), "uhub1", false)
lua function _G.drop() local c = require("ffi").cast c("void (*) (void *, bool)", $(at "CNetDevice::RemoveNetDevice(bool)")) (c("void *(*) (int)", $(at "CNetDevice::GetNetDevice(TNetDeviceType)")) (0), true) end
lua function _G.pull() local f = require("ffi").cast("bool (*) (void *, unsigned)", $(at "CUSBStandardHub::RemoveDeviceAt(unsigned int)")) for i = 0, 7 do f(hub, i) end end
lua function _G.plug() require("ffi").cast("bool (*) (void *)", $(at "CUSBStandardHub::ReScanDevices()")) (hub) end
EOF
		for i in 1 2 3; do
			echo 'lua drop()'
			echo 'wait 300'
			echo 'lua pull()'
			echo 'wait until 5000 require("native").md_net_running() == 0'
			echo "lua print(\"NETGONE\" .. \"$i\", require(\"native\").md_net_running() == 0)"
			echo 'wait 1000'
			echo 'lua plug()'
			echo 'wait until 20000 require("native").md_net_running() ~= 0'
			echo "lua print(\"NETBACK\" .. \"$i\", require(\"native\").md_net_running() ~= 0)"
			echo 'wait 1000'
		done
		echo 'quit 0'
	} > "$OUT/net-pulled.cmd"
	RUN_OPTS="-n none" "$TESTS/run-qemu.sh" -t 150 "$OUT/net-pulled.cmd" >/dev/null || STATUS=1
	for i in 1 2 3; do
		check "the adapter pulled out, $i" "$LOG" "NETGONE$i	true"
		check "... and put back" "$LOG" "NETBACK$i	true"
	done
	;;
esac
card	# back to the default settings
exit $STATUS
