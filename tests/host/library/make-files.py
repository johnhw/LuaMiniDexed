#!/usr/bin/env python3
# The files library-test.lua reads: make-files.py CARD [COLLECTION.zip]
import os, re, sys, zipfile

card = sys.argv[1]
lib = card + "/sysex/library"

def voice(n, name):
	"""A packed voice that is the n-th sound"""
	v = bytearray(128)
	for op in range(6):
		v[op * 17:op * 17 + 8] = bytes([99] * 4 + [99] * 3 + [0])
		v[op * 17 + 14] = (n >> (op * 3)) % 8 * 10
	v[110] = n % 32
	v[118:128] = name.encode("latin-1").ljust(10)[:10]
	return bytes(v)

# INIT VOICE's sound
Op = [99] * 7 + [0] * 5 + [7 << 3, 0, 0, 2, 0]
Init = bytearray(Op * 6 + [99] * 4 + [50] * 4 + [0, 8, 35, 0, 0, 0, 1 | 3 << 4, 24])
Init[5 * 17 + 14] = 99

def dump(voices):
	data = b"".join(voices)
	assert len(data) == 4096
	return b"\xF0\x43\x00\x09\x20\x00" + data + bytes([-sum(data) & 127, 0xF7])

def bank(first, names=None):
	return dump([voice(first + i, names[i] if names else "SOUND %d" % (first + i)) for i in range(32)])

def single(n, name):
	p, v = voice(n, name), bytearray(155)
	for op in range(6):
		a, b = op * 21, op * 17
		v[a:a + 11] = p[b:b + 11]
		v[a + 11], v[a + 12] = p[b + 11] & 3, p[b + 11] >> 2 & 3
		v[a + 13], v[a + 20] = p[b + 12] & 7, p[b + 12] >> 3
		v[a + 14], v[a + 15] = p[b + 13] & 3, p[b + 13] >> 2 & 7
		v[a + 16], v[a + 17], v[a + 18], v[a + 19] = p[b + 14], p[b + 15] & 1, p[b + 15] >> 1, p[b + 16]
	v[126:134], v[134], v[135], v[136] = p[102:110], p[110], p[111] & 7, p[111] >> 3
	v[137:141], v[141], v[142], v[143] = p[112:116], p[116] & 1, p[116] >> 1 & 7, p[116] >> 4
	v[144:155] = p[117:128]
	return b"\xF0\x43\x00\x00\x01\x1B" + bytes(v) + bytes([-sum(v) & 127, 0xF7])

def put(path, data):
	path = lib + "/" + path
	os.makedirs(os.path.dirname(path), exist_ok=True)
	with open(path, "wb") as f:
		f.write(data)

os.makedirs(card + "/sysex/voice")
put("Bank 10.syx", bank(1000))
put("Bank 2.syx", bank(200))
put("Brass/loud.SYX", bank(300, ["LOUD %d" % i for i in range(32)]))
put("Brass/deep/lower.syx", bank(400))
put("Brass/deep/lower.ops.lua", b'return { [3] = { [1] = { wave = "W5" } }, [4] = 7 }')
# blank places; a sound there already, by another name; a name in odd bytes
odd = [voice(500 + i, "ODD %d" % i) for i in range(32)]
odd[1] = voice(501, "EMPTY")
odd[2] = voice(200, "brass 200")
odd[3] = voice(503, "A\x00\xE9\nB")
odd[4] = voice(504, "----------")
junk = bytearray(voice(201, "JUNK BITS"))
junk[11] |= 0x70; junk[110] |= 0x60; junk[116] |= 0
odd[5] = bytes(junk)
put("odd.syx", dump(odd))
# single voices, with other messages about them; two banks in one file; one without its end
put("singles.syx", b"\xF0\x7E\x00\x06\x01\xF7" + single(600, "SINGLE A") + b"\x00" + single(601, "SINGLE B") + b"\xF0\x43\x10\x01\x02\xF7")
put("two.syx", bank(700) + bank(740))
put("short.syx", bank(800)[:-2])
put("cut.syx", bank(850)[:2000])
put("nothing.syx", b"")
put("notes.txt", b"not a bank")
put("._Bank 2.syx", b"\0" * 200)
put("empty/deeper/notes.txt", b"nothing")

def zipped(name, files, method=zipfile.ZIP_DEFLATED, comment=b""):
	os.makedirs(lib, exist_ok=True)
	with zipfile.ZipFile(lib + "/" + name, "w", method) as z:
		for n, data in files:
			z.writestr(n, data)
		z.comment = comment
	return lib + "/" + name

zipped("Pack.zip", [("Pack/", b""), ("Pack/A/one.syx", bank(2000)), ("Pack/A/three.syx", bank(2100)),
	("Pack/B/two.syx", bank(2050)), ("Pack/readme.txt", b"hello"), ("__MACOSX/Pack/A/._one.syx", b"\0" * 174)],
	comment=b"a comment with PK\5\6 in it" + b"x" * 3000)
# (with one that is in folders in folders, past all sense: passed over)
zipped("Stored.zip", [("s.syx", bank(2200)), ("f/" * 20000 + "far.syx", bank(2250))], zipfile.ZIP_STORED)
p = zipped("Damaged.zip", [("d%d.syx" % i, bank(2300 + 40 * i)) for i in range(3)])
with open(p, "r+b") as f:		# (the second's data)
	with zipfile.ZipFile(p) as z:
		at = z.getinfo("d1.syx").header_offset + 30 + 6
	f.seek(at)
	f.write(b"\xFF" * 60)
with open(lib + "/Cut.zip", "wb") as f:
	f.write(open(p, "rb").read()[:900])
put("NoZip.zip", b"this is no zip" * 100)

# a library of its own: banks alike but for what their sidecars have
def at_waves(path, data):
	path = card + "/waves/sysex/library/" + path
	os.makedirs(os.path.dirname(path), exist_ok=True)
	with open(path, "wb") as f:
		f.write(data)
init = bytes(Init) + b"INIT VOICE"
alike = lambda name: dump([voice(900 + i, "T%s %d" % (name, i)) for i in range(30)] + [init, init[:118] + b"INIT 2    "])
at_waves("a.syx", alike("A"))
at_waves("b.syx", alike("B"))
at_waves("b.OPS.lua", b"""return { [3] = { [1] = { wave = "W5" } }, [4] = { [2] = { wave = "W5" } }, [5] = {}, [6] = { [1] = { wave = "nobody's" } },
  [31] = { [1] = { wave = "W3" } }, voices = { [7] = { ops_on = 62 }, [8] = { algorithm = 40 }, [9] = { ops_on = 63 } } }""")
at_waves("c.syx", alike("C"))
at_waves("c.ops.lua", b'return { [3] = { [1] = { wave = "W5" } } }')
with zipfile.ZipFile(card + "/waves/sysex/library/Z.zip", "w", zipfile.ZIP_DEFLATED) as z:
	z.writestr("in/d.syx", alike("D"))
	z.writestr("in/d.ops.lua", 'return { [2] = { [1] = { wave = "W7" } } }')

# a real collection, as Python counts it
if len(sys.argv) > 2:
	where = card + "/real/sysex/library"
	os.makedirs(where)
	with open(sys.argv[2], "rb") as f, open(where + "/all.zip", "wb") as g:
		g.write(f.read())
	total, sounds = 0, set()
	with zipfile.ZipFile(sys.argv[2]) as z:
		for i in z.infolist():
			if not i.filename.lower().endswith(".syx") or "__MACOSX" in i.filename:
				continue
			d = z.read(i)
			if len(d) != 4104 or d[0] != 0xF0:
				continue
			for k in range(32):
				q = bytearray(d[6 + 128 * k:134 + 128 * k])
				total += 1
				for op in range(6):
					q[op * 17 + 11] &= 15; q[op * 17 + 13] &= 31; q[op * 17 + 15] &= 63
				q[110] &= 31; q[111] &= 15
				name = re.sub(r"[^ -~]", " ", q[118:].decode("latin-1"))
				if re.fullmatch(r"[\s~_.-]*|\s*EMPTY\s*", name.upper()) or q[:118] == Init:
					continue
				sounds.add(bytes(b & 127 for b in q[:118]))
	with open(card + "/real/counts", "w") as f:
		f.write("%d %d\n" % (total, len(sounds)))
