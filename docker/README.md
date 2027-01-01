# MiniDexed in Docker

An image with everything needed to build MiniDexed, make its SD cards, run its tests, look after a Pi, and try it with no Pi: for
other developers and for users. **It is second-class:** we do not develop in it, and it is checked once a release
([`notes/releasing.md`](../notes/releasing.md), 4. Check the package): it builds a card that boots, and passes the light tests.
Nothing outside this folder depends on it; the host test `mdx` runs [`test-mdx.py`](test-mdx.py), which needs no Docker.

```
docker/mdx help                          # the commands (the image is built the first time: some minutes, about 2.6 GB)
docker/mdx card --pi 4                   # an SD card image for a Pi 4, in ./mdx-out/
docker/mdx test light                    # the light tests, with a report in ./mdx-out/reports/
docker/mdx sim                           # a Pi to type at, with no Pi
```

## How it works

- **The source** is this repository, mounted read-only at `/src`. Every command first brings the build clone (`/work/MiniDexed`) up to date
  with it, uncommitted changes too ([`tools/sync-to-build-clone.sh`](../tools/sync-to-build-clone.sh)): edit here with your own tools, build
  and test there. `--no-src` takes no source: the build clone is brought to `MDX_REPO` at `MDX_REF` each time, with nothing left of a source synced before (what was built stays; default: `main` of the project on
  GitHub; a ref older than `docker/` is refused, as its tools are not those `mdx` runs).
- **A file** given to `--wifi`, `--kernel` or `--card` is one on this computer: `docker/mdx` passes it in, read-only.
- **`/work`** is a named volume (`minidexed-work`): the build clone, the submodules, the downloads (Circle's firmware, the voice banks,
  the performances). It lasts between runs, so only the first build is slow. `docker volume rm minidexed-work` starts afresh.
- **`/out`** is `./mdx-out` (or `MDX_OUT_DIR`): kernels, card images, the release, reports and logs, owned by you.
- **The network** is the host's (`--network host`): a Pi is found by mDNS, and reached by FTP and telnet as from this computer. On
  Docker Desktop and under WSL2's NAT, multicast may not reach your network: give the Pi's address instead of a name or `auto`.
  On Docker Desktop the host's network is its own VM's, not this computer's: a `sim` is reached from another `docker/mdx`, not
  from this computer's own tools, unless Docker Desktop's host networking is turned on.
- **The tools** are those the scripts expect, at their versions: the Arm toolchains and clang-tidy that
  [`tools/toolchain.sh`](../tools/toolchain.sh) and [`tools/lint.sh`](../tools/lint.sh) name, QEMU 8.2, Node 22. `docker/mdx check`
  runs [`tools/check-setup.sh`](../tools/check-setup.sh). Emscripten is not in the image: `editor` fetches it into the volume the
  first time it is needed (the engine is committed too: `editor --committed` needs none).

## The commands

`docker/mdx COMMAND` on the host runs `mdx COMMAND` in the container. In it, `mdx help` says the same.

| Command | What it does |
|---|---|
| `kernel [--pi 1..5\|all] [--cores "dexed pad"]` | kernels ([`tools/build-hw-all.sh`](../tools/build-hw-all.sh)) into `mdx-out/kernels/`; default the Pi 4, the DX7 |
| `card [--pi ...] [--cores ...] [--size 7G] [--wifi FILE] [--board B]` | an SD card image (default every model) with the release's card files ([`tools/stage-card.sh`](../tools/stage-card.sh)); `--wifi` puts your `wpa_supplicant.conf` on it |
| `card --dev [--wifi FILE]` | the Pi 4 debug card ([`tools/make-hw-sd.sh`](../tools/make-hw-sd.sh)): serial console, FTP and telnet on |
| `release [--test] [--version V]` | every release artifact ([`tools/package-release.sh`](../tools/package-release.sh)) into `mdx-out/release/`; on a commit with no tag, a test package |
| `editor [--committed]` | the patch editor: its engine built from the source (Emscripten, fetched into the volume the first time; `--committed`: the engine as committed), into `mdx-out/editor/`: `site/` with `serve.py`, and `minidexed-editor.html` and `minidexed-live.html`, each the page in one file, to open from the disk ([`tools/editor-single.py`](../tools/editor-single.py)) |
| `test light\|medium\|full\|endurance [--pi TARGET]` | a tranche ([`tests/test.sh`](../tests/test.sh), [`notes/testing.md`](../notes/testing.md)); medium and after use the Pi if given. The report: `mdx-out/reports/TRANCHE-TIME/SUMMARY.txt`, the log and each row's |
| `test run NAME... [--on host\|qemu\|pi] [--san] [--pi TARGET]` | tests by name, on the host kernel, in QEMU, or on a Pi ([`tests/hw/run-hw.sh`](../tests/hw/run-hw.sh)) |
| `test list` | the tranches' rows and the tests' names |
| `find` | the MiniDexeds on this network (mDNS: they publish telnet and FTP with `app=MiniDexed`) |
| `update TARGET [--pi N] [--cores ...] [--kernel FILE] [--no-try]` | builds that Pi's kernel and puts it on over FTP ([`tools/deploy.py`](../tools/deploy.py)): on a Pi 4 or 5 on trial first (`try`), so a kernel that hangs is not kept |
| `diagnose TARGET` | ping, FTP and telnet; over the console its boot, state, faults, black box, synths, a note played, and pinsafe's look at the wiring; the card's `WIRING-REPORT.txt` and settings. A report in `mdx-out/reports/diagnose-TIME/` |
| `console TARGET` | its Lua console, to type at ([`tools/hwconsole.py`](../tools/hwconsole.py)) |
| `sim [host\|qemu] [--card IMG] [--board B] [--wav F] [--new] [--lan] [--cores ...]` | a simulated Pi: the release's card, knobs, LCD and network (below) |
| `check [light\|medium\|full\|release]`, `setup`, `shell` | what the image lacks; the build clone brought up to date; a shell in it |

**TARGET** is an address, a name (`MiniDexed`, `MiniDexed-fox.local`: asked by mDNS, else DNS), or `auto` (the one MiniDexed that answers).
`MINIDEXED_IP` is the default. A Pi needs `network.ftp` and `network.telnet` on (the debug card has both); `MDX_FTP_PORT` and
`MDX_TELNET_PORT` reach one behind a port forward. A Pi answers mDNS only for its own name, and announces its services every 15 s or less:
`find` listens that long. [`test-mdns.py`](test-mdns.py) checks `find` and names against the packets `mdns.lua` makes (run it by hand, or
in `docker/mdx shell`).

## A Pi with no Pi

`docker/mdx sim` runs [`tests/hostkernel/sim.sh`](../tests/hostkernel/README.md#a-pi-with-no-pi): the **host kernel**, MiniDexed's own
C++ and Lua as a program, booting a card as the release's, on the release's knobs and 16x2 LCD. The LCD is drawn in the terminal each
time it changes, from the bytes its driver sends; Ctrl-T gives the keys to the knobs (arrows turn them, Enter clicks) and a row of
notes, and back to the console. The terminal is the serial console: `help`, `synths`, `stats`, `midi 90 3c 64`, `lua print(1+1)`,
`quit`. `--wav F` writes the sound to `F` in the output folder; `--card IMG` boots a copy of a card that `mdx card` made; `--new` makes its
own card again. It is on the network as a Pi is, from Circle's sockets down: telnet on port 10023 and FTP on 10021 (admin, admin), on this computer only (`--lan`: on the network). So `diagnose`, `console` and `update` work on it (`MDX_TELNET_PORT=10023 MDX_FTP_PORT=10021 docker/mdx diagnose 127.0.0.1`, from another terminal). It has no USB, and its speed says nothing of a Pi's. Its input may be a pipe, for an agent:

```
(sleep 60; printf '\x14\e[C\n\x14'; sleep 2; echo quit) | docker/mdx sim     # the first time takes a minute
```

`docker/mdx sim qemu` runs a Pi 3 in QEMU instead: Circle's own drivers, slowly (some minutes to build the first time). Ctrl-A X ends it.
It has no network here (the kernel's network in QEMU works: [`tests/run-net.sh`](../tests/run-net.sh), `tcp`; the ports are not forwarded yet).

## What has been tried

On 28 December 2026, under WSL2 with Docker 28: the image built; `check release` (all but Emscripten); `test light` passed (2 minutes);
`card --pi 4` (a valid FAT32 image whose kernel says it is the build); `release --test` (the three zips, their sums, five kernels on the
image); `kernel --cores "square pad"`; `test run` on the host and in QEMU; `sim` through a pipe and a terminal; `test-mdns.py` in the
container; `editor` (the engine built from the source: the same bytes as the committed one); `diagnose` of a `sim` from a second
`docker/mdx` (on Docker Desktop); `--no-src` (at `main`, at a tag older than `docker/`: refused); `card --wifi` with a file of this
computer's. Not with a Pi (none answered that day): `update`, `diagnose` and `console` against one, `test --pi`, and `find` on a real
network. Nor `test medium` and after, `card --dev`, or `sim qemu` by hand. The first to use one of those: mend what fails here, in
`docker/`.

## Updating the image

The image holds only the tools: the source is a volume, so a change to the source rebuilds nothing. `docker/mdx --build` rebuilds the
image when [`Dockerfile`](Dockerfile) or the toolchains' versions change. [`mdx.py`](mdx.py) is the CLI; [`mdx`](mdx) runs it from the
host, the source's own copy over the image's, so a change to it needs no new image.
