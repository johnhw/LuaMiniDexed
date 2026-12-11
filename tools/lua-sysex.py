#!/usr/bin/env python3
#
# Makes the MIDI SysEx messages that load a Lua script into MiniDexed at
# run time, or unload one (see src/lua/scripts.lua for the protocol).
#
#   lua-sysex.py load FILE [--name NAME] [--store] [-o OUT.syx | --hex]
#   lua-sysex.py unload NAME [--delete] [-o OUT.syx | --hex]
#   lua-sysex.py reset [--safe] [-o OUT.syx | --hex]   a full reset
#   lua-sysex.py reboot [-o OUT.syx | --hex]           restart the Pi
#
# The name defaults to the file's name without .lua. --store also writes
# the script to SD:/lua/scripts/ (so it loads at every boot); --delete
# removes it from there.
#
# Output: a .syx file (send it with any SysEx tool, with a short pause
# between messages, e.g. "amidi -p hw:1 -s OUT.syx -i 20"), or with --hex
# one message per line in hex, or with --port NAME sent directly through
# python-mido, waiting for MiniDexed's answer to each message.

import argparse
import sys
import time

HEADER = [0xF0, 0x7D, 0x4D, 0x44]
BEGIN, DATA, END, UNLOAD, RESET, REBOOT, REPLY = 1, 2, 3, 4, 5, 6, 0x7F
CHUNK = 256		# source bytes per DATA message

STATUS = ["ok", "bad message", "no transfer or out of sequence", "too big",
          "wrong size or checksum", "Lua error (see the log)", "cannot store",
          "disabled (lua.script_sysex = false)", "bad name", "not loaded"]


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


def load_messages(source, name, store):
    msgs = [HEADER + [BEGIN, 1 if store else 0] + num(len(source), 3) + name_bytes(name) + [0xF7]]
    for seq, i in enumerate(range(0, len(source), CHUNK)):
        msgs.append(HEADER + [DATA] + num(seq & 0x3FFF, 2) + pack(source[i:i + CHUNK]) + [0xF7])
    msgs.append(HEADER + [END] + num(fnv1a(source), 5) + [0xF7])
    return msgs


def unload_messages(name, delete):
    return [HEADER + [UNLOAD, 1 if delete else 0] + name_bytes(name) + [0xF7]]


def send(msgs, port_name, timeout):
    import mido
    with mido.open_output(port_name) as out, mido.open_input(port_name) as inp:
        for m in msgs:
            out.send(mido.Message("sysex", data=m[1:-1]))
            deadline = time.time() + timeout
            while True:
                r = inp.poll()
                if r is None:
                    if time.time() > deadline:
                        sys.exit("no answer from MiniDexed")
                    time.sleep(0.002)
                    continue
                d = list(r.bytes()) if r.type == "sysex" else []
                if d[:5] == HEADER + [REPLY] and d[5] == m[4]:
                    status = d[6]
                    if status != 0:
                        text = STATUS[status] if status < len(STATUS) else str(status)
                        sys.exit("MiniDexed: %s" % text)
                    break


def main():
    ap = argparse.ArgumentParser(description="Lua script SysEx for MiniDexed")
    sub = ap.add_subparsers(dest="cmd", required=True)
    lp = sub.add_parser("load")
    lp.add_argument("file")
    lp.add_argument("--name")
    lp.add_argument("--store", action="store_true")
    up = sub.add_parser("unload")
    up.add_argument("name")
    up.add_argument("--delete", action="store_true")
    rp = sub.add_parser("reset")
    rp.add_argument("--safe", action="store_true")
    bp = sub.add_parser("reboot")
    for p in (lp, up, rp, bp):
        p.add_argument("-o", "--output")
        p.add_argument("--hex", action="store_true")
        p.add_argument("--port")
        p.add_argument("--timeout", type=float, default=2.0)
    a = ap.parse_args()

    if a.cmd == "load":
        with open(a.file, "rb") as f:
            source = f.read()
        name = a.name or a.file.replace("\\", "/").split("/")[-1].rsplit(".", 1)[0]
        msgs = load_messages(source, name, a.store)
    elif a.cmd == "unload":
        msgs = unload_messages(a.name, a.delete)
    elif a.cmd == "reset":
        msgs = [HEADER + [RESET, 1 if a.safe else 0, 0xF7]]
    else:
        msgs = [HEADER + [REBOOT, 0xF7]]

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
