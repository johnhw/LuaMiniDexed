#!/bin/sh
#
# Which of NimBLE is built, a line each: its sources, or its folders of headers. For the kernel (feature.mk) and the host test ble.
#
# Usage: nimble.sh UPSTREAM sources|include     (UPSTREAM: its checkout)
#
cd "$1" || exit 1
case $2 in
include)
	for d in nimble/include nimble/host/include nimble/host/services/gap/include nimble/host/services/gatt/include \
		nimble/transport/include porting/nimble/include; do echo "$1/$d"; done ;;
sources)
	for f in endian mem nimble_port os_mbuf os_mempool os_msys; do echo "$1/porting/nimble/src/$f.c"; done
	echo "$1/nimble/transport/src/transport.c"
	echo "$1/nimble/host/services/gap/src/ble_svc_gap.c"
	echo "$1/nimble/host/services/gatt/src/ble_svc_gatt.c"
	for f in nimble/host/src/*.c; do
		[ "${f##*/}" = ble_gatts_lcl.c ] || echo "$1/$f"	# (a shell's listing: needs a console)
	done ;;
esac
