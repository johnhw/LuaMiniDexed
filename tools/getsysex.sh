#!/bin/sh

# Get voices from
# https://yamahablackboxes.com/collection/yamaha-dx7-synthesizer/patches/

mkdir -p sysex/voice/

# (a Mac has curl and no wget)
if command -v wget > /dev/null; then
	fetch() { wget "$1" -O "$2"; }
elif command -v curl > /dev/null; then
	fetch() { curl -fL "$1" -o "$2"; }
else
	echo "getsysex.sh: needs wget or curl" >&2
	exit 1
fi
# One that is there is kept, and one cut short is fetched again. Exit status 1 if one did not come
Failed=0
get() {
	[ -s "$2" ] || { fetch "$1" "$2.part" && mv "$2.part" "$2"; } || Failed=$((Failed + 1))
}

DIR="https://yamahablackboxes.com/patches/dx7/factory"

# get "${DIR}"/rom1a.syx sysex/voice/000000_rom1a.syx
# get "${DIR}"/rom1b.syx sysex/voice/000001_rom1b.syx
# get "${DIR}"/rom2a.syx sysex/voice/000002_rom2a.syx
# get "${DIR}"/rom2b.syx sysex/voice/000003_rom2b.syx
get "${DIR}"/rom3a.syx sysex/voice/000001_rom3a.syx
get "${DIR}"/rom3b.syx sysex/voice/000002_rom3b.syx
get "${DIR}"/rom4a.syx sysex/voice/000003_rom4a.syx
get "${DIR}"/rom4b.syx sysex/voice/000004_rom4b.syx

DIR="https://yamahablackboxes.com/patches/dx7/vrc"

get "${DIR}"/vrc101b.syx sysex/voice/000005_vrc101b.syx
get "${DIR}"/vrc102a.syx sysex/voice/000006_vrc102a.syx
get "${DIR}"/vrc102b.syx sysex/voice/000007_vrc102b.syx
get "${DIR}"/vrc103a.syx sysex/voice/000008_vrc103a.syx
get "${DIR}"/vrc103b.syx sysex/voice/000009_vrc103b.syx
get "${DIR}"/vrc104a.syx sysex/voice/000010_vrc104a.syx
get "${DIR}"/vrc104b.syx sysex/voice/000011_vrc104b.syx
get "${DIR}"/vrc105a.syx sysex/voice/000012_vrc105a.syx
get "${DIR}"/vrc105b.syx sysex/voice/000013_vrc105b.syx
get "${DIR}"/vrc106a.syx sysex/voice/000014_vrc106a.syx
get "${DIR}"/vrc106b.syx sysex/voice/000015_vrc106b.syx
get "${DIR}"/vrc107a.syx sysex/voice/000016_vrc107a.syx
get "${DIR}"/vrc107b.syx sysex/voice/000017_vrc107b.syx
get "${DIR}"/vrc108a.syx sysex/voice/000018_vrc108a.syx
get "${DIR}"/vrc108b.syx sysex/voice/000019_vrc108b.syx
get "${DIR}"/vrc109a.syx sysex/voice/000020_vrc109a.syx
get "${DIR}"/vrc109b.syx sysex/voice/000021_vrc109b.syx
get "${DIR}"/vrc110a.syx sysex/voice/000022_vrc110a.syx
get "${DIR}"/vrc110b.syx sysex/voice/000023_vrc110b.syx
get "${DIR}"/vrc111a.syx sysex/voice/000024_vrc111a.syx
get "${DIR}"/vrc111b.syx sysex/voice/000025_vrc111b.syx
get "${DIR}"/vrc112a.syx sysex/voice/000026_vrc112a.syx
get "${DIR}"/vrc112b.syx sysex/voice/000027_vrc112b.syx

[ "$Failed" = 0 ] || { echo "getsysex.sh: $Failed voice banks did not come: run it again" >&2; exit 1; }
