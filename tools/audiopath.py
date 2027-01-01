#!/usr/bin/env python3
#
# What the audio cores may reach, checked in the kernel as it was built: from the functions that make
# the sound, every call is followed, and none may come to one that allocates, logs, formats text, waits for
# a task, or touches a file or Lua (notes/coding.md, Concurrency). Such a call works in every test, and is
# heard on a stage, when the heap's lock is held or the card is slow.
#
# It reads the machine code, so what is inlined, a template or a library's (Circle's, Synth_Dexed's) is
# followed too, and nothing need be marked in the source. What it cannot follow is a call through a pointer
# (a virtual function). Those are listed below: the functions that make one (Indirect), and what they may
# call (Roots). A new one is reported, so that somebody looks where it leads.
#
# And no function anywhere may take more than MostFrame bytes of stack at once: a core has 128 KB, a task 32. (The
# kernel object, 245 KB, was once a local of main's: the stack ran out below the kernel's memory, and the Pi halted
# as a USB keyboard was plugged in.)
#
# Usage: tools/audiopath.py [-v] [KERNEL.elf]     (default: the newest src/kernel*.elf; a 64-bit Pi's or QEMU's)
#   -v  also what is reached, and how
#
# It says which kernel it read: when that was built, with which synths, and if the source is newer, as what it finds
# may then be mended, and what it does not find be new.
#
# Exit status 0 if all is well, 77 if there is no kernel to read.

import glob
import os
import re
import subprocess
import sys
import time

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# Where the audio begins, and what it calls through a pointer
Roots = [
	r"CMiniDexed::ProcessSound\(\)",		# core 1's
	r"CSynthEngine::RenderShare\(",		# cores 2 and 3's
	# a synth core's, as CSynthEngine calls them while it renders (audio/tg.h)
	r"(\w+::CToneGenerator|CTG\w+<.*>)::(Render|FinishChunk|ApplyParam|ApplyCurveTarget|ClearSound|SetFrame)\(",
	r"void FinishFourTGs<",
	r"CSynthEngine::ApplyCurve\(",		# a curve's value (CCurves::Process)
	r"(Engine\w+|FmCore)::(render|fb_job)\w*\(",	# the DX7's engines
	r"(void |int |short )?(mki|opl)?_?(wave_kernel|\w*Wave)\w*<",	# and their operators' waves
	r"C(?!Effects|SynthEngine)\w+::SetParameter\(.*float\)$",	# an effect's (CEffects::TakeChanges)
	r"C\w+::Process\((float const\*, float const\*, )?float\*, float\*, unsigned int\)$",	# and its sound (CEffects::ProcessSteps: by
						# what it takes, so a new effect is one too); its Clear is added below
	r"C(\w*SoundBaseDevice|HDMIOutput)::(Write|GetChunk\w*|IsActive|SilenceBuffers)\(",
	r"C(HDMI|USB)Output::(GetFrames|Queue)\(",	# a second output's (CSecondOutput::Write)
]

MostFrame = 40 * 1024				# (the most now: the DX7's compressor and the pad, 33 KB, on the audio cores)

# Never on the audio's path
Forbidden = re.compile(
	r"^(operator (new|delete)|_*(malloc|free|calloc|realloc|memalign)(_r)?$|CHeapAllocator::|CMemorySystem::"
	r"|CLogger::|LogWrite|CString::|_*v?s?n?i?f?printf|_v?fi?printf_r|std::string|std::__cxx11"
	r"|CScheduler::|CSynchronizationEvent::|CMutex::|CTimer::(MsDelay|usDelay|SimpleMsDelay|SimpleusDelay)"
	r"|f_(open|close|read|write|lseek|sync|stat|mkdir|unlink|rename|opendir|readdir)\b|disk_(read|write|ioctl)|CEMMCDevice::"
	r"|_?f(open|close|read|write|flush|puts|gets)\b|lua_|luaL_|lj_|CLuaEngine::|CI2CMaster::|CUSB(?!Output::)|__cxa_(throw|guard_acquire))")

# A fault ends there: the Pi restarts, and how is no matter
Ends = re.compile(r"^(assertion_failed|halt|std::terminate|__cxa_pure_virtual|abort|__stack_chk_fail|std::__throw_)")

# Who calls through a pointer there, and what
Indirect = [
	r"^CMiniDexed::(ProcessSound|WriteOutput)\(",	# the sound devices'
	r"^CSecondOutput::Write\(",			# its queue's
	r"^CSoundBaseDevice::GetChunkInternal\(",		# the channels swapped, a device's own
	r"^CSynthEngine::(RenderShare|FinishTGs|BeginChunk|ApplyCurve|ApplyTGParam)\(",	# a CTG's; the info's pFinishFour
	r"^CCurves::Process\(",				# CSynthEngine::ApplyCurve
	r"^CEffects::(TakeChanges|ApplyParameter|ClearEffect|BeginSends|ProcessSteps)\(",	# the effects'
	r"^Dexed::getSamples(Over)?\(", r"^Dx7Note::renderPart\(",	# the engines'
	r"^(Engine\w+|FmCore)::render\w*\(", r"^FmOpKernel::compute\w*_wave\(",	# the waves'
	r"^void FinishFourTGs<",
	r"^sampler::CToneGenerator::StartVoice\(",	# TinySoundFont's channels, which are not used
]


# "src/kernel8-rpi4.elf, built 05:12 on 1 January, with dexed grain", and if it is old, that
def which(elf, names):
	built = os.path.getmtime(elf)
	synths = sorted({m.group(1) for n in names for m in [re.match(r"(\w+)::CToneGenerator::", n)] if m})
	said = "%s, built %s, with %s" % (os.path.relpath(elf, REPO), time.strftime("%H:%M on %-d %B", time.localtime(built)), " ".join(synths) or "no synth")
	files = subprocess.run(["git", "-C", REPO, "ls-files", "src"], capture_output=True, text=True).stdout.split("\n")
	files = [f for f in files if re.search(r"\.(h|hpp|c|cc|cpp|S|py|mk)$", f) or f.endswith("Makefile")]
	newer = [f for f in files if os.path.exists(os.path.join(REPO, f)) and os.path.getmtime(os.path.join(REPO, f)) > built]
	if newer:
		said += "\naudiopath: THAT KERNEL IS OLD: %d source files are newer (%s%s). Build it again before you believe this" % (
			len(newer), newer[0], ", ..." if len(newer) > 1 else "")
	return said


def main():
	verbose = "-v" in sys.argv[1:]
	args = [a for a in sys.argv[1:] if a != "-v"]
	elf = args[0] if args else max(glob.glob(os.path.join(REPO, "src", "kernel*.elf")), key=os.path.getmtime, default=None)
	if not elf:
		print("audiopath: no kernel (src/kernel*.elf): build one first")
		return 77
	with open(elf, "rb") as f:
		if f.read(5)[4] != 2:
			print("audiopath: %s: only a 64-bit kernel is read" % elf)
			return 77
	tools = os.environ.get("TOOLCHAIN_DIR", os.path.expanduser("~/toolchains"))
	objdump = "aarch64-none-elf-objdump"
	objdump = (sorted(glob.glob(os.path.join(tools, "*", "bin", objdump))) or [objdump])[-1]
	text = subprocess.run([objdump, "-d", "-C", "--no-show-raw-insn", elf], capture_output=True, text=True, check=True).stdout

	names, calls, pointers, frames = {}, {}, {}, {}
	at, table = None, 0
	for line in text.split("\n"):
		m = re.match(r"^([0-9a-f]+) <(.*)>:$", line)
		if m:
			at = int(m.group(1), 16)
			names[at] = m.group(2)
			calls[at] = []
			pointers[at] = frames[at] = 0
			values = {}
			continue
		m = re.match(r"^\s*[0-9a-f]+:\t(\S+)\s*(.*)$", line)
		if not m or at is None:
			continue
		op, rest = m.groups()
		m = re.match(r"(sp|x\d+)(?:, sp)*, (?:#0x([0-9a-f]+)(?:, lsl #(\d+))?|(x\d+))(?:\s|$)", rest)
		if m and op in ("mov", "movk", "sub"):	# (a large frame's size may come by a register)
			n = values.get(m.group(4), 0) if m.group(4) else int(m.group(2), 16) << int(m.group(3) or 0)
			if op == "sub" and rest.startswith("sp, sp"):
				frames[at] += n
			elif op != "sub":
				values[m.group(1)] = n + (values.get(m.group(1), 0) if op == "movk" else 0)
		if op == "adr":
			table = 6		# (a switch: its table's address, then a jump there)
		table = max(table - 1, 0)
		if op == "blr" or op == "br" and not table:
			pointers[at] += 1
		elif re.match(r"^(bl|b|blx|b\.\w+|cbn?z|tbn?z)$", op):
			m = re.search(r"([0-9a-f]+) <[^>]", rest)
			if m:
				calls[at].append(int(m.group(1), 16))
	for a, to in calls.items():		# (jumps inside a function are none)
		calls[a] = [t for t in to if t in names and t != a]

	print("audiopath: " + which(elf, names.values()))
	start = [a for a, n in names.items() if any(re.search("^" + r, n) for r in Roots)]
	if not any("ProcessSound" in names[a] for a in start):
		print("audiopath: %s: no CMiniDexed::ProcessSound" % elf)
		return 1
	effects = {names[a].split("::")[0] for a in start if re.match(r"C\w+::Process\(", names[a])}
	start += [a for a, n in names.items() if n in {e + "::Clear()" for e in effects}]	# (CEffects::ClearEffect)
	way = {a: None for a in start}
	queue, bad = list(start), 0

	def path(a):
		p = []
		while a is not None:
			p.append(re.sub(r"\(.*", "", names[a]))
			a = way[a]
		return " <- ".join(p)

	while queue:
		a = queue.pop(0)
		if pointers[a] and not any(re.search(r, names[a]) for r in Indirect):
			print("audiopath: a call through a pointer: %s" % path(a))
			bad += 1
		for t in calls[a]:
			if t in way or Ends.match(names[t]):
				continue
			way[t] = a
			if Forbidden.match(names[t]):
				print("audiopath: not on the audio's path: %s" % path(t))
				bad += 1
				continue
			queue.append(t)
	for a, n in frames.items():
		if n > MostFrame:
			print("audiopath: %d bytes of stack in one function (%d at most): %s" % (n, MostFrame, names[a]))
			bad += 1
	if verbose:
		for a in way:
			print("  " + path(a))
	print("audiopath: %d functions reached from %d, %d wrong" % (len(way), len(start), bad))
	return 1 if bad else 0


sys.exit(main())
