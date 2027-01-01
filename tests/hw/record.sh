#!/bin/bash
#
# Recording on a real Pi (notes/recording.md, step 5), over the console
# (telnet) and FTP: TG 1 holds a note while the output is recorded in once
# mode for SECONDS; it is saved as float and as 16-bit, each timed; both
# files are fetched and checked (the header, the length, not silent, the
# pitch by autocorrelation). Then loop mode across a wrap, an abort of a
# save (how soon it is taken, no file left), and the sound device's
# underruns, which recording must not add to; dry against the mix (a
# reverb's tail in one, not the other). The record settings are put
# back and the files removed at the end, and if it is cut short too.
#
# Usage: MINIDEXED_IP=... tests/hw/record.sh [SECONDS] [NOTE]
#   SECONDS  the once recording's length (default 30)
#   NOTE     the note held (default 69, A4: 440 Hz at the default tuning)
#   needs network.telnet = true on the Pi (the console), python3
#
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
[ -n "$MINIDEXED_IP" ] || { echo "record.sh: set MINIDEXED_IP" >&2; exit 1; }
SECONDS_=${1:-30}
NOTE=${2:-69}
OUT=$REPO/qemu/out/hw/record
mkdir -p "$OUT"
. "$HERE/pilock.sh"
pi_lock record.sh || exit 1
exec python3 - "$REPO" "$MINIDEXED_IP" "$SECONDS_" "$NOTE" "$OUT" <<'PY'
import atexit, re, signal, struct, subprocess, sys, time, math, array
repo, ip, seconds, note, out = sys.argv[1], sys.argv[2], float(sys.argv[3]), int(sys.argv[4]), sys.argv[5]
failed = 0

def console(lines, wait=3, until=None):
    """Console lines over telnet; the log printed back, with nothing of the network's settings"""
    cmd = ["python3", repo + "/tools/hwconsole.py", "-p", "tcp:" + ip, "send", "-t", str(wait)]
    if until:                   # (not the console's echo of the command: there a quote follows)
        cmd += ["-u", until + r"""(?!["'])"""]
    r = subprocess.run(cmd + lines, capture_output=True, text=True, timeout=wait + 60)
    return "\n".join(l for l in r.stdout.splitlines()
                     if not re.search("wpa|ssid|psk", l, re.I) and "lua: > " not in l and not l.startswith("lua "))

def lua(code, wait=3, until=None):
    return console(["lua " + code], wait, until)

def value(text, key):
    m = re.findall(key + r"=(\S+)", text)
    return m[-1] if m else None

def check(ok, what):
    global failed
    print(("ok: " if ok else "FAILED: ") + what)
    if not ok:
        failed += 1

def deploy(*args):
    return subprocess.run(["python3", repo + "/tools/deploy.py", "--ip", ip] + list(args),
                          capture_output=True, text=True, timeout=600)

R = 'local r=require("record") '
STATUS = 'local s=r.status() print("STATE="..s.state, "HELD="..s.seconds, "FILE="..tostring(s.file), "UNDERRUNS="..require("native").md_audio_underruns()) '

def status():
    t = lua(R + STATUS, 3, "UNDERRUNS=")
    return value(t, "STATE"), float(value(t, "HELD") or 0), value(t, "FILE"), int(value(t, "UNDERRUNS") or -1)

wanted = {}                     # the settings so far: each configure adds to them (a change of
                                # mode, seconds or reserve_mb lets the recording go)
def configure(**kw):
    wanted.update(kw)
    fields = ", ".join('%s = %s' % (k, repr(v).replace("'", '"') if isinstance(v, str) else
                                    ("true" if v is True else "false" if v is False else v)) for k, v in wanted.items())
    t = lua(R + 'local c={} for k,v in pairs(require("config").current.record or {}) do c[k]=v end '
            'for k,v in pairs({' + fields + '}) do c[k]=v end r.configure({record=c}) print("CONF=".."ok")', 3, "CONF=")
    if "CONF=ok" not in t:
        print("  configure: " + t.replace("\n", "\n  configure: "))
    return "CONF=ok" in t

def save_and_wait(limit=600):
    """record.save(), then the state until saved (the console answers between slices); (path, seconds)"""
    t0 = time.time()
    t = lua(R + 'local ok, p = r.save() print("SAVE="..tostring(ok), "PATH="..tostring(p))', 3, "SAVE=")
    path = value(t, "PATH")
    if value(t, "SAVE") != "true":
        return None, 0
    while time.time() - t0 < limit:
        state, _, _, _ = status()
        if state in ("saved", "held", "full", "recording"):
            break
    took = time.time() - t0
    t = lua('local n=require("native") local ffi=require("ffi") local i=ffi.new("md_record_info") '
            'n.md_record_status(i) print("SAVEUS="..i.save_us, "RESULT="..i.save, "RUNS="..i.save_runs)', 3, "SAVEUS=")
    print("  save %s: %s s on the Pi (%.1f s from here), result %s, runs %s" %
          (path, int(value(t, "SAVEUS") or 0) / 1e6, took, value(t, "RESULT"), value(t, "RUNS")))
    return path, int(value(t, "SAVEUS") or 0) / 1e6

def fetch(path):
    local = out + "/" + path.split("/")[-1]
    r = deploy("get", path.replace("SD:/", ""), local)
    return local if r.returncode == 0 else None

def wav(local):
    with open(local, "rb") as f:
        b = f.read()
    w = {"size": len(b)}
    if b[:4] != b"RIFF" or b[8:12] != b"WAVE":
        return None
    at = 12
    while at + 8 <= len(b):
        cid, n = b[at:at + 4], struct.unpack("<I", b[at + 4:at + 8])[0]
        if cid == b"fmt ":
            w["format"], w["channels"], w["rate"] = struct.unpack("<HHI", b[at + 8:at + 16])
            w["bits"] = struct.unpack("<H", b[at + 22:at + 24])[0]
        elif cid == b"data":
            w["data"] = b[at + 8:at + 8 + n]
            break
        at += 8 + n + (n & 1)
    return w

def samples(w):
    """The left channel, as floats"""
    if w["bits"] == 32:
        a = array.array("f", w["data"])
    else:
        a = array.array("h", w["data"])
        a = array.array("f", (x / 32768.0 for x in a))
    return a[0::w["channels"]]

def pitch(x, rate):
    """The pitch of a stretch by autocorrelation (50-2000 Hz)"""
    n = min(len(x), 4096)
    seg = x[len(x) // 2: len(x) // 2 + n]
    best, best_lag = -1e9, 0
    for lag in range(int(rate / 2000), int(rate / 50)):
        c = sum(seg[i] * seg[i + lag] for i in range(0, n - lag, 2))
        if c > best:
            best, best_lag = c, lag
    return rate / best_lag if best_lag else 0

@atexit.register
def put_back():
    """The Pi as it was, however this ends: the note let go, the reverb, the recorder's settings; and the files gone"""
    lua('require("midi").note_off(1, %d) local s, fx, b = require("synth"), require("fx"), _G.RB _G.RB = nil '
        'if b then s.param(1, "reverb_send", b[1]) fx.set("reverb", "size", b[2]) fx.set("reverb", "level", b[3]) '
        'fx.set("reverb", "enabled", b[4]) end print("RB=".."2")' % note, 3, "RB=")
    lua(R + 'if r.status().state == "recording" then r.stop() end r.configure(require("config").current) print("BACK=".."1")', 3, "BACK=")
    lua('local lfs=require("lfs") if lfs.attributes("SD:/rectest") then for n in lfs.dir("SD:/rectest") do '
        'if n:match("%.wav$") or n:match("%.mid$") or n:match("%.lua$") then os.remove("SD:/rectest/"..n) end end '
        'lfs.rmdir("SD:/rectest") end print("CLEAN=".."1")', 10, "CLEAN=")

for s in (signal.SIGTERM, signal.SIGHUP):       # (test.sh ends a row that hangs so)
    signal.signal(s, lambda *_: sys.exit(1))

print("record.sh: %s s, note %d" % (seconds, note))
console(["demo off"], 2)       # (a card with debug.demo plays a scale after the boot)
state0, _, _, under0 = status()
check(state0 is not None, "the console answers (state %s)" % state0)

# Once: the note held, recorded, stopped
check(configure(mode="once", seconds=max(60, int(seconds) + 10), save_on_stop=False, naming="custom",
                path="rectest", format="float", target="SD:"), "configured: once")
lua(R + 'require("midi").note_on(1, %d, 110) print("START="..tostring(r.start()))' % note, 3, "START=")
time.sleep(seconds)
lua(R + 'require("midi").note_off(1, %d) print("STOP="..tostring(r.stop()))' % note, 3, "STOP=")
state, held, _, under1 = status()
check(state == "held" and abs(held - seconds) < 1.5, "held %.2f s (state %s)" % (held, state))

expected_mb = held * 48000 * 2 * 4 / 1048576
path, took = save_and_wait()
check(path is not None, "float saved")
if path:
    print("  %.1f MB: %.1f MB/s" % (expected_mb, expected_mb / max(took, 1e-3)))
    local = fetch(path)
    w = local and wav(local)
    check(bool(w) and w["format"] in (3, 0xFFFE) and w["bits"] == 32, "float: a float WAV fetched")
    if w:
        n = len(w["data"]) // (4 * w["channels"])
        check(abs(n / w["rate"] - held) < 0.01, "float: %.2f s in the file" % (n / w["rate"]))
        x = samples(w)
        peak = max(abs(v) for v in x[::7])
        check(peak > 0.001, "float: not silent (peak %.4f)" % peak)
        f = pitch(x, w["rate"])
        want = 440.0 * 2 ** ((note - 69) / 12)
        check(abs(f / want - 1) < 0.03 or abs(f / want * 2 - 1) < 0.03,
              "float: the pitch %.1f Hz (the note %.1f)" % (f, want))

# 16-bit, the same recording
check(configure(format="16"), "configured: 16-bit")
path16, took16 = save_and_wait()
check(path16 is not None, "16-bit saved")
if path16:
    print("  %.1f MB: %.1f MB/s" % (expected_mb / 2, expected_mb / 2 / max(took16, 1e-3)))
    local = fetch(path16)
    w = local and wav(local)
    check(bool(w) and w["format"] in (1, 0xFFFE) and w["bits"] == 16, "16: a PCM WAV fetched")
    if w:
        n = len(w["data"]) // (2 * w["channels"])
        check(abs(n / w["rate"] - held) < 0.01, "16: %.2f s in the file" % (n / w["rate"]))

# An abort: asked just after the save starts; taken within a slice or two
lua(R + 'r.save() r.abort() print("ASKED=".."1")', 3, "ASKED=")
time.sleep(2)
state, held2, _, _ = status()
t = lua('local ffi=require("ffi") local i=ffi.new("md_record_info") require("native").md_record_status(i) print("RESULT="..i.save)', 3, "RESULT=")
check(value(t, "RESULT") == "4", "abort: the save aborted (result %s)" % value(t, "RESULT"))
check(abs(held2 - held) < 0.01, "abort: the recording kept")

# Loop: 10 s kept of 25
check(configure(mode="loop", seconds=10, format="float"), "configured: loop")
lua('require("midi").note_on(1, %d, 110) print("N=".."1")' % note, 3, "N=")
time.sleep(25)
lua('require("midi").note_off(1, %d) print("N=".."1")' % note, 3, "N=")
state, held, _, _ = status()
check(state == "recording" and abs(held - 10) < 0.05, "loop: 10 s held, recording (%s, %.2f)" % (state, held))
pathl, _ = save_and_wait()
if pathl:
    local = fetch(pathl)
    w = local and wav(local)
    n = w and len(w["data"]) // (4 * w["channels"])
    check(bool(w) and abs(n / w["rate"] - 10) < 0.01, "loop: 10 s in the file")
state, _, _, under2 = status()
check(state == "recording", "loop: recording again after the save (%s)" % state)
print("  underruns: %d before, %d after recording, %d at the end (saves mute; a save's slices may add some)" %
      (under0, under1, under2))
check(under1 == under0, "recording added no underruns")

# Dry against the mix: a short note into a long reverb; the mix has a tail
# after the note, the dry (before the effects) has less
lua('local s, fx = require("synth"), require("fx") _G.RB = { s.tg_state(1).reverb_send, fx.get("reverb", "size"), '
    'fx.get("reverb", "level"), fx.get("reverb", "enabled") } s.param(1, "reverb_send", 99) '
    'fx.set("reverb", "size", 1) fx.set("reverb", "level", 4) fx.set("reverb", "enabled", 1) print("RB=".."1")', 3, "RB=")
tails = {}
for source in ("mix", "dry"):
    check(configure(mode="once", seconds=3, format="float", source=source), "configured: " + source)
    time.sleep(4)                       # (the last tail gone)
    lua(R + 'r.start() require("midi").note_on(1, %d, 127) print("N=".."1")' % note, 3, "N=")
    time.sleep(0.3)
    lua('require("midi").note_off(1, %d) print("N=".."1")' % note, 3, "N=")
    time.sleep(3.5)
    p, _ = save_and_wait()
    loc = p and fetch(p)
    w = loc and wav(loc)
    if w:
        x = samples(w)
        r = w["rate"]
        head = sum(v * v for v in x[0:int(0.3 * r)]) / (0.3 * r)
        tail = sum(v * v for v in x[int(1.5 * r):int(3 * r)]) / (1.5 * r)
        tails[source] = tail / max(head, 1e-30)
        print("  %s: tail/head energy %.3g" % (source, tails[source]))
check(len(tails) == 2 and tails["mix"] > 4 * tails["dry"], "dry: much less tail than the mix")
print("record.sh: %d failed" % failed)
sys.exit(1 if failed else 0)
PY
