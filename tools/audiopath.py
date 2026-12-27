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
# Usage: tools/audiopath.py [-v] [KERNEL.elf]     (default: the newest src/kernel*.elf; a 64-bit Pi's or QEMU's)
#   -v  also what is reached, and how
#
# Exit status 0 if all is well, 77 if there is no kernel to read.

import glob
import os
import re
import subprocess
import sys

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
	r"(CChorus|CDattorroReverb|CEqualizer|CFeedbackDelay|CCompressor|CStereo)::(Clear|Process)\(",	# and its buffers' (CEffects::ClearEffect, ProcessSteps)
	r"C(\w*SoundBaseDevice|HDMIOutput)::(Write|GetChunk\w*|IsActive|SilenceBuffers)\(",
	r"C(HDMI|USB)Output::(GetFrames|Queue)\(",	# a second output's (CSecondOutput::Write)
]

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
	r"^Dexed::getSamples\(", r"^Dx7Note::renderPart\(",	# the engines'
	r"^Engine\w+::render\(", r"^FmOpKernel::compute\w*_wave\(",	# the waves'
	r"^void FinishFourTGs<",
	r"^sampler::CToneGenerator::StartVoice\(",	# TinySoundFont's channels, which are not used
]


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

	names, calls, pointers = {}, {}, {}
	at, table = None, 0
	for line in text.split("\n"):
		m = re.match(r"^([0-9a-f]+) <(.*)>:$", line)
		if m:
			at = int(m.group(1), 16)
			names[at] = m.group(2)
			calls[at] = []
			pointers[at] = 0
			continue
		m = re.match(r"^\s*[0-9a-f]+:\t(\S+)\s*(.*)$", line)
		if not m or at is None:
			continue
		op, rest = m.groups()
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

	start = [a for a, n in names.items() if any(re.search("^" + r, n) for r in Roots)]
	if not any("ProcessSound" in names[a] for a in start):
		print("audiopath: %s: no CMiniDexed::ProcessSound" % elf)
		return 1
	way = {a: None for a in start}
	queue, bad, seen = list(start), 0, set()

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
	if verbose:
		for a in way:
			print("  " + path(a))
	print("audiopath: %d functions reached from %d, %d wrong" % (len(way), len(start), bad))
	return 1 if bad else 0


sys.exit(main())
