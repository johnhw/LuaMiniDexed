# nimble.sh: sourced by the host test: which of NimBLE is built, from its checkout $N. NIMBLE_INCLUDE, NIMBLE_SOURCES
NIMBLE_INCLUDE=(-I"$N/nimble/include" -I"$N/nimble/host/include" -I"$N/nimble/host/services/gap/include"
	-I"$N/nimble/host/services/gatt/include" -I"$N/nimble/transport/include" -I"$N/porting/nimble/include")
NIMBLE_SOURCES=("$N"/porting/nimble/src/{endian,mem,nimble_port,os_mbuf,os_mempool,os_msys}.c
	"$N/nimble/transport/src/transport.c" "$N"/nimble/host/services/{gap/src/ble_svc_gap,gatt/src/ble_svc_gatt}.c)
for f in "$N"/nimble/host/src/*.c; do
	[ "$(basename "$f")" = ble_gatts_lcl.c ] || NIMBLE_SOURCES+=("$f")	# (a shell's listing: needs a console)
done
