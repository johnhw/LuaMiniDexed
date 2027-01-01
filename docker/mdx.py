#!/usr/bin/env python3
"""mdx: MiniDexed's build, test and Pi tools, in the Docker image (docker/README.md).

  mdx help                                 this
  mdx setup                                the build clone, up to date with the source (every command does it first)
  mdx check [light|medium|full|release]    what the image lacks for that (tools/check-setup.sh)
  mdx shell                                a shell in the build clone

Building:
  mdx kernel [--pi 1..5|all] [--cores "dexed pad"]      kernels, into /out/kernels/
  mdx card   [--pi 1..5|all] [--cores ...] [--size 7G] [--board B] [--wifi FILE]
                                           an SD card image, into /out/ (--dev: tools/make-hw-sd.sh's Pi 4 debug card)
  mdx release [--version V] [--test]       every release artifact (tools/package-release.sh), into /out/release/

Testing (each with a report in /out/reports/):
  mdx test light|medium|full|endurance [--pi TARGET]    a tranche (tests/test.sh); medium and after use the Pi if given
  mdx test run NAME... [--on host|qemu|pi] [--san] [--pi TARGET]
                                           tests by name: on the host kernel (default), in QEMU, or on a Pi
  mdx test list                            the tranches' rows, and the tests by name

A Pi (TARGET: an address, a name such as MiniDexed or MiniDexed.local, or "auto": the one on the network):
  mdx find                                 the Pis on this network (mDNS)
  mdx update TARGET [--pi N] [--cores ...] [--kernel FILE] [--no-try]
                                           its kernel built if need be, and put on (tools/deploy.py; Pi 4 and 5: on trial first)
  mdx diagnose TARGET                      how it is: the network, its console, faults, and its wiring (pinsafe)
  mdx console TARGET                       its Lua console, to type at (telnet)

The patch editor:
  mdx editor [--committed]                 its engine built from this source (Emscripten: fetched the first time),
                                           and the site, in OUT/editor/: site/ to serve, and the editor and its live
                                           page in one file each, to open from the disk (tools/editor-single.py)

No Pi:
  mdx sim [host|qemu] [--card IMG] [--board B] [--wav F] [--new] [--lan] [--cores ...]
                                           a Pi to use with no Pi: the host kernel (default) boots a card as the
                                           release's, on its knobs and LCD, drawn here (Ctrl-T: the knobs' keys);
                                           on the network: telnet 10023, FTP 10021, here only (--lan: as a Pi);
                                           or QEMU (slow, the console only). Sound only to --wav.
                                           "help" lists the commands; "quit" ends it

Environment: MDX_SRC (/src, read-only) is the source; with none, MDX_REPO at MDX_REF is cloned. MDX_WORK (/work)
keeps the build clone and the downloads; MDX_OUT (/out) gets what is made. MINIDEXED_IP: the default TARGET;
MDX_FTP_PORT and MDX_TELNET_PORT its ports if not 21 and 23.
"""
import argparse, datetime, glob, ipaddress, os, re, shlex, shutil, socket, struct, subprocess, sys, time

SRC = os.environ.get("MDX_SRC", "/src")
WORK = os.environ.get("MDX_WORK", "/work")
OUT = os.environ.get("MDX_OUT", "/out")
CLONE = os.path.join(WORK, "MiniDexed")
REPO_URL = os.environ.get("MDX_REPO", "https://github.com/johnhw/MiniDexed.git")
REF = os.environ.get("MDX_REF", "main")
# each model's kernel, as Circle names it (circle/Rules.mk: 64-bit from the Pi 3)
# A Pi's ports: other than 21 and 23 only for one behind a forward
FTP_PORT = int(os.environ.get("MDX_FTP_PORT") or 21)
TELNET_PORT = int(os.environ.get("MDX_TELNET_PORT") or 23)
SETUP_LOG = os.path.join(WORK, "setup.log")      # (the submodules' fetch: long, and only of use when it fails)
KERNEL = {1: "kernel.img", 2: "kernel7.img", 3: "kernel8.img", 4: "kernel8-rpi4.img", 5: "kernel_2712.img"}


OUT_HOST = os.environ.get("MDX_OUT_HOST")       # (/out as the host names it: docker/mdx says)


def say(*a):
    text = " ".join(str(x) for x in a)
    if OUT_HOST:
        text = re.sub(r"(?<![\w/])" + re.escape(OUT) + r"(?=/|\b)", OUT_HOST, text)
    print("mdx:", text, flush=True)


def die(*a, code=1):
    print("mdx:", *a, file=sys.stderr, flush=True)
    sys.exit(code)


def run(cmd, cwd=None, env=None, check=True, log=None, shown=None, quiet=False):
    """cmd (a list; a string goes to bash) in the build clone, its output shown (and added to log; quiet: only
    there); its status. shown: what is said it is"""
    e = dict(os.environ, **(env or {}))
    shown = shown or (cmd if isinstance(cmd, str) else " ".join(shlex.quote(c) for c in cmd))
    say("$", shown)
    if isinstance(cmd, str):
        cmd = ["bash", "-c", cmd]
    if log:
        with open(log, "ab") as f:
            p = subprocess.Popen(cmd, cwd=cwd or CLONE, env=e, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
            for line in p.stdout:
                f.write(line)
                if not quiet:
                    sys.stdout.buffer.write(line)
                    sys.stdout.flush()
            status = p.wait()
    else:
        status = subprocess.call(cmd, cwd=cwd or CLONE, env=e)
    if check and status != 0:
        die(f"failed (status {status}): {shown}" + (f" (log: {log})" if log else ""),
            code=status if 0 < status < 126 else 1)
    return status


def out(*parts):
    p = os.path.join(OUT, *parts)
    os.makedirs(p, exist_ok=True)
    return p


def give_back():
    """what is in /out belongs to whoever owns /out (the container runs as root)"""
    try:
        st = os.stat(OUT)
    except OSError:
        return
    if st.st_uid:
        for root, dirs, files in os.walk(OUT):
            for n in dirs + files:
                try:
                    os.lchown(os.path.join(root, n), st.st_uid, st.st_gid)
                except OSError:
                    pass


# ----------------------------------------------------------------- the build clone

def git(*a, cwd=None):
    return subprocess.run(["git", "-C", cwd or CLONE, *a], capture_output=True, text=True).stdout.strip()


def synced_files():
    """what the last sync from a source had (tools/sync-to-build-clone.sh)"""
    try:
        with open(os.path.join(CLONE, ".git/synced-files")) as f:
            return {n for n in f.read().split("\0") if n}
    except OSError:
        return set()


def to_commit(commit):
    """the build clone's files as the commit has them, whatever a source synced there before; what git ignores (what was
    built) stays, but for what was built from a file that has gone"""
    listed = lambda *a: {n for n in git("ls-files", "-z", *a).split("\0") if n}
    before = listed() | synced_files()
    run(["git", "checkout", "-q", "-f", "--detach", commit])
    for n in (before | listed("-o", "--exclude-standard")) - listed():
        p = os.path.join(CLONE, n)
        if os.path.isfile(p) or os.path.islink(p):
            os.remove(p)
        before.add(n)
    # (make's dependency files that name one would stop the build)
    gone = {os.path.basename(n) for n in before if not os.path.lexists(os.path.join(CLONE, n))}
    for root, _, names in os.walk(os.path.join(CLONE, "src")) if gone else ():
        for n in names:
            d = os.path.join(root, n)
            if n.endswith(".d") and os.path.isfile(d):
                with open(d, errors="replace") as f:
                    if gone.isdisjoint(os.path.basename(w.rstrip(":")) for w in f.read().split()):
                        continue
                for p in (d, d[:-2] + ".o"):
                    if os.path.exists(p):
                        os.remove(p)
    for n in ("synced-files", "synced-from"):       # (its version is its own: tools/buildinfo.py)
        if os.path.exists(os.path.join(CLONE, ".git", n)):
            os.remove(os.path.join(CLONE, ".git", n))
    # (the submodules are tools/submod.sh's)
    st = subprocess.run(["git", "-C", CLONE, "status", "--porcelain", "--ignore-submodules=all"], capture_output=True, text=True)
    if st.returncode or st.stdout.strip():
        die(f"the build clone could not be brought to {commit}:\n" + st.stdout + st.stderr)


def setup(quiet=False):
    """the build clone, at the source's commit with its uncommitted files (tools/sync-to-build-clone.sh), or at MDX_REF"""
    os.makedirs(os.environ.get("HOME", WORK), exist_ok=True)
    have_src = os.path.exists(os.path.join(SRC, ".git"))
    if not os.path.isdir(os.path.join(CLONE, ".git")):
        origin = SRC if have_src else REPO_URL
        say(f"the build clone, from {origin} (once: the submodules take some minutes)")
        run(["git", "clone", "-q", origin, CLONE], cwd=WORK)
        run(["bash", "tools/submod.sh"], env={"SUBMOD_DEPTH": "1"}, log=SETUP_LOG, quiet=True)
    if not have_src:
        # (each time: MDX_REF moves on, and the clone may have been made from a source before)
        if subprocess.run(["git", "-C", CLONE, "fetch", "-q", REPO_URL, REF]).returncode:
            die(f"{REPO_URL} at {REF} could not be fetched (the network? MDX_REPO, MDX_REF)")
        want = git("rev-parse", "FETCH_HEAD^{commit}")
        if git("rev-parse", "HEAD") == want:
            to_commit(want)             # (a source synced since may have left its files)
        else:
            if subprocess.run(["git", "-C", CLONE, "cat-file", "-e", "FETCH_HEAD:docker/mdx.py"], capture_output=True).returncode:
                die(f"{REF} is older than this image (no docker/ in it): its tools are not those mdx runs")
            say(f"the build clone to {REPO_URL} at {REF}")
            to_commit(want)
            run(["bash", "tools/submod.sh"], env={"SUBMOD_DEPTH": "1"}, log=SETUP_LOG, quiet=True)
        if not quiet:
            say(f"no source at {SRC}: {REPO_URL} at {REF}, {describe()}")
        return
    want = git("rev-parse", "HEAD", cwd=SRC)
    if not want:
        die(f"{SRC} is not a git work tree that can be read")
    if git("rev-parse", "HEAD") != want:
        say(f"the build clone to {want[:10]}, the source's commit")
        run(["git", "fetch", "-q", SRC, "HEAD"])
        run(["git", "checkout", "-q", "-f", "--detach", "FETCH_HEAD"])
        run(["bash", "tools/submod.sh"], env={"SUBMOD_DEPTH": "1"}, log=SETUP_LOG, quiet=True)
    # (piped: on a Windows drive the script has CRLF, which bash does not take)
    st = subprocess.run(f"tr -d '\\r' < tools/sync-to-build-clone.sh | bash -s -- {shlex.quote(CLONE)}",
                        shell=True, cwd=SRC, capture_output=True, text=True)
    if st.returncode:
        die("the source did not sync into the build clone:\n" + st.stdout + st.stderr)
    if not quiet:
        say("source synced:", (st.stdout.strip().splitlines() or ["nothing new"])[-1])


def describe():
    return git("describe", "--tags", "--dirty", "--always") or "unknown"


# ----------------------------------------------------------------- building

def models(pis, default=(4,)):
    if not pis:
        return list(default)
    m = []
    for p in pis:
        for n in str(p).replace(",", " ").split():
            if n == "all":
                m += [5, 4, 3, 2, 1]
            elif n.isdigit() and int(n) in KERNEL:
                m.append(int(n))
            else:
                die(f"--pi {n}: a model is 1 to 5, or all")
    return sorted(set(m), reverse=True)


def cores_env(cores):
    if not cores:
        return {}
    names = cores.replace(",", " ").split()
    have = sorted(os.path.basename(os.path.dirname(p)) for p in glob.glob(os.path.join(CLONE, "src/cores/*/core.mk")))
    bad = [n for n in names if n not in have]
    if bad:
        die(f"--cores: no such synth core: {' '.join(bad)} (there are: {' '.join(have)})")
    return {"SYNTH_CORE": " ".join(names)}


def build_kernels(ms, cores):
    """the kernels of models ms: {model: path}"""
    env = cores_env(cores)
    log = os.path.join(out("logs"), "build-kernels.log")
    say(f"kernels for Pi {' '.join(map(str, ms))}" + (f", cores {env['SYNTH_CORE']}" if env else "") + f" (log: {log})")
    open(log, "w").close()
    run(["bash", "tools/build-hw-all.sh", CLONE, " ".join(map(str, ms))], env=env, log=log)
    names = env.get("SYNTH_CORE", "dexed").split()
    got = {}
    for m in ms:
        name = KERNEL[m]
        if "dexed" not in names:            # (build-hw-all.sh: kernel*-FIRST.img, not to take the usual ones' place)
            name = name[:-4] + "-" + names[0] + ".img"
        p = os.path.join(CLONE, "sdcard", name)
        if not os.path.isfile(p):
            die(f"the build made no {name} (log: {log})")
        got[m] = p
    return got


def cmd_kernel(a):
    got = build_kernels(models(a.pi), a.cores)
    dest = out("kernels")
    for m, p in got.items():
        shutil.copy2(p, dest)
        say(f"Pi {m}: {os.path.join(dest, os.path.basename(p))}")


def cmd_card(a):
    hw = os.path.join(WORK, "hw-cache")
    os.makedirs(hw, exist_ok=True)
    if a.dev:
        if a.wifi:
            shutil.copy(a.wifi, os.path.join(hw, "wpa_supplicant.conf"))
        build_kernels([4], a.cores)
        run(["bash", "tools/make-hw-sd.sh", "-c", CLONE], env={"HW_CACHE": hw})
        dest = os.path.join(out(), f"MiniDexed-{describe()}-dev-rpi4.img")
        shutil.copy2(os.path.join(CLONE, "sdcard-rpi4.img"), dest)
        say("the Pi 4 debug card:", dest)
        return
    ms = models(a.pi, default=(5, 4, 3, 2, 1))
    got = build_kernels(ms, a.cores)
    stage = os.path.join(WORK, "card-stage")
    shutil.rmtree(stage, ignore_errors=True)
    run(["bash", "tools/stage-card.sh", "-b", a.board, CLONE, stage], env={"HW_CACHE": hw, "CMDLINE_EXTRA": ""})
    for m, p in got.items():
        shutil.copy2(p, os.path.join(stage, KERNEL[m]))    # (the name the firmware looks for)
    if a.wifi:
        shutil.copy(a.wifi, os.path.join(stage, "wpa_supplicant.conf"))
    tag = "-".join(f"pi{m}" for m in ms) + ("-" + "-".join(cores_env(a.cores)["SYNTH_CORE"].split()) if a.cores else "")
    img = os.path.join(out(), f"MiniDexed-{describe()}-{tag}.img")
    m = re.fullmatch(r"(\d+)([KMG]?)", a.size.upper())
    if not m:
        die(f"--size {a.size}: a size such as 7G or 512M")
    size = int(m.group(1)) * 1024 ** " KMG".index(m.group(2) or " ")
    # (32 KB clusters, as the release's, for recordings; but FAT32 needs 65525 clusters, and 2G at 32 KB has fewer:
    # newer mtools took it, older ones and other readers saw no files. tools/make-image.sh)
    clusters = ["-c", "32"] if size // (32 * 1024) > 66000 else []
    mk = subprocess.run(["bash", "tools/make-image.sh", "-p", *clusters, img, a.size], cwd=CLONE,
                        capture_output=True, text=True)
    if mk.returncode:
        die("tools/make-image.sh failed:\n" + mk.stdout + mk.stderr)
    mt = mk.stdout.strip().splitlines()[-1]
    run(["mcopy", "-s", "-i", mt, *[os.path.join(stage, f) for f in sorted(os.listdir(stage))], "::/"],
        env={"MTOOLS_SKIP_CHECK": "1"}, shown=f"mcopy -s -i {mt} {stage}/* ::/")
    say(f"the card: {img} ({a.size}, sparse): write it with Raspberry Pi Imager (\"Use custom\") or dd")
    if not a.wifi:
        say("its wpa_supplicant.conf is the template: fill it in on the card, or give --wifi FILE")


def cmd_editor(a):
    if not a.committed:
        # (Emscripten, the first time: tools/check-setup.sh fetches it into the work volume, $HOME/build/emsdk)
        if run(["bash", "tools/check-setup.sh", "--fetch", "release"], check=False, quiet=True):
            die("Emscripten did not come: tools/check-setup.sh release says what is missing")
        log = os.path.join(out("logs"), "editor.log")
        open(log, "w").close()
        run(["bash", "patch_editor/wasm/build.sh"], log=log)
        say("the engine: built from this source (patch_editor/wasm/built-from says from what)")
    else:
        say("the engine: as committed")
    dest = out("editor")
    shutil.rmtree(os.path.join(dest, "site"), ignore_errors=True)
    shutil.copytree(os.path.join(CLONE, "patch_editor/site"), os.path.join(dest, "site"))
    shutil.copy2(os.path.join(CLONE, "patch_editor/serve.py"), dest)
    run(["python3", "tools/editor-single.py", "patch_editor/site", dest], quiet=True)
    say(f"the editor: {dest}/minidexed-editor.html (one file: open it in Chrome or Edge), and {dest}/site "
        "(serve it: python3 serve.py there)")


def cmd_release(a):
    version = a.version or git("describe", "--tags", "--exact-match", "HEAD")
    args = ["bash", "tools/package-release.sh", "-c", CLONE, "-o", out("release")]
    if not version or a.test:
        version = version or git("describe", "--tags", "--abbrev=0") or "v0"
        args.append("-f")             # (a test package: the version gets the commit's hash)
    log = os.path.join(out("logs"), "release.log")
    open(log, "w").close()
    run(args + [version], log=log, env={"HW_CACHE": os.path.join(WORK, "hw-cache")})
    say("the release:", out("release"))


# ----------------------------------------------------------------- finding a Pi

def mdns_query(questions, wait=2.0, until=None):
    """multicast DNS (RFC 6762): asks (name, type) questions on the group, and listens to it for wait seconds (or
    until until(records) is true); the records heard, as (name, type, value, from). A MiniDexed (mdns.lua) answers
    only a question for its own name, and by multicast; its services it announces, every 15 s at most"""
    def qname(n):
        return b"".join(bytes([len(p)]) + p.encode() for p in n.rstrip(".").split(".")) + b"\0"
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM, socket.IPPROTO_UDP)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    if hasattr(socket, "SO_REUSEPORT"):
        s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEPORT, 1)
    try:
        s.bind(("", 5353))
        s.setsockopt(socket.IPPROTO_IP, socket.IP_ADD_MEMBERSHIP, socket.inet_aton("224.0.0.251") + socket.inet_aton("0.0.0.0"))
        s.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_TTL, 255)
        if questions:
            msg = struct.pack(">HHHHHH", 0, 0, len(questions), 0, 0, 0)
            for n, t in questions:
                msg += qname(n) + struct.pack(">HH", t, 1)
            s.sendto(msg, ("224.0.0.251", 5353))
    except OSError as e:
        die(f"mDNS cannot be used from here ({e}): is the container on the host's network (docker/mdx puts it there)?")
    s.settimeout(0.3)
    got, end = [], time.time() + wait
    while time.time() < end and not (until and until(got)):
        try:
            data, addr = s.recvfrom(9000)
        except socket.timeout:
            continue
        try:
            if data[2] & 0x80:                          # (answers only: questions are others', or ours looped back)
                got += [r + (addr[0],) for r in parse_dns(data)]
        except (IndexError, struct.error, ValueError):
            pass                                        # (not a whole answer: whoever sent it is not heard)
    s.close()
    return got


def parse_dns(d):
    """its records: (name, type, value). IndexError, struct.error or ValueError if it is not a whole message"""
    def name(i, most=None):
        parts, end, size, start = [], None, 0, i
        while d[i]:
            if d[i] >= 0xC0:
                end = end or i + 2
                i = ((d[i] & 0x3F) << 8) | d[i + 1]
                if i >= start:                          # (only back, each time further: so it ends)
                    raise ValueError("a name that points on, or to itself")
                start = i
                continue
            size += 1 + d[i]
            if d[i] > 63 or size > 254 or i + 1 + d[i] > len(d):
                raise ValueError("a name that is too long")
            parts.append(d[i + 1:i + 1 + d[i]].decode(errors="replace"))
            i += 1 + d[i]
        end = end or i + 1
        if end > (most or len(d)):
            raise ValueError("a name past its record's end")
        return ".".join(parts), end
    _, _, qd, an, ns, ar = struct.unpack(">HHHHHH", d[:12])
    i = 12
    for _ in range(qd):
        i = name(i)[1] + 4
    recs = []
    for _ in range(an + ns + ar):
        n, i = name(i)
        t, _, _, ln = struct.unpack(">HHIH", d[i:i + 10])
        i += 10
        if i + ln > len(d):
            raise ValueError("a record past the message's end")
        rd = d[i:i + ln]
        if t == 1 and ln != 4:
            raise ValueError("an address that is not one")
        v = (socket.inet_ntoa(rd) if t == 1 else name(i, i + ln)[0] if t == 12 else
             (struct.unpack(">H", rd[4:6])[0], name(i + 6, i + ln)[0]) if t == 33 else rd if t == 16 else None)
        recs.append((n, t, v))
        i += ln
    return recs


def find_pis(wait=16.0):
    """{address: name} of the MiniDexeds heard: their services' announcements (net.lua: the TXT app=MiniDexed, the
    service's SRV naming the host, the host's address), and the answer for the default name, MiniDexed.local"""
    recs = mdns_query([("MiniDexed.local", 1)], wait)
    low = lambda n: n.lower().rstrip(".")
    insts = {low(n): frm for n, t, v, frm in recs if t == 16 and b"app=MiniDexed" in v}
    hosts = {low(v[1]) for n, t, v, _ in recs if t == 33 and low(n) in insts}
    found = {}
    for n, t, v, _ in recs:
        if t == 1 and (low(n) in hosts or low(n).startswith("minidexed")):
            found[v] = n.rstrip(".")
    for inst, frm in insts.items():         # (a service whose host's address was not heard: where it came from)
        if not any(inst.startswith(low(h).split(".")[0] + ".") for h in found.values()):
            found.setdefault(frm, inst.split(".")[0])
    return found


def resolve(target):
    """an address for TARGET: an address; "auto"; a name (by mDNS for NAME.local or a bare NAME, else DNS)"""
    target = target or os.environ.get("MINIDEXED_IP")
    if not target:
        die("which Pi? an address, a name, or auto (or set MINIDEXED_IP)")
    try:
        return str(ipaddress.ip_address(target))
    except ValueError:
        pass
    if target == "auto":
        say("listening for MiniDexeds (up to 16 s)")
        found = find_pis()
        if len(found) == 1:
            ip, n = next(iter(found.items()))
            say(f"found {n} at {ip}")
            return ip
        if not found:
            die("no MiniDexed answered on this network (network.mdns on? the same network? mdx find)")
        die("more than one MiniDexed: name one: " + ", ".join(f"{n} ({ip})" for ip, n in found.items()))
    name = target if "." in target else target + ".local"
    if name.endswith(".local"):
        want = name.lower()
        for n, t, v, _ in mdns_query([(name, 1)], 3.0,
                                     until=lambda got: any(r[1] == 1 and r[0].lower() == want for r in got)):
            if t == 1 and n.lower().rstrip(".") == want:
                return v
    try:
        return socket.gethostbyname(target)
    except OSError:
        die(f"{target}: no answer by mDNS or DNS")


def cmd_find(a):
    found = find_pis(a.wait)
    if not found:
        say("none answered (network.mdns on, the same network? Docker Desktop's and WSL2's NAT may not pass multicast)")
        return 1
    for ip, n in sorted(found.items()):
        print(f"{ip:16} {n}")


# ----------------------------------------------------------------- a Pi

def console_port(ip):
    return os.environ.get("MINIDEXED_SERIAL") or f"tcp:{ip}:{TELNET_PORT}"


def deploy(ip, *args):
    """tools/deploy.py's command line for this Pi (its console too: deploy.py resets and reboots by it)"""
    return ["python3", "-B", "tools/deploy.py", "--ip", ip, "--port", str(FTP_PORT), *args]


DEPLOY_ENV = lambda ip: {"MINIDEXED_SERIAL": console_port(ip)}


def console(ip, lines, secs=3):
    p = subprocess.run(["python3", "-B", "tools/hwconsole.py", "-p", console_port(ip), "-w", "10", "send", "-t", str(secs)]
                       + lines, cwd=CLONE, capture_output=True, text=True)
    return p.returncode, p.stdout + p.stderr


def port_open(ip, port, secs=3):
    try:
        socket.create_connection((ip, port), secs).close()
        return True
    except OSError:
        return False


def cmd_update(a):
    ip = resolve(a.target)
    if not port_open(ip, FTP_PORT):
        die(f"{ip}: no FTP (network.ftp = true on its card? the network up? mdx diagnose {ip})")
    m = a.pi
    kernel = a.kernel or build_kernels([m], a.cores)[m]
    if os.path.basename(kernel) != KERNEL[m]:            # (it keeps its name on the card)
        named = os.path.join(WORK, KERNEL[m])
        shutil.copy2(kernel, named)
        kernel = named
    how = "try" if m in (4, 5) and not a.no_try else "kernel"    # (tryboot: the Pi 4's and 5's firmware)
    run(deploy(ip, how, kernel, *(["--any"] if a.kernel else [])), env=DEPLOY_ENV(ip))
    say(f"{ip}: done")


def cmd_console(a):
    ip = resolve(a.target)
    return run(["python3", "-B", "tools/hwconsole.py", "-p", console_port(ip), "term"], check=False)


def cmd_diagnose(a):
    ip = resolve(a.target)
    d = out("reports", "diagnose-" + datetime.datetime.now().strftime("%Y%m%d-%H%M%S"))
    rep = []

    def note(ok, what, more=""):
        line = f"{'ok  ' if ok else 'FAIL' if ok is False else '--  '} {what}" + (f": {more}" if more else "")
        print(line, flush=True)
        rep.append(line)
    note(True, "address", ip)
    ping = subprocess.run(["ping", "-c", "3", "-W", "1", ip], capture_output=True, text=True)
    loss = re.search(r"(\d+)% packet loss", ping.stdout)
    rtt = re.search(r"= [\d.]+/([\d.]+)/", ping.stdout)
    note(ping.returncode == 0, "it answers ping", (loss.group(0) if loss else "") + (f", {rtt.group(1)} ms" if rtt else ""))
    ftp, telnet = port_open(ip, FTP_PORT), port_open(ip, TELNET_PORT)
    note(ftp, "FTP (network.ftp)", "open" if ftp else "closed")
    note(telnet, "the console over telnet (network.telnet)", "open" if telnet else "closed")
    if telnet:
        for title, cmds in [
                ("the boot", ["boot"]), ("the state", ["stats"]), ("faults caught", ["faults"]),
                ("what went wrong lately", ["blackbox"]), ("the wiring (pinsafe)", ["pinsafe"]),
                ("the synths", ["synths"]),
                ("a note played", ["midi 90 3c 64", "wait 300", "midi 80 3c 00", "latency"])]:
            st, text = console(ip, cmds, 4)
            with open(os.path.join(d, re.sub(r"\W+", "-", title).strip("-") + ".txt"), "w") as f:
                f.write(text)
            bad = [l for l in text.splitlines() if re.search(r"\b(error|fault|failed|warning)\b", l, re.I)]
            note(bool(text.strip()) or False, title,
                 f"{len(text.splitlines())} lines" + (f", {len(bad)} with error, fault or warning in them" if bad else ""))
    else:
        note(None, "the console", "not reached: nothing more can be asked (network.telnet = true on the card)")
    if ftp:
        for f in ["WIRING-REPORT.txt", "minidexed.lua"]:
            st = subprocess.run(deploy(ip, "get", f, os.path.join(d, f)), cwd=CLONE, capture_output=True, text=True,
                                env=dict(os.environ, **DEPLOY_ENV(ip))).returncode
            note(True if st == 0 else None, f"SD:/{f}", "fetched" if st == 0 else "not on the card" if st == 3 else "not fetched")
        ls = subprocess.run(deploy(ip, "ls"), cwd=CLONE, capture_output=True, text=True, env=dict(os.environ, **DEPLOY_ENV(ip)))
        ks = [k for k in KERNEL.values() if re.search(r"\b" + re.escape(k) + r"\b", ls.stdout)]
        note(bool(ks) or None, "kernels on the card", ", ".join(ks))
    with open(os.path.join(d, "SUMMARY.txt"), "w") as f:
        f.write(f"mdx diagnose {ip}, {datetime.datetime.now():%Y-%m-%d %H:%M}\n\n" + "\n".join(rep) + "\n")
    say("the report:", d)
    return 1 if any(l.startswith("FAIL") for l in rep) else 0


# ----------------------------------------------------------------- testing

def report_dir(name):
    return out("reports", f"{name}-" + datetime.datetime.now().strftime("%Y%m%d-%H%M%S"))


def finish_report(d, title, status, log, extra=""):
    lines = open(log, errors="replace").read().splitlines()
    rows = [l for l in lines if re.search(r": (passed|FAILED|NOT TESTED|failed|timed out|skipped)|^test-|^\*\*\*|"
                                          r"\bPASS\b|\bFAIL", l)]
    with open(os.path.join(d, "SUMMARY.txt"), "w") as f:
        f.write(f"{title}\nsource: {describe()} ({git('rev-parse', 'HEAD')})\n{extra}\n")
        f.write(f"result: {'PASSED' if status == 0 else 'FAILED (status %d)' % status}\n\n")
        f.write("\n".join(rows[-300:]) + "\n")
    say(("PASSED" if status == 0 else "FAILED") + ": the report is", d, "(SUMMARY.txt, test.log and the logs)")


def keep_logs(d, logs, names):
    for n in names:
        for c in (os.path.join(logs, n), os.path.join(logs, n + ".txt"), os.path.join(logs, n + ".log")):
            if os.path.isdir(c):
                shutil.copytree(c, os.path.join(d, os.path.basename(c)), dirs_exist_ok=True)
            elif os.path.isfile(c):
                shutil.copy2(c, d)


def cmd_test(a):
    if a.what == "list":
        run(["bash", "tests/test.sh", "--list"], check=False)
        print()
        run(["bash", "tests/run-all.sh", "--list"], check=False)
        return 0
    env, extra = {}, ""
    if a.pi:
        env["MINIDEXED_IP"] = resolve(a.pi)
        extra = f"the Pi: {env['MINIDEXED_IP']}"
    if a.what != "run":
        if a.names:
            die(f"mdx test {a.what} takes no names (mdx test run NAME...)")
        d = report_dir(a.what)
        log = os.path.join(d, "test.log")
        st = run(["bash", "tests/test.sh", a.what], env=env, check=False, log=log)
        t = os.path.join(CLONE, "qemu/out/tranche")
        if os.path.isdir(t):
            shutil.copytree(t, os.path.join(d, "logs"), dirs_exist_ok=True)
        finish_report(d, f"mdx test {a.what}", st, log, extra)
        return st
    if not a.names:
        die("mdx test run NAME...: which tests? (mdx test list)")
    d = report_dir("run-" + a.on)
    log = os.path.join(d, "test.log")
    if a.on == "host":
        st = run(["bash", "tests/run-all.sh", "--host"] + (["--san"] if a.san else []) + a.names, check=False, log=log)
        keep_logs(d, os.path.join(CLONE, "tests/hostkernel/out/runs"), a.names)
    elif a.on == "qemu":
        run(["bash", "qemu/build.sh"], log=log)
        st = run(["bash", "tests/run-all.sh"] + a.names, check=False, log=log)
        keep_logs(d, os.path.join(CLONE, "qemu/out"), a.names)
    else:
        if "MINIDEXED_IP" not in env:       # (no --pi)
            env["MINIDEXED_IP"] = resolve(None)
        extra = f"the Pi: {env['MINIDEXED_IP']}"
        st = run(["bash", "tests/hw/run-hw.sh"] + a.names, check=False, log=log, env=env)
    finish_report(d, f"mdx test run {' '.join(a.names)} on {a.on}", st, log, extra)
    return st


# ----------------------------------------------------------------- a Pi with no Pi

def cmd_sim(a):
    env = dict(os.environ, SIM_DIR=os.path.join(WORK, "sim"), **cores_env(a.cores))
    opts = (["-a", "trace=4"] if a.lcd_trace else [])
    if a.kind == "host":
        cmd = (["bash", "tests/hostkernel/sim.sh"] + (["-n"] if a.new else []) + (["-b", a.board] if a.board else [])
               + (["-l"] if a.lan else []))
        if a.card:
            card = a.card if os.path.isfile(a.card) else os.path.join(out(), os.path.basename(a.card))
            if not os.path.isfile(card):
                die(f"--card {a.card}: not in the output folder (mdx card puts its images there)")
            cmd += ["-c", card]
        if a.wav:
            cmd += ["-w", os.path.join(out(), os.path.basename(a.wav))]
            say("the sound goes to", os.path.join(out(), os.path.basename(a.wav)))
        cmd += opts
    else:
        card = env["SIM_DIR"] + "-qemu"
        os.makedirs(card, exist_ok=True)
        env["QOUT"] = card
        say("QEMU: the kernel and the card (the first time: some minutes)")
        run(["bash", "qemu/build.sh"], env=env, log=os.path.join(card, "build.log"), quiet=True)
        # (no network to it: the ports are not forwarded; tests/run-net.sh, tcp, shows how)
        run("qemu/make-sd.sh > " + shlex.quote(card + "/card.log") + " 2>&1", env=env)
        say("a Pi 3 in QEMU, slowly: type console commands; Ctrl-A X ends it")
        cmd = ["bash", "qemu/run.sh", "-L", "3"] + opts
    os.chdir(CLONE)
    try:
        st = subprocess.call(cmd, env=env)
    except KeyboardInterrupt:          # (Ctrl-C ends the kernel too: it is in the same group)
        st = 130
    give_back()                        # (the WAV: the user's, not root's)
    return st


def cmd_check(a):
    return run(["bash", "tools/check-setup.sh", a.level], check=False)


def cmd_shell(a):
    os.chdir(CLONE)
    os.execvp("bash", ["bash"])


def main():
    p = argparse.ArgumentParser(prog="mdx", add_help=False)
    sub = p.add_subparsers(dest="cmd")
    for n in ("help", "setup", "shell"):
        sub.add_parser(n)
    s = sub.add_parser("check")
    s.add_argument("level", nargs="?", default="full", choices=["light", "medium", "full", "release"])
    for name in ("kernel", "card"):
        s = sub.add_parser(name)
        s.add_argument("--pi", nargs="+", help="1 to 5, or all")
        s.add_argument("--cores", help='synth cores, e.g. "dexed pad" (src/cores/)')
        if name == "card":
            s.add_argument("--size", default="7G", help="the image's size (sparse; 7G fits any card sold as 8 GB)")
            s.add_argument("--board", default="luaminidexed", help="hwconfig/BOARD.lua")
            s.add_argument("--wifi", help="a wpa_supplicant.conf for the card")
            s.add_argument("--dev", action="store_true", help="the Pi 4 debug card (tools/make-hw-sd.sh)")
    s = sub.add_parser("editor")
    s.add_argument("--committed", action="store_true", help="the engine as committed: no Emscripten")
    s = sub.add_parser("release")
    s.add_argument("--version")
    s.add_argument("--test", action="store_true")
    s = sub.add_parser("test")
    s.add_argument("what", choices=["light", "medium", "full", "endurance", "run", "list"])
    s.add_argument("names", nargs="*")
    s.add_argument("--on", choices=["host", "qemu", "pi"], default="host")
    s.add_argument("--san", action="store_true")
    s.add_argument("--pi", metavar="TARGET")
    s = sub.add_parser("find")
    s.add_argument("--wait", type=float, default=16.0, help="seconds to listen (a MiniDexed announces every 15 s)")
    s = sub.add_parser("update")
    s.add_argument("target", nargs="?")
    s.add_argument("--pi", type=int, default=4, choices=range(1, 6))
    s.add_argument("--kernel")
    s.add_argument("--cores")
    s.add_argument("--no-try", action="store_true")
    for n in ("diagnose", "console"):
        sub.add_parser(n).add_argument("target", nargs="?")
    s = sub.add_parser("sim")
    s.add_argument("kind", nargs="?", default="host", choices=["host", "qemu"])
    s.add_argument("--lcd-trace", action="store_true", help="the display's writes as text lines too")
    s.add_argument("--cores")
    s.add_argument("--new", action="store_true", help="a new card (else the last, with what was saved)")
    s.add_argument("--board", help="hwconfig/BOARD.lua (default luaminidexed)")
    s.add_argument("--card", help="boot a copy of this card image (one in the output folder: its name)")
    s.add_argument("--wav", help="the sound to this WAV file, in the output folder")
    s.add_argument("--lan", action="store_true", help="on the network, as a Pi (else on this computer only)")
    a = p.parse_args(sys.argv[1:] or ["help"])
    if a.cmd in (None, "help"):
        print(__doc__)
        return 0
    if a.cmd != "find":
        setup(quiet=a.cmd in ("shell", "sim", "console"))
    if a.cmd == "setup":
        say("the build clone:", CLONE, describe())
        return 0
    try:
        return globals()["cmd_" + a.cmd](a) or 0
    finally:
        give_back()


if __name__ == "__main__":
    sys.exit(main())
