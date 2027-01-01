#!/usr/bin/env python3
#
# Copy files to and from MiniDexed's SD card over the network (FTP, which
# network.ftp = true starts; notes/testing.md), for the hardware working loop.
#
# Usage: tools/deploy.py [--ip IP] [--port PORT] [--user U] [--password P]
#                        COMMAND ...
#   lua FILE...        copy Lua modules into SD:/lua/ (where they take the
#                      place of the built-in ones), then "reset" over the
#                      console (tools/hwconsole.py: $MINIDEXED_SERIAL if set,
#                      else telnet to the same IP): Lua starts again with
#                      them, in a few seconds (--no-reset: not). Names under
#                      src/lua/ keep their folders (src/lua/a/b.lua:
#                      SD:/lua/a/b.lua).
#   kernel [FILE]      copy the Pi 4 kernel (default
#                      sdcard/kernel8-rpi4.img of the clone that this deploy.py
#                      is in; one of another commit is refused, but for --any), bring the
#                      card's Lua modules up to date with it (lua-sync), and
#                      reboot, once the copy was read back whole. FILE keeps its
#                      name on the card. --no-lua: the kernel only.
#   try [FILE]         a kernel on trial first, for a Pi nobody can power-cycle:
#                      copied as kernel8-try.img, with tryboot.txt (config.txt
#                      naming it), then booted once by the firmware's tryboot
#                      flag (native.md_tryboot, over the console). If it comes
#                      up as the new build (the describe that is in FILE), it is copied
#                      as kernel8-rpi4.img, read back, and booted again. If it hangs, the
#                      hardware watchdog's reset boots config.txt's kernel, the
#                      old one, which skips the new modules lua-sync has put on
#                      the card by then (kernel8-try.img and tryboot.txt stay too).
#                      An answer counts only from a boot begun since the reboot was
#                      asked for. Builds are told apart by describe and synth cores: commit
#                      before building. --wait S: how long to wait for
#                      each boot (90). --no-lua as for kernel.
#   build FILE...      which build each kernel image is (no Pi needed): its describe, and its synth cores.
#                      Exit status 1 if one does not say
#   lua-sync           bring the card's Lua modules (SD:/lua/) up to date
#                      with the build clone, then reboot (--no-reboot: not)
#   put LOCAL REMOTE   copy a file (REMOTE from the card's root, e.g.
#                      minidexed.lua or test/cmd/x.cmd)
#   put-dir LOCAL REMOTE
#                      copy a folder and everything in it (REMOTE: the
#                      folder it becomes, e.g. lua/tests)
#   get REMOTE [LOCAL] copy a file from the card. Exit status 3 if the card
#                      has no such file; any other failure is 1 (LOCAL is
#                      written only once all of it has come)
#   rm REMOTE          delete a file
#   ls [REMOTE]        list a folder
#   sync               a card in RAM (boot.sdram): what has changed written to the
#                      card. kernel, try and lua-sync do it before they reboot;
#                      what lua, put, put-dir and rm did is lost without it
#   reboot [MODE]      reboot (FTP's SITE REBOOT; BYE to an older kernel,
#                      which has no SITE and reboots on BYE). MODE: normal,
#                      readonly, iron, lockdown or headless-lockdown (no way
#                      back by the network from those two), the boot.mode of that boot only:
#                      "reboot normal" before copying to a card that is
#                      read-only. By the console if there is no FTP (iron)
#
# A release has no Lua modules on the card: they are built into the kernel.
# Copies in SD:/lua/ (put there with "lua", by qemu/make-sd.sh's
# SD_LUA=copies, or by lua.restore_modules) take the place of the built-in
# ones, once they are edited: a copy's last line has the hash of the text before it.
# (Those of lua-1.6 and before have no such line. With them, SD:/lua/BUILD and MANIFEST say which build they
# came from, and each one's SHA-1; with a BUILD but no MANIFEST a kernel warns, and uses them all.
# Reading these may go with lua-1.9: notes/open.md.)
# lua-sync brings the copies on the card up to date with the clone the
# kernel came from (--clone, default: the folder above the kernel's
# sdcard/, or the clone this deploy.py is in), so that they are the kernel's own: it
# checks their build stamp is the kernel's, then for each module on the
# card:
#   - a copy as a release has it (its last line says so; or its hash is in the card's MANIFEST, or the
#     card has no MANIFEST but has a BUILD): replaced;
#   - edited: kept, with a warning;
#   - not there: left out (the built-in one, the same, is used).
# Then the new BUILD and MANIFEST are copied. Each file replaced is saved
# first in CLONE/sdcard/lua-backup-TIME/.
#
# IP: --ip, else $MINIDEXED_IP (the boot log shows the address). FTP's user
# and password: --user and --password, else $MINIDEXED_FTP_USER and
# $MINIDEXED_FTP_PASSWORD, else admin and admin (the settings
# network.ftp_user and network.ftp_password; tools/live.py takes them from
# the same variables). The connection is closed without BYE, on which a
# kernel from before the review of 23 December 2026 reboots.
#
# Piped into head or tail, it goes on to its end when the reader has gone, and its exit status is its own (the
# shell gives the pipe's last: set -o pipefail, or a file).

import argparse
import ftplib
import glob
import hashlib
import io
import os
import re
import subprocess
import sys
import tempfile
import time
import zlib

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from hwconsole import Output		# noqa: E402

# FTP's user and password (--user, --password set them)
User = os.environ.get("MINIDEXED_FTP_USER", "admin")
Password = os.environ.get("MINIDEXED_FTP_PASSWORD", "admin")
Root = "/SD"
HERE = os.path.dirname(os.path.abspath(__file__))
SrcLua = os.path.normpath(os.path.join(HERE, "..", "src", "lua"))
DefaultClone = os.path.dirname(HERE)	# the clone that this is in: no other's kernel goes on by mistake
DefaultKernel = os.path.join(DefaultClone, "sdcard", "kernel8-rpi4.img")
NotThere = 3		# get's exit status for a file the card does not have
BusyTries, BusyWait = 6, 5	# (s) a server with a session still closing
PutTries = 3		# a kernel sent again, if the card's is not the same
KernelName = re.compile(r"kernel[\w-]*\.img")
PutAgain = "Do not reboot it or switch it off before this has worked: tools/deploy.py put FILE kernel8-rpi4.img"


def connect(ip, port):
	# The server takes one session at a time: 421 (or closed at once) while
	# the last is still closing
	for left in reversed(range(BusyTries)):
		ftp = ftplib.FTP()
		try:
			ftp.connect(ip, port, timeout=15)
			break
		except (ftplib.error_temp, EOFError, ConnectionResetError) as e:
			ftp.close()
			if not left or (isinstance(e, ftplib.Error) and not str(e).startswith("421")):
				raise
			time.sleep(BusyWait)
	ftp.login(User, Password)
	ftp.set_pasv(True)
	return ftp


def remote(path):
	return Root + "/" + path.lstrip("/")


def mkdirs(ftp, path):
	"""Makes the folders of a remote file's path"""
	parts = path.strip("/").split("/")[:-1]
	cur = ""
	for part in parts:
		cur += "/" + part
		try:
			ftp.mkd(cur)
		except (ftplib.error_perm, ftplib.error_temp):
			pass		# there already (MiniDexed's server: 450)


def put(ftp, local, rpath):
	mkdirs(ftp, rpath)
	with open(local, "rb") as f:
		reply = ftp.storbinary("STOR " + rpath, f)
	print(f"{local} -> {rpath} ({os.path.getsize(local)} bytes)"
	      + (" in RAM only: deploy.py sync writes it to the card" if "in RAM only" in reply else ""))


def sync(ftp):
	"""What was sent is on the card, also if that is in RAM: else the end, before a reboot loses it"""
	try:
		ftp.sock.settimeout(300)
		print(ftp.sendcmd("SITE SYNC"))
	except ftplib.error_perm as e:
		if str(e)[:3] in ("501", "502"):	# (a kernel that has no such thing)
			return
		sys.exit(f"deploy: what was sent is in RAM only, and is lost at a reboot: {e}. "
			 "A card that is read-only: deploy.py reboot normal, then again")


def close(ftp):
	"""Ends the session without BYE (on which an older kernel reboots)"""
	try:
		ftp.close()
	except OSError:
		pass


def reboot(ftp, mode=None):
	"""Reboots: SITE REBOOT, or BYE if the server has no SITE (an older
	kernel, which reboots on BYE). mode: the boot.mode of that boot only"""
	try:
		try:
			print(ftp.sendcmd("SITE REBOOT" + (" " + mode.upper() if mode else "")))
		except ftplib.error_perm as e:
			if mode or not str(e).startswith("502"):
				sys.exit(f"deploy: not rebooted: {e}")
			print(ftp.sendcmd("BYE"))
	except (ftplib.Error, OSError, EOFError):
		pass			# (gone before its reply came)
	close(ftp)


def lua_name(path):
	"""The path under SD:/lua/ for a module file"""
	full = os.path.abspath(path)
	if full.startswith(SrcLua + os.sep):
		return os.path.relpath(full, SrcLua).replace(os.sep, "/")
	return os.path.basename(path)


def fetch(ftp, rpath):
	"""A remote file's bytes, or None if it is not there (450: MiniDexed's
	server; 550: others). A transfer that fails raises"""
	buf = io.BytesIO()
	try:
		ftp.retrbinary("RETR " + rpath, buf.write)
	except ftplib.Error as e:
		if str(e)[:3] not in ("450", "550"):
			raise
		return None
	return buf.getvalue()


def names_in(ftp, rdir):
	"""The names in a remote folder (empty if it is not there). lua-sync
	fetches only files that are there (servers before lua-1.0's FTP
	fix refused data connections after a run of RETRs of
	missing files)."""
	lines = []
	here = ftp.pwd()
	try:
		ftp.cwd(rdir)		# LIST lists the working folder (see "ls")
		ftp.dir(lines.append)
	except ftplib.error_perm as e:
		if not str(e).startswith("550"):
			raise
		return set()
	finally:
		ftp.cwd(here)
	return {line.split(None, 3)[3] for line in lines if len(line.split(None, 3)) == 4
		and "<DIR>" not in line}


def clone_of(kernel, clone):
	if clone:
		return clone
	d = os.path.dirname(os.path.abspath(kernel))
	if os.path.basename(d) == "sdcard":
		return os.path.dirname(d)
	return DefaultClone


def build_modules(clone, out):
	"""The clone's modules as a release has them (lua/embed.py --sd), in
	out; returns their build stamp"""
	src = os.path.join(clone, "src")
	if not glob.glob(os.path.join(src, "lua", "*.lua")):
		sys.exit(f"deploy: no Lua modules in {src}/lua")
	# (every module: embed.py's own list)
	subprocess.run([sys.executable, os.path.join("lua", "embed.py"), "--sd", out],
		       cwd=src, check=True)
	with open(os.path.join(out, "BUILD")) as f:
		return f.read().strip()


def unedited(data):
	"""Whether a module's copy says that it is as it was built (src/lua/embed.py, --sd)"""
	text, mark, hash_ = data.rstrip(b"\r\n").rpartition(b"--@ as built: ")
	h = 2166136261			# (FNV-1a)
	for b in text:
		h = ((h ^ b) * 16777619) & 0xFFFFFFFF
	return bool(mark) and hash_ == b"%08X" % h


def manifest(data):
	"""MANIFEST's text as { path: sha1 }"""
	m = {}
	for line in data.decode(errors="replace").splitlines():
		parts = line.split(None, 1)
		if len(parts) == 2:
			m[parts[1].strip()] = parts[0]
	return m


def lua_sync(ftp, clone, kernel):
	"""Brings the card's Lua modules up to date (see the top); False if
	they do not match the kernel"""
	with tempfile.TemporaryDirectory() as out:
		stamp = build_modules(clone, out)
		if kernel:
			with open(kernel, "rb") as f:
				if (stamp.encode() + b"\0") not in f.read():
					print(f"deploy: the modules of {clone} (build {stamp}) are not "
					      f"{kernel}'s: rebuild the kernel, or give --clone")
					return False
		with open(os.path.join(out, "MANIFEST"), "rb") as f:
			new = manifest(f.read())
		present = {}		# folder under lua/ -> the files there
		def on_card(path):
			folder, _, name = path.rpartition("/")
			if folder not in present:
				present[folder] = names_in(ftp, remote("lua/" + folder if folder else "lua"))
			return name in present[folder]
		card_build = fetch(ftp, remote("lua/BUILD")) if on_card("BUILD") else None
		card_manifest = fetch(ftp, remote("lua/MANIFEST")) if on_card("MANIFEST") else None
		old = manifest(card_manifest) if card_manifest is not None else None
		backup = os.path.join(clone, "sdcard", time.strftime("lua-backup-%Y%m%d-%H%M%S"))
		replaced = same = 0
		kept = []
		for path in sorted(new):
			card = fetch(ftp, remote("lua/" + path)) if on_card(path) else None
			if card is None:
				continue
			sha = hashlib.sha1(card).hexdigest()
			if sha == new[path]:
				same += 1
				continue
			if b"--@ as built: " in card:
				release = unedited(card)
			else:
				release = old.get(path) == sha if old is not None else card_build is not None
			if not release:
				kept.append(path)
				continue
			dest = os.path.join(backup, path)
			os.makedirs(os.path.dirname(dest), exist_ok=True)
			with open(dest, "wb") as f:
				f.write(card)
			with open(os.path.join(out, path), "rb") as f:
				ftp.storbinary("STOR " + remote("lua/" + path), f)
			replaced += 1
		if replaced or same or kept or card_build is not None:
			for name in ("BUILD", "MANIFEST"):
				with open(os.path.join(out, name), "rb") as f:
					ftp.storbinary("STOR " + remote("lua/" + name), f)
		print(f"lua-sync: build {stamp}: {replaced} module(s) replaced, {same} already "
		      f"up to date" + (f"; the old ones saved in {backup}" if replaced else ""))
		for path in kept:
			print(f"lua-sync: SD:/lua/{path} is edited: kept (it may not work with this kernel)")
		return True


def console_reboot(ip, mode):
	"""Reboots over the console (a Pi without FTP: boot.mode iron)"""
	port = os.environ.get("MINIDEXED_SERIAL") or f"tcp:{ip}"
	r = subprocess.run([sys.executable, os.path.join(HERE, "hwconsole.py"), "-p", port, "send",
			    "-t", "2", "reboot " + mode if mode else "reboot"], check=False)
	if r.returncode != 0:
		sys.exit("deploy: neither FTP nor the console answered: not rebooted")


def console_reset(ip):
	"""Resets Lua over the console: the serial port $MINIDEXED_SERIAL if
	set, else telnet to ip. False if Lua was not seen to start again."""
	port = os.environ.get("MINIDEXED_SERIAL") or f"tcp:{ip}"
	r = subprocess.run([sys.executable, os.path.join(HERE, "hwconsole.py"), "-p", port, "send",
			    "-t", "15", "-u", "Lua main started|Safe mode", "reset"], check=False)
	return r.returncode == 0


def console_lua(ip, code, seconds=5):
	"""Runs code in Lua over the console; its output, or "" if none"""
	port = os.environ.get("MINIDEXED_SERIAL") or f"tcp:{ip}"
	r = subprocess.run([sys.executable, os.path.join(HERE, "hwconsole.py"), "-p", port, "send",
			    "-t", str(seconds), "lua " + code], check=False, capture_output=True,
			   text=True, timeout=seconds + 30)
	return r.stdout


def build_name(describe, parts):
	"""How a build is called here: two of one commit with other synth cores are two builds"""
	return f"{describe} ({parts})" if parts else describe


def image_build(path):
	"""The build that a kernel image is, (describe, its parts: "dexed pad"), or None. (Its module buildinfo says
	it, which src/lua/embed.py puts there deflated, after the module's name)"""
	with open(path, "rb") as f:
		image = f.read()
	for name in re.finditer(rb"buildinfo\0", image):
		try:
			text = zlib.decompressobj(-15).decompress(image[name.end():name.end() + 4096], 4096)
		except zlib.error:
			continue
		m = re.search(rb'describe = "([^"]+)"', text)
		if m:
			parts = re.search(rb'parts = "([^"]*)"', text)		# (none: a kernel of before they were said)
			return m.group(1).decode(), parts.group(1).decode() if parts else ""
	return None


def right_build(a):
	"""Stops if the kernel is of another commit than the tree this is run from (--any: no). The wrong one
	went on the Pi more than once, and tests of another build were believed"""
	if not os.path.exists(a.file):
		sys.exit(f"deploy: {a.file}: no such kernel. Build one: tools/build-hw-all.sh {DefaultClone} 4")
	built = image_build(a.file)
	if a.any or not built:		# (one that says no build: try refuses it, "does not say which build")
		return
	built, _ = built
	commit = re.search(r"\bg?([0-9a-f]{7,40})(-dirty)?$", built)
	head = subprocess.run(["git", "-C", DefaultClone, "rev-parse", "HEAD"], capture_output=True, text=True).stdout.strip()
	if not commit:	# (built at a tag: "lua-1.9", no hash: its commit. It went through unchecked)
		tag = subprocess.run(["git", "-C", DefaultClone, "rev-parse", "-q", "--verify", built + "^{commit}"],
				     capture_output=True, text=True).stdout.strip()
		commit = re.match(r"([0-9a-f]{40})", tag)
	if commit and head and not head.startswith(commit.group(1)):
		sys.exit(f"deploy: {a.file} is {built}, but {DefaultClone} is at {head[:8]}: not this tree's kernel. "
			 "Build it again, run the deploy.py of the kernel's own tree, or --any")


def running(ip):
	"""What runs: (its build's name, its uptime in s), or None if the console does not answer"""
	try:
		out = console_lua(ip, 'print("BUILD=" .. require("buildinfo").describe .. " PARTS=" .. '
				  '(require("buildinfo").parts or "") .. " UP=" .. math.floor(require("sched").now() / 1e6))', 3)
	except subprocess.TimeoutExpired:
		return None
	m = re.search(r"lua: BUILD=(\S+) PARTS=(.*?) UP=(\d+)", out)
	return (build_name(m.group(1), m.group(2)), int(m.group(3))) if m else None


def wait_boot(ip, seconds, asked):
	"""Waits for a boot begun since asked (time.time()): the build then running, or None. The boot
	before it answers too, until it goes down, and for good if it was never told to"""
	time.sleep(8)
	end = time.time() + seconds
	while time.time() < end:
		now = running(ip)
		if now and now[1] <= time.time() - asked + 2:
			return now[0]
		time.sleep(3)
	return None


def runs_now(ip):
	now = running(ip)
	return f"{now[0]} is running, for {now[1]} s" if now else "the Pi does not answer"


def put_whole(ftp, local, rpath):
	"""put, then the file read back: False if the card's is not the same, after a few tries"""
	with open(local, "rb") as f:
		sha = hashlib.sha1(f.read()).digest()
	for _ in range(PutTries):
		put(ftp, local, rpath)
		if hashlib.sha1(fetch(ftp, rpath) or b"").digest() == sha:
			return True
		print(f"deploy: {rpath} is not what was sent")
	return False


# STEPS: 1 the kernel beside the old one, 2 tryboot.txt, 3 a boot of it, once, 4 it answers: it takes the old one's place, 5 a boot; cut after 3: the next boot is the old one's; retry: 4 is read back, and not whole it is said
def try_kernel(a):
	new = image_build(a.file)
	if not new:
		sys.exit(f"deploy: {a.file} does not say which build it is, so its trial could not be told "
			 "from the kernel there now: no trial")
	new = build_name(*new)
	was = running(a.ip)
	if not was:
		sys.exit("deploy: the console does not answer: no trial")
	print(f"running: {was[0]}; on trial: {new}")
	if was[0] == new:
		sys.exit("deploy: that build is already running (commit first: builds are told apart by describe and synth cores)")
	ftp = connect(a.ip, a.port)
	if not a.no_lua and not lua_sync(ftp, clone_of(a.file, a.clone), a.file):
		close(ftp)
		sys.exit(1)
	config = (fetch(ftp, remote("config.txt")) or b"").decode("latin-1")
	# (the menus' Synth may have named another core's: lua/cores.lua. The one installed is the DX7's)
	tryboot = re.sub(r"(?m)^kernel=kernel8-rpi4(-\w+)?\.img", "kernel=kernel8-try.img", config)
	if re.search(r"(?m)^kernel=kernel8-rpi4-\w+\.img", config):
		print("deploy: this Pi starts with another synth core: after the trial choose the DX7 (console: core dexed)")
	if tryboot == config:
		close(ftp)
		sys.exit("deploy: config.txt names no kernel8-rpi4.img: no trial")
	put(ftp, a.file, remote("kernel8-try.img"))
	ftp.storbinary("STOR " + remote("tryboot.txt"), io.BytesIO(tryboot.encode("latin-1")))
	sync(ftp)
	close(ftp)
	asked = time.time()
	out = console_lua(a.ip, 'print("TRY=" .. tostring(require("native").md_tryboot()))', 3)
	# (a reboot leaves nothing printed; an old kernel has no md_tryboot)
	if "TRY=0" in out or "missing declaration" in out or "attempt to call" in out:
		sys.exit("deploy: the running kernel did not reboot for the trial:\n" + out)
	print("trial boot ...")
	got = wait_boot(a.ip, a.wait, asked)
	if got != new:
		sys.exit(f"deploy: the trial failed: " + (f"{got} started" if got else "no new boot answered")
			 + f"; {runs_now(a.ip)}. The card's kernel is as it was, and the next boot is of it")
	print(f"trial ok: {got}; installing it")
	try:
		ftp = connect(a.ip, a.port)
		whole = put_whole(ftp, a.file, remote("kernel8-rpi4.img"))
	except ftplib.all_errors as e:
		sys.exit(f"deploy: not installed: {e or type(e).__name__}. The trial kernel still runs; the card's "
			 "own, kernel8-rpi4.img, may not be whole. " + PutAgain)
	if not whole:
		close(ftp)
		sys.exit("deploy: not installed: the card's kernel8-rpi4.img is NOT whole. The trial kernel still runs. "
			 + PutAgain)
	sync(ftp)
	got = None
	for _ in range(2):		# (asked again, if the first was lost)
		asked = time.time()
		reboot(ftp)
		got = wait_boot(a.ip, a.wait, asked)
		if got or not running(a.ip):
			break
		print("deploy: it did not reboot")
		ftp = connect(a.ip, a.port)
	if got != new:
		sys.exit(f"deploy: {new} is on the card, whole, but was not seen to start: "
			 + (f"{got} started" if got else runs_now(a.ip)))
	print(f"installed: {got}")


def main():
	p = argparse.ArgumentParser(description="MiniDexed's SD card over FTP")
	p.add_argument("--ip", default=os.environ.get("MINIDEXED_IP"))
	p.add_argument("--port", type=int, default=21)
	p.add_argument("--user", help="FTP user (default $MINIDEXED_FTP_USER, else admin)")
	p.add_argument("--password", help="FTP password (default $MINIDEXED_FTP_PASSWORD, else admin)")
	sub = p.add_subparsers(dest="cmd", required=True)
	s = sub.add_parser("lua")
	s.add_argument("--no-reset", action="store_true")
	s.add_argument("files", nargs="+")
	s = sub.add_parser("kernel")
	s.add_argument("file", nargs="?", default=DefaultKernel)
	s.add_argument("--no-lua", action="store_true")
	s.add_argument("--clone")
	s = sub.add_parser("try")
	s.add_argument("file", nargs="?", default=DefaultKernel)
	s.add_argument("--no-lua", action="store_true")
	s.add_argument("--clone")
	s.add_argument("--wait", type=int, default=90)
	for name in ("kernel", "try"):
		sub.choices[name].add_argument("--any", action="store_true")
	s = sub.add_parser("lua-sync")
	s.add_argument("--clone", default=DefaultClone)
	s.add_argument("--no-reboot", action="store_true")
	s = sub.add_parser("build")
	s.add_argument("files", nargs="+")
	s = sub.add_parser("put")
	s.add_argument("local")
	s.add_argument("remote")
	s = sub.add_parser("put-dir")
	s.add_argument("local")
	s.add_argument("remote")
	s = sub.add_parser("get")
	s.add_argument("remote")
	s.add_argument("local", nargs="?")
	s = sub.add_parser("rm")
	s.add_argument("remote")
	s = sub.add_parser("ls")
	s.add_argument("remote", nargs="?", default="")
	sub.add_parser("sync")
	s = sub.add_parser("reboot")
	s.add_argument("mode", nargs="?", choices=["normal", "readonly", "iron", "lockdown", "headless-lockdown"])
	a = p.parse_args()
	if a.cmd == "build":
		builds = [image_build(f) for f in a.files]
		for f, b in zip(a.files, builds):
			print(f"{f}: {build_name(*b) if b else 'does not say'}")
		sys.exit(0 if all(builds) else 1)
	if not a.ip:
		sys.exit("deploy: no address: --ip or $MINIDEXED_IP")
	global User, Password
	User = a.user or User
	Password = a.password or Password

	if a.cmd in ("kernel", "try"):
		right_build(a)
	if a.cmd == "try":
		try_kernel(a)
		return
	if a.cmd == "reboot":
		try:
			ftp = connect(a.ip, a.port)
		except OSError:
			console_reboot(a.ip, a.mode)
			return
		reboot(ftp, a.mode)
		return
	if a.cmd == "kernel" and not KernelName.fullmatch(os.path.basename(a.file)):
		sys.exit(f"deploy: {os.path.basename(a.file)} is no kernel's name: the Pi would start the old one "
			 "(a Pi 4's is kernel8-rpi4.img)")
	ftp = connect(a.ip, a.port)
	if a.cmd == "lua":
		for f in a.files:
			put(ftp, f, remote("lua/" + lua_name(f)))
		close(ftp)
		if not a.no_reset and not console_reset(a.ip):
			sys.exit("deploy: the modules are copied, but Lua was not reset: "
				 "reset it (the console's reset) or reboot")
	elif a.cmd == "kernel":
		if not a.no_lua and not lua_sync(ftp, clone_of(a.file, a.clone), a.file):
			close(ftp)
			sys.exit(1)
		if not put_whole(ftp, a.file, remote(os.path.basename(a.file))):
			close(ftp)
			sys.exit("deploy: the card's kernel is NOT whole, and was not rebooted: try again before it is")
		sync(ftp)
		reboot(ftp)
	elif a.cmd == "lua-sync":
		kernel = os.path.join(a.clone, "sdcard", "kernel8-rpi4.img")
		ok = lua_sync(ftp, a.clone, kernel if os.path.exists(kernel) else None)
		if ok:
			sync(ftp)
		if ok and not a.no_reboot:
			reboot(ftp)
		else:
			close(ftp)
		if not ok:
			sys.exit(1)
	elif a.cmd == "put":
		put(ftp, a.local, remote(a.remote))
		close(ftp)
	elif a.cmd == "put-dir":
		n = 0
		for top, dirs, files in os.walk(a.local):
			dirs.sort()
			for name in sorted(files):
				path = os.path.join(top, name)
				rel = os.path.relpath(path, a.local).replace(os.sep, "/")
				put(ftp, path, remote(a.remote.rstrip("/") + "/" + rel))
				n += 1
		print(f"{n} files")
		close(ftp)
	elif a.cmd == "get":
		local = a.local or os.path.basename(a.remote)
		data = fetch(ftp, remote(a.remote))
		close(ftp)
		if data is None:
			print(f"deploy: {remote(a.remote)}: not on the card", file=sys.stderr)
			sys.exit(NotThere)
		with open(local, "wb") as f:
			f.write(data)
		print(f"{remote(a.remote)} -> {local}")
	elif a.cmd == "rm":
		ftp.delete(remote(a.remote))
		close(ftp)
	elif a.cmd == "sync":
		sync(ftp)
		close(ftp)
	elif a.cmd == "ls":
		# MiniDexed's server lists the working folder whatever path
		# LIST is given (and NLST only its files): go there first
		ftp.cwd(remote(a.remote))
		ftp.retrlines("LIST")
		close(ftp)


if __name__ == "__main__":
	sys.stdout = Output(sys.stdout)		# (a trial, say, is not to stop half way for want of a reader)
	try:
		main()
	except ftplib.all_errors as e:
		sys.exit(f"deploy: {e or type(e).__name__}")
