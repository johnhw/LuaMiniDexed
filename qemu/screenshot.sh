#!/bin/bash
#
# A picture of the HDMI screen in QEMU: boots the kernel (qemu/build.sh and
# qemu/make-sd.sh first), optionally sends a console command file, takes a
# screendump on the QEMU monitor after SECS seconds, stops QEMU and writes
# the screen as a PNG.
#
# Usage: qemu/screenshot.sh [-t SECS] [-i CMDFILE] [-c X,Y,W,H] OUT.png
#   -t SECS     when to take it, from the start (default 8)
#   -i FILE     console commands to send (src/lua/console.lua); it should
#               not quit before SECS (end it with "wait 60000")
#   -c X,Y,W,H  only this part of the screen (pixels)
#
# The serial log is in OUT.log. Exit status 0 if the picture was written.
#
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
SECS=8
CMDFILE=
CROP=
usage() { sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p}' "$0"; exit 2; }
while getopts "t:i:c:" opt; do
	case $opt in
	t) SECS=$OPTARG ;;
	i) CMDFILE=$OPTARG ;;
	c) CROP=$OPTARG ;;
	*) usage ;;
	esac
done
shift $((OPTIND - 1))
[ $# -eq 1 ] || usage
[[ -z $CROP || $CROP =~ ^[0-9]+,[0-9]+,[0-9]+,[0-9]+$ ]] || { echo "screenshot: -c is X,Y,W,H (pixels)"; exit 2; }
OUT=$1
WORK=$(mktemp -d "${TMPDIR:-/tmp}/screenshot.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
SOCK=$WORK/mon.sock

# (the serial port on stdio, as tests/run-qemu.sh has it: -l would take
# it from the command file)
ARGS=(-t $((SECS + 30)) -L 3 -m "$SOCK")
[ -n "$CMDFILE" ] && ARGS+=(-i "$CMDFILE")
"$HERE/run.sh" "${ARGS[@]}" > "$OUT.log" 2>&1 &
RUN=$!

# The dump at SECS, then quit (QEMU ends; run.sh's time limit is the
# fallback)
python3 - "$SOCK" "$SECS" "$WORK/shot.ppm" <<'EOF'
import os, socket, sys, time
sock, secs, ppm = sys.argv[1], float(sys.argv[2]), sys.argv[3]
start = time.time()
s = None
while time.time() - start < 30:
    try:
        s = socket.socket(socket.AF_UNIX)
        s.connect(sock)
        break
    except OSError:
        s = None
        time.sleep(0.2)
if s is None:
    sys.exit("screenshot: no QEMU monitor")
s.settimeout(2)
time.sleep(max(0.0, secs - (time.time() - start)))
def cmd(c):
    s.send(c.encode() + b"\n")
    try:
        time.sleep(0.5)
        s.recv(65536)
    except OSError:
        pass
cmd("screendump " + ppm)
for _ in range(20):
    if os.path.exists(ppm) and os.path.getsize(ppm) > 0:
        break
    time.sleep(0.25)
time.sleep(0.5)
cmd("quit")
EOF
wait $RUN 2> /dev/null

[ -s "$WORK/shot.ppm" ] || { echo "screenshot: no screendump (see $OUT.log)"; exit 1; }

# PPM to PNG, the part asked for
python3 "$HERE/../tools/pngfile.py" "$WORK/shot.ppm" "$OUT" "$CROP" | sed 's/^/screenshot: /'
exit "${PIPESTATUS[0]}"
