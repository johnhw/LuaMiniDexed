#!/bin/bash
#
# Host test of the Wi-Fi supplicant (hostap, the kernel's list of its files) and
# its driver for Circle, with our patches (hostap-*.diff), against a made-up
# chip and access point that does the whole WPA2 handshake, on a clock of its
# own: what is joined and what is not, protected management frames, hidden
# networks and those on 5 GHz, hundreds of networks, a chip that fails. And the
# bytes of the scan that ether4330.c asks of the chip. Each case is a process of
# its own: an assert, which halts a Pi, fails it. Needs gcc and g++.
#
# Usage: tests/host/wpa/wpa-test.sh [CASE...]
#        tests/host/wpa/wpa-test.sh fuzz SEED...   damaged beacons and handshakes, commands that fail
#        LOG=1 shows the supplicant's log and the chip's commands
#
. "$(dirname "$0")/../lib.sh"
need_circle
HOSTAP=$CIRCLE/addon/wlan/hostap
git -C "$HOSTAP" cat-file -e HEAD:src/drivers/driver_circle.cpp 2>/dev/null ||
	skip "Circle's hostap submodule is not checked out"

# hostap, and the Wi-Fi driver's source, as the build has them
mkdir "$OUT/hostap" "$OUT/circle" "$OUT/o" "$OUT/inc" "$OUT/inc/circle" "$OUT/inc/circle/sched" "$OUT/inc/wlan"
git -C "$HOSTAP" archive HEAD src wpa_supplicant | tar x -C "$OUT/hostap"
git -C "$CIRCLE" archive HEAD addon/wlan | tar x -C "$OUT/circle"
for p in "$SRC"/patches/hostap-*.diff; do
	(cd "$OUT/hostap" && git apply "$p") || { echo "FAILED: $p does not apply"; exit 1; }
done
for p in "$SRC"/patches/circle-wlan-*.diff; do
	(cd "$OUT/circle" && git apply "$p") || { echo "FAILED: $p does not apply"; exit 1; }
done
for h in circle/{string,netdevice,macaddress,types,sched/synchronizationevent}.h wlan/{bcm4343,p9compat}.h; do
	echo '#include "wpa-host.h"' > "$OUT/inc/$h"
done
cp "$OUT/circle/addon/wlan/etherevent.h" "$OUT/inc/wlan/"
sed -n '/^wlscanall(Ctlr \*ctl)$/,/^}$/p' "$OUT/circle/addon/wlan/ether4330.c" > "$OUT/inc/wlscanall.inc"

H=$OUT/hostap
Flags=(-g -O1 -w -fsanitize=address,undefined -fno-sanitize=alignment -fno-omit-frame-pointer
	-DCONFIG_DRIVER_CIRCLE -DCONFIG_CRYPTO_INTERNAL -DCONFIG_BACKEND_FILE -DCONFIG_NO_CONFIG_WRITE
	-DCONFIG_NO_RANDOM_POOL -DCONFIG_NO_ROBUST_AV -DCONFIG_NO_WMM_AC -DIEEE8021X_EAPOL
	-I"$OUT/inc" -I"$HERE" -I"$H/wpa_supplicant" -I"$H/src" -I"$H/src/common" -I"$H/src/crypto"
	-I"$H/src/rsn_supp" -I"$H/src/utils" -I"$H/src/drivers")
{
	(cd "$H/wpa_supplicant" && ls "$PWD"/{bss,bssid_ignore,config,config_file,eap_register,events,notify,op_classes,rrm}.c \
		"$PWD"/{scan,twt,wpa_supplicant,wpas_glue}.c "$PWD/main_circle.cpp")
	(cd "$H/src" && ls "$PWD"/common/{hw_features_common,ieee802_11_common,ptksa_cache,wpa_common}.c \
		"$PWD"/crypto/{aes-internal,aes-internal-dec,aes-internal-enc,aes-unwrap,aes-wrap,aes-omac1}.c \
		"$PWD"/crypto/{md5-internal,md5,rc4,sha1-internal,sha1-pbkdf2,sha1-prf,sha1}.c \
		"$PWD"/crypto/{sha256-internal,sha256-prf,sha256-tlsprf,sha256,tls_none}.c \
		"$PWD"/drivers/{driver_circle.cpp,driver_common.c,drivers.c} "$PWD/eap_common/eap_common.c" \
		"$PWD"/eap_peer/{eap,eap_methods}.c "$PWD/eapol_supp/eapol_supp_sm.c" \
		"$PWD"/rsn_supp/{pmksa_cache,preauth,wpa,wpa_ie}.c \
		"$PWD"/utils/{base64,bitfield,common,config,crc32,eloop_circle,wpa_debug_circle,wpabuf,os_unix}.c)
	ls "$HERE"/*.cpp
} | xargs -P 8 -I{} sh -c 'o=$1/o/$(echo "${2#"$1"}" | tr / _).o; f=$2; shift 2
	case $f in
	*.cpp) exec g++ -std=c++17 -fpermissive "$@" -c "$f" -o "$o" ;;
	*os_unix.c) exec gcc -Dos_sleep=real_sleep -Dos_get_reltime=real_reltime -Dos_get_time=real_time "$@" -c "$f" -o "$o" ;;
	*) exec gcc "$@" -c "$f" -o "$o" ;;
	esac' sh "$OUT" {} "${Flags[@]}"
g++ -fsanitize=address,undefined "$OUT"/o/*.o -o "$OUT/wpa-test"
export ASAN_OPTIONS=detect_leaks=0
cd "$OUT"
if ! ./wpa-test "$@" 2> "$OUT/errors"; then
	grep -v "^$" "$OUT/errors" | head -60
	exit 1
fi
