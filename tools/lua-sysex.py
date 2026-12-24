#!/usr/bin/env python3
#
# Makes the MIDI SysEx messages that load a Lua script into MiniDexed at
# run time, or unload one, or send a performance (see src/lua/scripts.lua
# for the protocol).
#
#   lua-sysex.py load FILE [--name NAME] [--store | --library] [-o OUT.syx | --hex]
#   lua-sysex.py perf FILE.json [--name NAME] [--store] [-o OUT.syx | --hex]
#                                     a performance (the patch editor's
#                                     JSON): played at once; --store also
#                                     saves it as a new performance of the
#                                     current bank. NAME: the file's "name",
#                                     else the file's name
#   lua-sysex.py get --port PORT [-o FILE.json]
#                                     the Pi's current performance, as the
#                                     patch editor's JSON (default: its
#                                     name .json)
#   lua-sysex.py unload NAME [--delete] [-o OUT.syx | --hex]
#   lua-sysex.py reset [--safe] [-o OUT.syx | --hex]   a full reset
#   lua-sysex.py reboot [normal | readonly | iron] [-o OUT.syx | --hex]
#                                     restart the Pi (in that boot.mode, for
#                                     that boot only: normal opens an SD card
#                                     that is read-only)
#
# The name defaults to the file's name without .lua. --store also writes
# the script to SD:/lua/scripts/ (so it loads at every boot); --library
# writes it to SD:/lua/library/ instead (loaded when a performance names
# it in its load_scripts); --delete removes it from both.
#
# Output: a .syx file (send it with any SysEx tool, with a short pause
# between messages, e.g. "amidi -p hw:1 -s OUT.syx -i 20"), or with --hex
# one message per line in hex, or with --port NAME sent directly through
# python-mido, waiting for MiniDexed's answer to each message.

import argparse
import sys
import time

HEADER = [0xF0, 0x7D, 0x4D, 0x44]
BEGIN, DATA, END, UNLOAD, RESET, REBOOT, PERF, GET, READ, REBOOT_AS = 1, 2, 3, 4, 5, 6, 7, 8, 9, 10
MODES = ["normal", "readonly", "iron"]	# (CBootMode::TMode)
SEND, REPLY = 0x7E, 0x7F
CHUNK = 256		# source bytes per DATA message

# The answers' statuses, by number: scripts.lua's name (M.Status) and what
# it means (tests/host/sysex.sh checks they are scripts.lua's)
STATUS = [("ok", "ok"), ("bad_message", "bad message"),
          ("no_transfer", "no transfer or out of sequence"), ("too_big", "too big"),
          ("bad_data", "wrong size or checksum"), ("lua_error", "Lua error (see the log)"),
          ("store_failed", "cannot store"), ("disabled", "disabled (lua.script_sysex = false)"),
          ("bad_name", "bad name"), ("not_loaded", "not loaded"),
          ("bad_file", "not a performance file (see the log)"),
          ("busy", "busy (loading a performance): try again")]


def status_text(status):
    return STATUS[status][1] if status < len(STATUS) else "status %d" % status


def stem(path):
    """A file's name without its folder or extension"""
    return path.replace("\\", "/").split("/")[-1].rsplit(".", 1)[0]


def num(value, count):
    return [(value >> (7 * i)) & 0x7F for i in range(count)]


def fnv1a(data):
    h = 2166136261
    for b in data:
        h = ((h ^ b) * 16777619) & 0xFFFFFFFF
    return h


def pack(data):
    out = []
    for i in range(0, len(data), 7):
        group = data[i:i + 7]
        out.append(sum(((b >> 7) & 1) << k for k, b in enumerate(group)))
        out.extend(b & 0x7F for b in group)
    return out


def name_bytes(name):
    if not name or len(name) > 32 or not all(c.isalnum() or c in "_-" for c in name):
        sys.exit("bad script name %r: letters, digits, _ and -, up to 32" % name)
    return list(name.encode("ascii"))


def perf_name_bytes(name):
    name = name[:40]
    if not name or not all(" " <= c <= "~" for c in name):
        sys.exit("bad performance name %r: printable ASCII, up to 40" % name)
    return list(name.encode("ascii"))


def load_messages(source, name, store, perf=False, library=False):
    nb = perf_name_bytes(name) if perf else name_bytes(name)
    flags = (1 if store or library else 0) | (2 if library else 0)
    msgs = [HEADER + [PERF if perf else BEGIN, flags] + num(len(source), 3) + nb + [0xF7]]
    for seq, i in enumerate(range(0, len(source), CHUNK)):
        msgs.append(HEADER + [DATA] + num(seq & 0x3FFF, 2) + pack(source[i:i + CHUNK]) + [0xF7])
    msgs.append(HEADER + [END] + num(fnv1a(source), 5) + [0xF7])
    return msgs


def unload_messages(name, delete):
    return [HEADER + [UNLOAD, 1 if delete else 0] + name_bytes(name) + [0xF7]]


def ask(out, inp, msg, timeout):
    """Sends msg (through python-mido) and waits for MiniDexed's answer to
    it: the data of a SEND (after its command and sequence), or None for a
    REPLY of ok. Exits on another status, or if no answer comes."""
    import mido
    out.send(mido.Message("sysex", data=msg[1:-1]))
    deadline = time.time() + timeout
    while True:
        r = inp.poll()
        if r is None:
            if time.time() > deadline:
                sys.exit("no answer from MiniDexed")
            time.sleep(0.002)
            continue
        d = list(r.bytes()) if r.type == "sysex" else []
        if d[:4] != HEADER or len(d) < 7 or d[5] != msg[4]:
            continue
        if d[4] == REPLY:
            if d[6] != 0:
                sys.exit("MiniDexed: %s" % status_text(d[6]))
            return None
        if d[4] == SEND:
            return d[6:-1]


def send(msgs, port_name, timeout):
    import mido
    with mido.open_output(port_name) as out, mido.open_input(port_name) as inp:
        for m in msgs:
            ask(out, inp, m, timeout)


def unpack(data):
    out = bytearray()
    for i in range(0, len(data), 8):
        high, group = data[i], data[i + 1:i + 8]
        out.extend(b | (((high >> k) & 1) << 7) for k, b in enumerate(group))
    return bytes(out)


def get(port_name, timeout):
    """The Pi's current performance (GET, then READ each piece): its text"""
    import mido

    def piece(out, inp, msg):
        d = ask(out, inp, msg, timeout)
        if d is None:
            sys.exit("MiniDexed: ok, but no performance came")
        return d

    with mido.open_output(port_name) as out, mido.open_input(port_name) as inp:
        head = piece(out, inp, HEADER + [GET, 0, 0xF7])
        size = sum(b << (7 * i) for i, b in enumerate(head[0:3]))
        hash_ = sum(b << (7 * i) for i, b in enumerate(head[3:8])) & 0xFFFFFFFF
        text = bytearray()
        seq = 0
        while len(text) < size:
            d = piece(out, inp, HEADER + [READ] + num(seq, 2) + [0xF7])
            text += unpack(d[2:])
            seq += 1
        if len(text) != size or fnv1a(text) != hash_:
            sys.exit("the performance arrived damaged (try again)")
        return bytes(text)


def main():
    ap = argparse.ArgumentParser(description="Lua script SysEx for MiniDexed")
    sub = ap.add_subparsers(dest="cmd", required=True)
    lp = sub.add_parser("load")
    lp.add_argument("file")
    lp.add_argument("--name")
    lp.add_argument("--store", action="store_true")
    lp.add_argument("--library", action="store_true")
    gp = sub.add_parser("get")
    gp.add_argument("--port", required=True)
    gp.add_argument("-o", "--output")
    gp.add_argument("--timeout", type=float, default=2.0)
    pp = sub.add_parser("perf")
    pp.add_argument("file")
    pp.add_argument("--name")
    pp.add_argument("--store", action="store_true")
    up = sub.add_parser("unload")
    up.add_argument("name")
    up.add_argument("--delete", action="store_true")
    rp = sub.add_parser("reset")
    rp.add_argument("--safe", action="store_true")
    bp = sub.add_parser("reboot")
    bp.add_argument("mode", nargs="?", choices=MODES)
    for p in (lp, pp, up, rp, bp):
        p.add_argument("-o", "--output")
        p.add_argument("--hex", action="store_true")
        p.add_argument("--port")
        p.add_argument("--timeout", type=float, default=2.0)
    a = ap.parse_args()

    if a.cmd == "get":
        import json
        text = get(a.port, a.timeout)
        path = a.output
        if not path:
            name = json.loads(text).get("name") or "performance"
            path = "".join("_" if c in '\\/:*?"<>|' else c for c in name) + ".json"
        with open(path, "wb") as f:
            f.write(text)
        print("%s: %d bytes" % (path, len(text)))
        return

    if a.cmd == "load":
        with open(a.file, "rb") as f:
            source = f.read()
        msgs = load_messages(source, a.name or stem(a.file), a.store, library=a.library)
    elif a.cmd == "perf":
        import json
        with open(a.file, "rb") as f:
            source = f.read()
        name = a.name
        if not name:
            try:
                name = json.loads(source).get("name")
            except (ValueError, AttributeError):
                name = None
        msgs = load_messages(source, name or stem(a.file), a.store, perf=True)
    elif a.cmd == "unload":
        msgs = unload_messages(a.name, a.delete)
    elif a.cmd == "reset":
        msgs = [HEADER + [RESET, 1 if a.safe else 0, 0xF7]]
    else:
        msgs = [HEADER + ([REBOOT_AS, MODES.index(a.mode)] if a.mode else [REBOOT]) + [0xF7]]

    if a.port and a.cmd in ("reset", "reboot"):
        import mido	# no answer comes back
        with mido.open_output(a.port) as out:
            out.send(mido.Message("sysex", data=msgs[0][1:-1]))
    elif a.port:
        send(msgs, a.port, a.timeout)
    elif a.hex:
        for m in msgs:
            print(" ".join("%02X" % b for b in m))
    elif a.output:
        with open(a.output, "wb") as f:
            for m in msgs:
                f.write(bytes(m))
    else:
        sys.exit("give -o FILE, --hex or --port")


if __name__ == "__main__":
    main()
