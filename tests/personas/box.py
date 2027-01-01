#!/usr/bin/env python3
"""The box, as a sock puppet has it (run.py makes a folder with a card and a "box" command that calls this): the
simulated Pi (tests/hostkernel/sim.sh) kept running between commands, with what a person can do to it and no more.

  ./box on                 the power on; then what the display shows
  ./box off                the power cut, as a plug pulled
  ./box do KEY...          the panel, in order: right[:N] left[:N] (the menu knob, N clicks), press, double, hold, lock
                           (its switch: a click, two, a long press, three seconds), pressright[:N] pressleft[:N]
                           (turned while pressed), up[:N] down[:N] (the second knob), press2 and hold2 (its switch: a click, a long press),
                           wait:SECONDS, note:NOTE[:SECONDS] (C4, F#3 or a number), and what a keyboard sends:
                           cc:NUMBER:VALUE, program:NUMBER, pedal:down, pedal:up, bend:-100..100, on channel 1, or
                           what channel:N says for those after it.
                           the game pad's: pad:a[:N] (a b x y up down left right lb rb lt rt l3 r3 back start guide,
                           N times), pad:+y and pad:-y (the game pad's Y held, and let go), pad:left_x=0.5 (its sticks and triggers:
                           left_x left_y right_x right_y from -1 to 1, right and up +; lt rt from 0 to 1)
                           It ends with how loud it was meanwhile
  ./box pad on | off       the game pad plugged in, or pulled out (it stays as it is through a power cut)
  ./box look               the display as it is now
  ./box hear [SECONDS]     how loud it has been in the last SECONDS (2): never how it sounds
  ./box say "COMMAND"      the console, and its answer                    (if the persona uses the console)
  ./box live FILE.lua      a script sent over the network, as tools/live.py does (if the persona uses the network)
  ./box editor COMMAND     the patch editor's page in the browser of your computer, which the box is joined to by a MIDI interface with
                           both cables: ./box editor alone says the commands (if the persona has the patch editor)
  ./box files [PATH [all]] a folder of the card (and those in it)         (if the persona opens the card's files)
  ./box get PATH / put FILE PATH    a file off the card, or onto it, with the power off

What it cannot do: the HDMI screen, USB but for the game pad, ears. The folder's box.json: repo, port, ways ("console",
"files", "network", "gamepad", "editor"). The browser (patch_editor/tests/hands.mjs) stays as it is through a power cut; ./box editor quit
ends it. All that is asked and answered goes to log.txt, which the puppet's own word is held against.

By hand, or from a script: tests/personas/box.py -i FOLDER [PORT]: the box and all the ways, in FOLDER (kept, with its card; made if it is not
there), switched on; then a command a line, without ./box ("do right press", "editor open", "?" for them all), until "quit" or the end.
"""
import array, json, math, os, re, shlex, signal, socket, subprocess, sys, time

HERE = os.getcwd()
WAYS = ["console", "files", "network", "gamepad", "editor"]
NOTES = {n: i for i, n in enumerate("C C# D D# E F F# G G# A A# B".split())}
KEYS = {"right": "\x1b[C", "left": "\x1b[D", "up": "\x1b[A", "down": "\x1b[B", "press": "\n", "hold": "\x7f",
        "double": "\t", "press2": " ", "hold2": "p", "lock": "\x0b", "pressright": "\x1b[1;2C", "pressleft": "\x1b[1;2D"}
Frame = re.compile(r"┌─+┐[^\n]*\n(?:│[^\n]*\n)+└─+┘")


def path(name):
    return os.path.join(HERE, name)


def stop(why):
    sys.exit("box: " + why)


def pid():
    """The simulator's process group, or None if the power is off."""
    try:
        n = int(open(path("pid")).read())
        os.killpg(n, 0)
        # (this box's, not another program that has the number since)
        if os.fsencode(HERE) not in open("/proc/%d/cmdline" % n, "rb").read():
            return None
        # (a zombie of a killed one is off)
        return None if open("/proc/%d/stat" % n).read().split(")")[1].split()[0] == "Z" else n
    except (OSError, ValueError):
        return None


def output():
    try:
        return open(path("out.txt"), encoding="utf-8", errors="replace").read()
    except FileNotFoundError:
        return ""


def send(text):
    """TEXT to the simulator's terminal."""
    fd = os.open(path("in"), os.O_WRONLY | os.O_NONBLOCK)
    os.write(fd, text.encode())
    os.close(fd)


def need_power():
    if not pid():
        stop("the power is off (./box on)")


def look():
    need_power()
    frames = Frame.findall(output())
    return frames[-1] if frames else "(the display is dark)"


def pictures(before=0):
    """Those the display went through since it had shown BEFORE of them: the last few, each once."""
    frames = Frame.findall(output())[before:]
    seen = [f for i, f in enumerate(frames) if i == 0 or f != frames[i - 1]]
    more = "(%d pictures before these went by)\n" % (len(seen) - 6) if len(seen) > 6 else ""
    return more + "\n".join(seen[-6:])


def on(config):
    if pid():
        stop("it is on")
    for f in ("in", "sound.wav"):
        if os.path.exists(path(f)):
            os.remove(path(f))
    os.mkfifo(path("in"))
    stdin = os.open(path("in"), os.O_RDWR)  # (both ends: it never ends)
    env = dict(os.environ, SIM_DIR=path("sim"), HOST_PORTS=str(config["port"]),
               HOST_PAD="1" if os.path.exists(path("pad")) else "")
    with open(path("out.txt"), "wb") as out:
        p = subprocess.Popen([config["repo"] + "/tests/hostkernel/sim.sh", "-w", path("sound.wav")], stdin=stdin,
                             stdout=out, stderr=out, start_new_session=True, env=env)
    open(path("pid"), "w").write(str(p.pid))
    end = time.time() + 120
    while "Lua main started" not in output():
        if p.poll() is not None or time.time() > end:
            stop("it does not start:\n" + output()[-1000:])
        time.sleep(0.2)
    time.sleep(3)
    return pictures() or look()  # (all: a message of the start may have gone by now)


def off():
    n = pid()
    if n:
        os.killpg(n, signal.SIGKILL)
        while pid():
            time.sleep(0.05)
    return "The power is off."


def number(text, low, high):
    if not re.fullmatch(r"-?\d+", text) or not low <= int(text) <= high:
        stop('"%s": a number from %d to %d' % (text, low, high))
    return int(text)


def seconds(text, high):
    if not re.fullmatch(r"\d+(\.\d+)?", text) or float(text) > high:
        stop('"%s": seconds, from 0 to %d' % (text, high))
    return float(text)


def note(name):
    m = re.fullmatch(r"([A-G]#?)(-?\d)", name.upper())
    return number(str(NOTES[m[1]] + 12 * (int(m[2]) + 1)) if m else name, 0, 127)


def pad(words):
    """The simulator's pad command (tests/hostkernel/usbpad.cpp), and its word if it refuses."""
    start = len(output())
    send("pad %s\n" % words)
    time.sleep(0.15)
    refused = re.search(r"lua: pad: (.*)", output()[start:])
    if refused:
        stop(refused[1])


def plug(on):
    """The game pad in, or out: the file "pad" is there while it is in."""
    if on:
        open(path("pad"), "w").close()
    elif os.path.exists(path("pad")):
        os.remove(path("pad"))
    if pid():
        pad("on" if on else "off")
    return "The game pad is %s." % ("plugged in" if on else "out")


def midi(*message):
    send("midi %02x %02x %02x\n" % message)


def do(steps, ways):
    """The panel's keys, the game pad, and MIDI (as the console's midi command: the panel's own keys play one octave)."""
    need_power()
    before, began = len(Frame.findall(output())), os.path.getsize(path("sound.wav"))
    ch = 0
    for step in steps:
        what, *rest = step.split(":")
        if what in KEYS and len(rest) < 2:
            for _ in range(number(rest[0], 1, 200) if rest else 1):
                send("\x14" + KEYS[what] + "\x14")
                time.sleep(3.2 if what == "lock" else 1.1 if what in ("hold", "hold2") else 0.4 if what in ("press", "double", "press2") else 0.06)
        elif what == "pad" and "gamepad" in ways and rest and re.fullmatch(r"[+-]?[a-z][a-z0-9_]*(=-?[0-9.]+)?", rest[0]) and len(rest) < 3:
            if rest[0] in ("on", "off"):
                stop("./box pad %s" % rest[0])
            for _ in range(number(rest[1], 1, 200) if len(rest) > 1 else 1):
                pad(rest[0])
        elif what == "wait" and len(rest) == 1:
            time.sleep(seconds(rest[0], 300))
        elif what == "channel" and len(rest) == 1:
            ch = number(rest[0], 1, 16) - 1
        elif what == "note" and rest:
            n, length = note(rest[0]), seconds(rest[1], 300) if len(rest) > 1 else 0.5  # (looked at before it sounds)
            midi(0x90 | ch, n, 100)
            time.sleep(length)
            midi(0x80 | ch, n, 64)
        elif what == "cc" and len(rest) == 2:
            midi(0xB0 | ch, number(rest[0], 0, 127), number(rest[1], 0, 127))
        elif what == "program" and len(rest) == 1:
            send("midi %02x %02x\n" % (0xC0 | ch, number(rest[0], 0, 127)))
        elif what == "pedal" and rest in (["down"], ["up"]):
            midi(0xB0 | ch, 64, 127 if rest[0] == "down" else 0)
        elif what == "bend" and len(rest) == 1:
            v = min(16383, 8192 + number(rest[0], -100, 100) * 8192 // 100)
            midi(0xE0 | ch, v & 127, v >> 7)
        else:
            stop('what is "%s"? (./box says what there is)' % step)
        time.sleep(0.1)
    time.sleep(0.3)
    # (each picture that the display went through, in order: the last few, as an eye would have them)
    return (pictures(before) or "(the display did not change)\n" + look()) + "\nMeanwhile: " + hear(began=began)


def hear(last=2, began=None):
    """How loud: the LAST seconds, or since the file had BEGAN bytes."""
    need_power()
    time.sleep(0.1)
    size = max(0, os.path.getsize(path("sound.wav")) - 44)
    want = min(size, size + 44 - began if began else int(last * 48000 * 4)) // 4 * 4
    with open(path("sound.wav"), "rb") as f:
        f.seek(44 + size // 4 * 4 - want)
        data = f.read(want)
    samples = array.array("h", data[: len(data) // 4 * 4])
    peak = max(map(abs, samples), default=0)
    if peak < 4:
        return "Silence."
    return "Sound: at its loudest %.0f dB below full scale." % (-20 * math.log10(min(1, peak / 32768)))


def live(config, name):
    """A script as the persona's own computer sends it."""
    need_power()
    try:
        r = subprocess.run([sys.executable, config["repo"] + "/tools/live.py", "--ip", "127.0.0.1", "--port", str(config["port"] + 21),
                            "--telnet-port", str(config["port"] + 23), name], capture_output=True, text=True, timeout=30)
    except subprocess.TimeoutExpired:
        return "(no answer in 30 seconds)"
    return (r.stdout + r.stderr).strip()


def editor(config, words):
    """A command to the hands on the patch editor's page (patch_editor/tests/hands.mjs), which the first "open" starts."""
    hands = config["repo"] + "/patch_editor/tests/hands.mjs"
    if not words:
        return re.search(r"Verbs = `([^`]*)`", open(hands, encoding="utf-8").read())[1]
    s = socket.socket(socket.AF_UNIX)
    s.settimeout(120)
    os.chdir(HERE)  # (a socket's path is short)
    try:
        s.connect("editor.sock")
    except OSError:
        if words[0] != "open":
            return "The browser is closed." if words[0] == "quit" else stop("the page is not open (./box editor open)")
        with open("editor.txt", "wb") as out:
            p = subprocess.Popen(["node", hands, HERE, str(config["port"] + 1)], stdin=subprocess.DEVNULL, stdout=out, stderr=out, start_new_session=True)
        for end in range(300):
            try:
                s.connect("editor.sock")
                break
            except OSError:
                if p.poll() is not None or end == 299:
                    stop("the browser does not start: " + open("editor.txt").read()[-1000:])
                time.sleep(0.1)
    s.sendall(json.dumps(words).encode() + b"\n")
    got = json.loads(b"".join(iter(lambda: s.recv(65536), b"")) or b'{"said": "the browser ended"}')
    if got.get("errors"):  # (no person sees them: whoever reads the log does)
        with open("log.txt", "a") as log:
            log.write("(the page's errors: %s)\n" % "; ".join(got["errors"]))
    return got.get("said", "The browser is closed.")


def say(command):
    need_power()
    start = len(output())
    send(command.replace("\n", " ").replace("\x14", "") + "\n")
    time.sleep(1.5)
    return Frame.sub("", output()[start:]).strip() or "(no answer)"


def card(*command):
    if pid():
        stop("the card is in the box: ./box off first")
    offset = int.from_bytes(open(path("sim/sd.img"), "rb").read(512)[454:458], "little") * 512
    r = subprocess.run([command[0], "-i", "%s@@%d" % (path("sim/sd.img"), offset), *command[1:]], capture_output=True,
                       text=True, env=dict(os.environ, MTOOLS_SKIP_CHECK="1"))
    return (r.stdout + r.stderr).strip() or "done"


def mine(name):
    """A file of the puppet's folder, and of no other."""
    p = os.path.realpath(path(name))
    if os.path.dirname(p) != os.path.realpath(HERE):
        stop("a file in this folder, with no path")
    return p


def main(a):
    config = json.load(open(path("box.json")))
    ways = config["ways"]
    verb, args = (a[0], a[1:]) if a else ("", [])
    if verb == "on" and not args:
        return on(config)
    if verb == "off" and not args:
        return off()
    if verb == "do" and args:
        return do(args, ways)
    if verb == "pad" and args in (["on"], ["off"]) and "gamepad" in ways:
        return plug(args[0] == "on")
    if verb == "look" and not args:
        return look()
    if verb == "hear" and len(args) < 2:
        return hear(seconds(args[0], 600) if args else 2)
    if verb == "say" and args and "console" in ways:
        return say(" ".join(args))
    if verb == "live" and len(args) == 1 and "network" in ways:
        return live(config, mine(args[0]))
    if verb == "editor" and "editor" in ways:
        return editor(config, args)
    if "files" in ways:
        if verb == "files" and len(args) < 3 and args[1:] in ([], ["all"]):
            return card("mdir", *["-/"] * (len(args) - 1), "-b", "::/" + (args[0].strip("/") if args else ""))
        if verb == "get" and len(args) == 1:
            return card("mcopy", "-n", "-o", "::/" + args[0].strip("/"), mine(os.path.basename(args[0])))
        if verb == "put" and len(args) == 2:
            to = args[1].strip("/")
            for i, c in enumerate(to):  # (the folders on the way, as a computer's user makes them)
                if c == "/":
                    card("mmd", "-D", "s", "::/" + to[:i])
            return card("mcopy", "-o", mine(args[0]), "::/" + to)
    lines = __doc__.split("\n\n")[1]
    without = [mark for way, mark in (("console", "uses the console"), ("network", "uses the network"), ("files", "opens the card"),
                                      ("files", "./box get"), ("gamepad", "game pad"), ("gamepad", "left_x left_y"),
                                      ("editor", "patch editor"), ("editor", "both cables")) if way not in ways]
    return "\n".join(l for l in lines.splitlines() if not any(mark in l for mark in without))


def command(words):
    """One, its answer printed, and both in the log."""
    answer = None
    try:
        answer = main(words)
        print(answer, flush=True)
    except SystemExit as e:
        answer = str(e)
        raise
    finally:
        with open(path("log.txt"), "a") as log:
            log.write("%s $ box %s\n%s\n\n" % (time.strftime("%H:%M:%S"), " ".join(words), answer))


def by_hand(folder, port="20000"):
    global HERE
    os.makedirs(os.path.join(folder, "sim"), exist_ok=True)
    os.chdir(folder)
    HERE = os.getcwd()
    json.dump({"repo": os.path.realpath(__file__).rsplit("/", 3)[0], "port": int(port), "ways": WAYS}, open(path("box.json"), "w"))
    line = "on"
    try:
        while line and line.strip() != "quit":
            try:
                if line.strip():
                    command(shlex.split(line))
            except (SystemExit, ValueError) as e:  # (refused, or a quote not closed: said, and the next)
                print(e, flush=True)
            if sys.stdin.isatty():
                print("box> ", end="", flush=True)
            line = sys.stdin.readline()
    finally:
        editor({"repo": ""}, ["quit"])
        off()


if __name__ == "__main__":
    by_hand(*sys.argv[2:4]) if sys.argv[1:2] == ["-i"] and len(sys.argv) > 2 else command(sys.argv[1:])
