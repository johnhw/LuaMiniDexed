#!/usr/bin/env python3
"""docker/test-mdx.py: what mdx.py does that needs no Docker and no Pi (docker/README.md; the host test mdx runs it).

  the build clone   from a source with files changed, removed and added, then with none (--no-src): it is the commit's, at
                    the same commit and at another; what was built stays, but for what a file that has gone was built into;
                    and back to a source
  mdx test run --on pi   which Pi: --pi, else MINIDEXED_IP, else asked for, and only then
  parse_dns         names that point to themselves, on, round in a ring or out of the packet, labels and records cut
                    short, a name without an end, an address of a wrong length, random bytes: refused, at once; whole
                    ones are read, and a search among bad ones finds them

Exit status 0 if all is as it should be.
"""
import contextlib, importlib.util, io, os, random, shutil, signal, struct, subprocess, sys, tempfile, types

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("mdx", os.path.join(HERE, "mdx.py"))
mdx = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mdx)
failed = 0


def check(ok, what, more=""):
    global failed
    if not ok:
        failed += 1
        print("FAILED", what, more)


def git(cwd, *a):
    return subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@localhost", "-C", cwd, *a], check=True,
                          capture_output=True, text=True).stdout.strip()


def put(root, name, text):
    p = os.path.join(root, name)
    os.makedirs(os.path.dirname(p), exist_ok=True)
    with open(p, "w") as f:
        f.write(text)


def quietly(fn, *a, **k):
    """fn's result, or "died" """
    with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()) as err:
        try:
            return fn(*a, **k)
        except SystemExit:
            return "died: " + err.getvalue()


def test_clone(work):
    src, up = os.path.join(work, "src"), os.path.join(work, "up")
    os.makedirs(src)
    git(src, "init", "-q", "-b", "main")
    put(src, ".gitignore", "*.o\n*.d\n")
    put(src, "docker/mdx.py", "")
    put(src, "tools/submod.sh", "echo >> .git/submods\n")
    shutil.copy(os.path.join(REPO, "tools/sync-to-build-clone.sh"), os.path.join(src, "tools"))
    put(src, "src/lua/a.lua", "return 1\n")
    put(src, "src/kept.cpp", "kept\n")
    put(src, "src/gone.cpp", "gone\n")
    git(src, "add", "-A")
    git(src, "commit", "-q", "-m", "one")
    git(work, "clone", "-q", src, up)               # (the project's: the source's commits, not its edits)
    put(up, "src/lua/a.lua", "return 2\n")
    put(up, "src/later.cpp", "later\n")
    git(up, "rm", "-q", "src/gone.cpp")
    git(up, "add", "-A")
    git(up, "commit", "-q", "-m", "two")
    git(up, "branch", "old", "HEAD~1")

    mdx.WORK, mdx.CLONE = os.path.join(work, "work"), os.path.join(work, "work/MiniDexed")
    mdx.SETUP_LOG, mdx.REPO_URL = os.path.join(work, "setup.log"), up
    os.makedirs(mdx.WORK)
    clone = mdx.CLONE
    there = lambda n: os.path.exists(os.path.join(clone, n))

    def source():
        mdx.SRC = src
        put(src, "src/lua/a.lua", "return 'edited'\n")
        put(src, "src/added.h", "added\n")
        put(src, "src/lua/added.lua", "return {}\n")
        if os.path.exists(os.path.join(src, "src/kept.cpp")):
            os.remove(os.path.join(src, "src/kept.cpp"))
        r = quietly(mdx.setup, quiet=True)
        check(r is None and open(os.path.join(clone, "src/lua/a.lua")).read() == "return 'edited'\n" and there("src/added.h")
              and not there("src/kept.cpp"), "a source is synced as it is", r)
        # what was built
        put(clone, "src/other.o", "o"), put(clone, "src/other.d", "src/other.o: src/other.cpp src/unadded.h\n")
        put(clone, "src/user.o", "o"), put(clone, "src/user.d", "src/user.o: src/user.cpp \\\n src/added.h\n\nsrc/added.h:\n")

    def as_committed(ref, what):
        mdx.SRC, mdx.REF = os.path.join(work, "none"), ref
        r = quietly(mdx.setup, quiet=True)
        check(r is None, what + ": set up", r)
        check(git(clone, "rev-parse", "HEAD") == git(up, "rev-parse", ref), what + ": the commit")
        for n in git(up, "ls-tree", "-r", "--name-only", ref).split("\n"):
            check(there(n) and open(os.path.join(clone, n)).read() == git(up, "show", f"{ref}:{n}") + "\n"
                  or n == "docker/mdx.py" and there(n), what + ": as committed: " + n)
        check(git(clone, "status", "--porcelain") == "", what + ": nothing else", git(clone, "status", "--porcelain"))
        check(not there("src/added.h") and not there("src/lua/added.lua"), what + ": what the source added has gone")
        check(not there(".git/synced-files") and not there(".git/synced-from"), what + ": no source's any more")
        check(there("src/other.o") and there("src/other.d"), what + ": what was built stays")
        check(not there("src/user.o") and not there("src/user.d"), what + ": but for what a file that has gone is in")

    source()
    as_committed("old", "the same commit")
    n = len(open(os.path.join(clone, ".git/submods")).read())
    source()
    as_committed("old", "the same commit again")
    check(len(open(os.path.join(clone, ".git/submods")).read()) == n, "the submodules are not set up again for it")
    source()
    as_committed("main", "another commit")
    check(there("src/later.cpp") and not there("src/gone.cpp"), "another commit: its files")
    source()
    # (a listing that was lost: what it added is still nobody's)
    os.remove(os.path.join(clone, ".git/synced-files"))
    as_committed("old", "no listing")
    mdx.REPO_URL = os.path.join(work, "nowhere")
    r = quietly(mdx.setup, quiet=True)
    check(str(r).startswith("died"), "no such repository: said", r)


def test_target():
    asked, ran = [], []

    def resolve(target):
        asked.append(target)
        if target is None and "MINIDEXED_IP" not in os.environ:
            sys.exit("which Pi?")
        return "ip of " + (target or os.environ["MINIDEXED_IP"])
    mdx.resolve, mdx.report_dir, mdx.finish_report = resolve, lambda n: "/nowhere", lambda *a: None
    mdx.run = lambda cmd, env=None, **k: ran.append((env or {}).get("MINIDEXED_IP")) or 0
    for pi, ambient, want in (("a", None, "ip of a"), (None, "b", "ip of b"), ("a", "b", "ip of a"), (None, None, None)):
        what = f"--pi {pi}, MINIDEXED_IP {ambient}"
        asked.clear(), ran.clear()
        os.environ.pop("MINIDEXED_IP", None)
        if ambient:
            os.environ["MINIDEXED_IP"] = ambient
        r = quietly(mdx.cmd_test, types.SimpleNamespace(what="run", names=["smoke"], on="pi", pi=pi, san=False))
        check(asked == [pi], what + ": asked for once", asked)
        check(ran == ([want] if want else []) and (r == 0) == bool(want), what, (ran, r))
    os.environ.pop("MINIDEXED_IP", None)


def test_dns():
    head = lambda qd, an: struct.pack(">HHHHHH", 0, 0x8400, qd, an, 0, 0)
    label = lambda *p: b"".join(bytes([len(x)]) + x for x in p)
    record = lambda n, t, rd, ln=None: n + struct.pack(">HHIH", t, 1, 120, len(rd) if ln is None else ln) + rd
    to = lambda i: struct.pack(">H", 0xC000 | i)

    def slow(*a):
        raise TimeoutError
    signal.signal(signal.SIGALRM, slow)

    def refused(d, what):
        signal.setitimer(signal.ITIMER_REAL, 2)
        try:
            r = mdx.parse_dns(d)
        except (IndexError, struct.error, ValueError):
            r = None
        except TimeoutError:
            r = "it does not end"
        signal.setitimer(signal.ITIMER_REAL, 0)
        check(r is None, what + ": refused", r)
    a = b"\x7f\0\0\1"
    refused(head(0, 1) + record(to(12), 1, a), "a name that points to itself")
    refused(head(0, 1) + record(label(b"a") + to(12), 1, a), "a name with a label that points to its start")
    refused(head(0, 1) + record(to(14) + to(12), 1, a), "a ring of two")
    refused(head(0, 1) + record(to(14) + to(16) + to(12), 1, a), "a ring of three")
    refused(head(0, 1) + record(to(0x3FFF), 1, a), "a name out of the packet")
    refused(head(0, 1) + b"\xc0", "a pointer cut short")
    refused(head(0, 1) + b"\x05ab", "a label cut short")
    refused(head(0, 1) + label(b"ab"), "a name with no end")
    refused(head(0, 1) + b"\x40ab\0" + bytes(80), "a label of no kind there is")
    refused(head(0, 1) + record(label(*[b"x" * 60] * 5) + b"\0", 1, a), "a name of over 255 bytes")
    refused(head(0, 1) + record(label(b"a") + b"\0", 1, a, 9), "a record cut short")
    refused(head(0, 1) + label(b"a") + b"\0\0\1", "a record's head cut short")
    refused(head(0, 1) + record(label(b"a") + b"\0", 12, label(b"abc") + b"\0", 2), "a value longer than its record")
    refused(head(0, 2) + record(label(b"a") + b"\0", 1, a), "a record that is not there")

    for n in 0, 3, 5:
        refused(head(0, 1) + record(label(b"a") + b"\0", 1, bytes(n)), f"an address of {n} bytes")

    host = label(b"MiniDexed", b"local") + b"\0"
    d = head(1, 3) + host + struct.pack(">HH", 1, 1)
    d += record(to(12), 1, a)
    inst = len(d)
    d += record(label(b"MiniDexed", b"_ftp", b"_tcp") + to(22), 16, b"\x0dapp=MiniDexed")
    d += record(to(inst), 33, struct.pack(">HHH", 0, 0, 21) + to(12))
    signal.setitimer(signal.ITIMER_REAL, 2)
    r = mdx.parse_dns(d)
    signal.setitimer(signal.ITIMER_REAL, 0)
    check(r == [("MiniDexed.local", 1, "127.0.0.1"), ("MiniDexed._ftp._tcp.local", 16, b"\x0dapp=MiniDexed"),
                ("MiniDexed._ftp._tcp.local", 33, (21, "MiniDexed.local"))], "a whole message, its names shortened", r)
    rnd = random.Random(1)
    signal.setitimer(signal.ITIMER_REAL, 60)
    for i in range(20000):                  # (one of the exceptions that the caller takes, or records)
        x = bytearray(d)
        for _ in range(rnd.randint(1, 6)):
            x[rnd.randrange(len(x))] = rnd.choice((0xC0, 12, inst, rnd.randrange(256)))
        try:
            mdx.parse_dns(bytes(x[:rnd.randint(0, len(x))]))
        except (IndexError, struct.error, ValueError):
            pass
    signal.setitimer(signal.ITIMER_REAL, 0)

    # one such packet, then a good one: the search goes on
    class Socket:
        def __init__(self, packets):
            self.packets = list(packets)
        def recvfrom(self, n):
            if not self.packets:
                raise mdx.socket.timeout
            return self.packets.pop(0), ("192.0.2.1", 5353)
        def __getattr__(self, n):
            return lambda *a: None

    def hearing(packets, fn, *a):
        real, mdx.socket.socket = mdx.socket.socket, lambda *a: Socket(packets)
        try:
            return quietly(fn, *a)
        finally:
            mdx.socket.socket = real
    heard = hearing([head(0, 1) + record(to(12), 1, a), b"", d], mdx.mdns_query, [], 0.2)
    check(len(heard) == 3, "a bad packet does not end the search", heard)

    # an address of a wrong length is nobody's, before a good one, after it and alone
    bad = [head(0, 1) + record(host, 1, bytes(n)) for n in (0, 3, 5)]
    for what, packets, want in (("before", bad + [d], "127.0.0.1"), ("after", [d] + bad, "127.0.0.1"), ("alone", bad, None)):
        r = hearing(packets, mdx.find_pis, 0.2)
        check(r == ({want: "MiniDexed.local"} if want else {}), f"bad addresses {what}: the Pis found", r)
        find, mdx.find_pis = mdx.find_pis, lambda: find(0.2)
        r = hearing(packets, mdx.resolve, "auto")
        mdx.find_pis = find
        check(r == want or not want and str(r).startswith("died"), f"bad addresses {what}: auto", r)
        dns, mdx.socket.gethostbyname = mdx.socket.gethostbyname, lambda n: "192.0.2.9"
        query, mdx.mdns_query = mdx.mdns_query, lambda q, wait, until: query(q, 0.2, until)
        r = hearing(packets, mdx.resolve, "MiniDexed.local")
        mdx.socket.gethostbyname, mdx.mdns_query = dns, query
        check(r == (want or "192.0.2.9"), f"bad addresses {what}: by name, else DNS", r)


with tempfile.TemporaryDirectory() as work:
    test_clone(work)
test_dns()
test_target()
print("test-mdx:", f"{failed} FAILED" if failed else "ok")
sys.exit(failed != 0)
