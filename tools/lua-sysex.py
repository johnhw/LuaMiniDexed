#!/usr/bin/env python3
#
# Makes the MIDI SysEx messages that load a Lua script into MiniDexed at
# run time, or unload one, or send a performance (see src/lua/scripts.lua
# for the protocol); and asks it for what it has, over MIDI both ways
# (src/lua/remote.lua).
#
#   lua-sysex.py load FILE [--name NAME] [--store | --library] [-o OUT.syx | --hex]
#   lua-sysex.py perf FILE.json [--name NAME] [--store] [-o OUT.syx | --hex]
#                                     a performance (the patch editor's
#                                     JSON): played at once; --store also
#                                     saves it as a new performance of the
#                                     current bank, and says its number.
#                                     NAME: the file's "name",
#                                     else the file's name
#   lua-sysex.py get --port PORT [-o FILE.json]
#                                     the Pi's current performance, as the
#                                     patch editor's JSON (default: its
#                                     name .json)
#   lua-sysex.py list --port PORT [-o FILE.json]
#                                     what the synth has: each parameter's
#                                     name, range and default (-o: the whole
#                                     description, as JSON)
#   lua-sysex.py bank [N] --port PORT   the voices of bank N (1), and the banks
#   lua-sysex.py value NAME... --port PORT
#   lua-sysex.py set NAME VALUE [NAME VALUE...] --port PORT
#                                     values by name: tg1.volume, reverb.size,
#                                     tg1.voice.lfo.speed. VALUE: 90, 0.5,
#                                     true, or a word
#   lua-sysex.py watch [NAME...] --port PORT [--seconds S]
#                                     each change, whatever makes it, until
#                                     Ctrl-C (or for S seconds); a NAME that
#                                     ends with a dot is all that begin so
#                                     (tg1.); none: everything
#   lua-sysex.py unload NAME [--delete] [-o OUT.syx | --hex]
#   lua-sysex.py reset [--safe] [-o OUT.syx | --hex]   a full reset
#   lua-sysex.py reboot [normal | readonly | iron | lockdown | headless-lockdown] [-o OUT.syx | --hex]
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
# python-mido, waiting for MiniDexed's answer to each message. --port
# udp:HOST[:PORT[:LISTEN]] is MIDI over UDP, with no python-mido
# (network.udp_midi, whose network.udp_midi_address is this computer's or not
# set, and lua.script_sysex_network): sent to PORT (1999), heard on LISTEN (PORT).

import argparse
import json
import socket
import sys
import time

HEADER = [0xF0, 0x7D, 0x4D, 0x44]
BEGIN, DATA, END, UNLOAD, RESET, REBOOT, PERF, GET, READ, REBOOT_MODE, ASK = 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11
MODES = ["normal", "readonly", "iron", "lockdown", "headless-lockdown"]	# (CBootMode::TMode)
SEND, REPLY = 0x7E, 0x7F
CHUNK = 256		# source bytes per DATA message
PERFORMANCE, DESCRIPTION, BANK = 0, 1, 2	# what a GET asks for
MOST_NAMES = 16		# of an ASK (remote.lua's M.MostPaths)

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


class MidoLink:
    """A MIDI port both ways, through python-mido"""
    def __init__(self, name):
        try:
            import mido
        except ImportError:
            sys.exit("needs python-mido: pip install mido python-rtmidi (or --port udp:HOST)")
        self.mido = mido
        try:
            self.out, self.inp = mido.open_output(name), mido.open_input(name)
        except OSError as e:
            sys.exit("no MIDI port %s, both ways: %s" % (name, e))

    def send(self, msg):
        self.out.send(self.mido.Message("sysex", data=msg[1:-1]))

    def poll(self):
        """A SysEx message that has come, as a list of bytes, or None"""
        for r in self.inp.iter_pending():
            if r.type == "sysex":
                return list(r.bytes())
        return None


class UDPLink:
    """MIDI over UDP: HOST[:PORT[:LISTEN]]"""
    def __init__(self, where):
        parts = where.split(":")
        self.to = (parts[0], int(parts[1]) if len(parts) > 1 else 1999)
        self.s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.s.bind(("", int(parts[2]) if len(parts) > 2 else self.to[1]))
        self.s.setblocking(False)
        self.got, self.messages = None, []

    def send(self, msg):
        self.s.sendto(bytes(msg), self.to)

    def poll(self):
        while True:
            try:
                data = self.s.recv(65536)
            except BlockingIOError:
                break
            for b in data:		# (a long message comes in parts)
                if b == 0xF0:
                    self.got = [b]
                elif self.got is not None and b < 0xF8:
                    self.got.append(b)
                    if b >= 0x80:
                        if b == 0xF7:
                            self.messages.append(self.got)
                        self.got = None
        return self.messages.pop(0) if self.messages else None


def link(port_name):
    return UDPLink(port_name[4:]) if port_name.startswith("udp:") else MidoLink(port_name)


def wait(port, deadline, command):
    """The next answer of MiniDexed's to command, whole; None: none came"""
    while True:
        d = port.poll()
        if d is None:
            if time.time() > deadline:
                return None
            time.sleep(0.002)
        elif d[:4] == HEADER and len(d) >= 7 and d[4] in (SEND, REPLY) and d[5] == command:
            return d


def ask(port, msg, timeout):
    """Sends msg and waits for MiniDexed's answer to it: the data of a SEND
    (after its command), or the number (seq) of a REPLY of ok. Exits on another status,
    or if no answer comes."""
    port.send(msg)
    d = wait(port, time.time() + timeout, msg[4])
    if d is None:
        sys.exit("no answer from MiniDexed")
    if d[4] == SEND:
        return d[6:-1]
    if d[6] != 0:
        sys.exit("MiniDexed: %s" % status_text(d[6]))
    return d[7] | d[8] << 7


def send(msgs, port_name, timeout):
    """Sends them, each once the one before is answered: the last answer's number"""
    port, last = link(port_name), 0
    for m in msgs:
        last = ask(port, m, timeout)
    return last


def unpack(data):
    out = bytearray()
    for i in range(0, len(data), 8):
        high, group = data[i], data[i + 1:i + 8]
        out.extend(b | (((high >> k) & 1) << 7) for k, b in enumerate(group))
    return bytes(out)


def get(port, timeout, what=PERFORMANCE, more=()):
    """A text of the Pi's (GET, then READ each piece): the performance's, or
    another what"""
    def piece(msg):
        d = ask(port, msg, timeout)
        if d is None:
            sys.exit("MiniDexed: ok, but nothing came")
        return d

    head = piece(HEADER + [GET, what] + list(more) + [0xF7])
    size = sum(b << (7 * i) for i, b in enumerate(head[0:3]))
    hash_ = sum(b << (7 * i) for i, b in enumerate(head[3:8])) & 0xFFFFFFFF
    text = bytearray()
    seq = 0
    while len(text) < size:
        text += unpack(piece(HEADER + [READ] + num(seq, 2) + [0xF7])[2:])
        seq += 1
    if len(text) != size or fnv1a(text) != hash_:
        sys.exit("it arrived damaged (try again)")
    return bytes(text)


# ---- values by name (ASK: src/lua/remote.lua)

numbers = int(time.time() * 100)	# requests made: each has a number, which its answer has


def request(port, what):
    """Sends a request: its number"""
    global numbers
    numbers += 1
    port.send(HEADER + [ASK] + num(numbers & 0x3FFF, 2) + list(json.dumps(what).encode("ascii")) + [0xF7])
    return numbers & 0x3FFF


def answer(port, timeout):
    """The next answer to a request: (its number, the answer), or None"""
    d = wait(port, time.time() + timeout, ASK)
    if d is None:
        return None
    if d[4] == REPLY:
        sys.exit("MiniDexed: %s" % status_text(d[6]))
    return d[6] | d[7] << 7, json.loads(bytes(d[8:-1]))


def asked(port, what, timeout):
    """A request's answer. One that is lost is asked for again, once"""
    for _ in range(2):
        n, deadline = request(port, what), time.time() + timeout
        while True:
            a = answer(port, deadline - time.time())
            if a is None:
                break
            if a[0] == n:
                if "error" in a[1]:
                    sys.exit("MiniDexed: %s" % a[1]["error"])
                return a[1]
    sys.exit("no answer from MiniDexed")


def value_of(text):
    """A value as it is typed: true, 90, 0.5, else a word"""
    try:
        v = json.loads(text)
    except ValueError:
        return text
    return v if isinstance(v, (bool, int, float, str)) else text


def show(got):
    """The values of an answer, a line each: whether there was no error"""
    texts = got.get("texts", {})
    for name, v in got.get("values", {}).items():
        v = v if isinstance(v, str) else json.dumps(v)
        text = texts.get(name)
        print("%s = %s%s" % (name, v, "" if text in (None, v) else "  (%s)" % text), flush=True)
    for name, why in got.get("errors", {}).items():
        print("%s: %s" % (name, why), file=sys.stderr)
    return not got.get("errors")


def show_list(d):
    core = d["core"]
    print("%s (%s), %d TGs, %s" % (core.get("label") or core["name"], core["name"], d["tgs"], d.get("build", "")))
    for g in d["groups"]:
        print("\n%s: %s" % (g["of"], g["label"]))
        prefix = g["prefix"].replace("{tg}", "1").replace("{n}", "1-%d" % g.get("count", 1))
        for r in g["rows"]:
            kind = r["kind"]
            what = ", ".join(str(c) for c in r["choices"]) if "choices" in r else \
                "%s to %s%s" % (r["min"], r["max"], " " + r["unit"] if "unit" in r else "") if "min" in r else kind
            print("  %-34s %-20s %s" % (prefix + r["path"], r.get("label", ""), what))


def watch(port, names, timeout, seconds):
    ends = time.time() + seconds if seconds else None
    what = {"watch": names or [""], "text": True, "seconds": 10}
    asked(port, what, timeout)
    renew = time.time() + 4
    try:
        while not ends or time.time() < ends:
            if time.time() > renew:
                request(port, what)
                renew = time.time() + 4
            a = answer(port, 0.2)
            if a and "watching" not in a[1]:
                show(a[1])
    except KeyboardInterrupt:
        pass
    request(port, {"watch": []})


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
    ls = sub.add_parser("list")
    ls.add_argument("-o", "--output")
    bk = sub.add_parser("bank")
    bk.add_argument("n", nargs="?", type=int, default=1)
    vp = sub.add_parser("value")
    vp.add_argument("names", nargs="+")
    sp = sub.add_parser("set")
    sp.add_argument("values", nargs="+")
    wp = sub.add_parser("watch")
    wp.add_argument("names", nargs="*")
    wp.add_argument("--seconds", type=float)
    for p in (ls, bk, vp, sp, wp):
        p.add_argument("--port", required=True)
        p.add_argument("--timeout", type=float, default=2.0)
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

    if a.cmd in ("list", "bank", "value", "set", "watch"):
        port = link(a.port)
        if a.cmd == "list":
            text = get(port, a.timeout, DESCRIPTION)
            if a.output:
                with open(a.output, "wb") as f:
                    f.write(text)
                print("%s: %d bytes" % (a.output, len(text)))
            else:
                show_list(json.loads(text))
        elif a.cmd == "bank":
            d = json.loads(get(port, a.timeout, BANK, num(a.n, 3)))
            for i, name in enumerate(d["voices"]):
                print("%3d  %s" % (i + 1, name))
            print("Banks: %s" % ", ".join("%s%d %s" % ("*" if n == a.n else "", n, name) for n, name in d["banks"]))
        elif a.cmd == "watch":
            watch(port, a.names, a.timeout, a.seconds)
        else:
            list_ = a.names if a.cmd == "value" else a.values
            step = 1 if a.cmd == "value" else 2
            if len(list_) % step:
                sys.exit("set: each name and its value")
            ok = True
            for i in range(0, len(list_), step * MOST_NAMES):
                part = list_[i:i + step * MOST_NAMES]
                if step == 2:
                    part = [value_of(x) if k % 2 else x for k, x in enumerate(part)]
                ok = show(asked(port, {"get" if step == 1 else "set": part}, a.timeout)) and ok
            sys.exit(0 if ok else 1)
        return

    if a.cmd == "get":
        text = get(link(a.port), a.timeout)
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
        with open(a.file, "rb") as f:
            source = f.read()
        name = a.name
        try:
            d = json.loads(source)
            if name and d.get("name") != name:		# (the Pi goes by the one in the file)
                d["name"] = name
                source = json.dumps(d).encode()
            name = d.get("name")
        except (ValueError, AttributeError):
            pass
        msgs = load_messages(source, name or stem(a.file), a.store, perf=True)
    elif a.cmd == "unload":
        msgs = unload_messages(a.name, a.delete)
    elif a.cmd == "reset":
        msgs = [HEADER + [RESET, 1 if a.safe else 0, 0xF7]]
    else:
        msgs = [HEADER + ([REBOOT_MODE, MODES.index(a.mode)] if a.mode else [REBOOT]) + [0xF7]]

    if a.port and a.cmd in ("reset", "reboot"):
        link(a.port).send(msgs[0])	# (no answer comes back)
    elif a.port:
        at = send(msgs, a.port, a.timeout)
        if a.cmd == "perf" and a.store and at:		# (scripts.lua: where it is saved)
            print("saved as number %d of bank %d" % (at % 128 + 1, at // 128 + 1))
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
