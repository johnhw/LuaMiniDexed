// Host test of circle-ssd1306-changes.diff (ssd1306-test.sh): an SSD1306
// simulated from the I2C bytes (commands, their arguments, the column and
// page window, horizontal addressing), driven through Circle's CCharDevice
// and CSSD1306Device with random screen writes. Prints a hash of what the
// display shows after each step, then the bytes sent: the script runs it
// with Circle's driver and with the patched one, and compares.
//
// With "lossy": the first or second transfer of a write fails (a loose
// lead), then the same write again: a second display, whose transfers all
// arrive, must show the same.
//
// With "restart" (the patched driver, built with PATCHED): every character code
// on every row, then the display loses its power and the transfers meanwhile
// (HasFailed must say so), and a driver new to it: on again, showing the same as
// a display that was never away.
//
// Usage: ssd1306-test WIDTH HEIGHT STEPS SEED [lossy|restart]
#define private public		// (the frame buffer's size, below)
#include "ssd1306device.h"
#undef private
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <string>
#include <random>
unsigned long g_nDelayUs = 0;

struct Sim : CI2CMaster {
	unsigned long bytes = 0;
	int fail = 0;			// the transfer from now that fails (0: none)
	bool off = true, dead = false;	// switched off (as after power on); no power
	u8 ram[8][132];
	unsigned c0 = 0, c1 = 131, p0 = 0, p1 = 7, col = 0, page = 0;
	int pending = 0; u8 cmd = 0; u8 args[2]; int nargs = 0;
	Sim () { memset (ram, 0xA5, sizeof ram); }
	static int args_of (u8 c) {
		switch (c) {
		case 0x21: case 0x22: return 2;
		case 0x20: case 0x81: case 0x8D: case 0xA8: case 0xD3: case 0xD5:
		case 0xD9: case 0xDA: case 0xDB: return 1;
		default: return 0;
		}
	}
	void command (u8 b) {
		if (pending == 0) { cmd = b; nargs = 0; pending = args_of (b); if (pending == 0) done (); return; }
		args[nargs++] = b;
		if (--pending == 0) done ();
	}
	void done () {
		if (cmd == 0xAE) off = true; else if (cmd == 0xAF) off = false;
		if (cmd == 0x21) { c0 = args[0]; c1 = args[1]; col = c0; }
		else if (cmd == 0x22) { p0 = args[0] & 7; p1 = args[1] & 7; page = p0; }
		else if (cmd == 0x20 && args[0] != 0) { fprintf (stderr, "not horizontal addressing\n"); exit (2); }
	}
	void data (u8 b) {
		if (col < 132 && page < 8) ram[page][col] = b;
		if (++col > c1) { col = c0; if (++page > p1) page = p0; }
	}
	int Write (u8, const void *p, unsigned n) override {
		if (dead || (fail != 0 && --fail == 0)) return -1;
		bytes += 1 + n;
		const u8 *b = (const u8 *) p;
		unsigned i = 0;
		while (i < n) {
			u8 control = b[i++];
			if (control == 0x80) { if (i < n) command (b[i++]); }		// one command, more control bytes may follow
			else if (control == 0x00) { while (i < n) command (b[i++]); }
			else if (control == 0x40) { while (i < n) data (b[i++]); }
			else { fprintf (stderr, "control byte %02X\n", control); exit (2); }
		}
		return n;
	}
};

#ifdef PATCHED
// An SH1106: no windows; a page and a first column, then data to the page's end. 132 columns, of which the
// display shows 2 to 129. A command that it does not have is an error here (an SSD1306's arguments would
// be taken as commands)
struct Sim1106 : CI2CMaster {
	int fail = 0;
	bool off = true, supply = false;
	u8 ram[8][132];
	unsigned page = 0, col = 0;
	u8 waits = 0;			// the command whose argument comes next
	unsigned long bytes = 0;
	Sim1106 () { memset (ram, 0xA5, sizeof ram); }
	void command (u8 b) {
		if (waits) { if (waits == 0xAD) supply = b == 0x8B; waits = 0; return; }
		if (b <= 0x0F) col = (col & 0xF0) | b;
		else if (b <= 0x1F) col = (col & 0x0F) | (b & 0x0F) << 4;
		else if (b >= 0xB0 && b <= 0xB7) page = b & 7;
		else if (b == 0xAE || b == 0xAF) off = b == 0xAE;
		else if (b == 0x81 || b == 0xAD || b == 0xA8 || b == 0xD3 || b == 0xD5 || b == 0xD9 || b == 0xDA || b == 0xDB) waits = b;
		else if (!((b >= 0x40 && b <= 0x7F) || b == 0xA0 || b == 0xA1 || b == 0xA4 || b == 0xA6 || b == 0xC0 || b == 0xC8)) {
			fprintf (stderr, "%02X: no command of an SH1106\n", b);
			exit (2);
		}
	}
	int Write (u8, const void *p, unsigned n) override {
		if (fail != 0 && --fail == 0) return -1;
		bytes += 1 + n;
		const u8 *b = (const u8 *) p;
		for (unsigned i = 0; i < n;) {
			u8 control = b[i++];
			if (control == 0x80) command (b[i++]);
			else if (control == 0x00) while (i < n) command (b[i++]);
			else while (i < n) { if (col >= 132) { fprintf (stderr, "past the page's end\n"); exit (2); } ram[page][col++] = b[i++]; }
		}
		return n;
	}
};
#endif

static std::string text (std::mt19937 &rng, unsigned rows) {
	char esc[32]; snprintf (esc, sizeof esc, "\x1b[%u;%uH", 1 + rng () % rows, 1 + rng () % 14);
	std::string s = esc;
	for (int i = 0; i < 6; i++) s += (char) (' ' + rng () % 95);
	return s;
}

static int lossy (unsigned width, unsigned height, unsigned steps, std::mt19937 &rng) {
	Sim sim, good;
	CSSD1306Device a (width, height, &sim, 0x3C, false, false), b (width, height, &good, 0x3C, false, false);
	if (!a.Initialize () || !b.Initialize ()) return 2;
	a.Write ("\x1b[H\x1b[J\x1b[?25l", 12); b.Write ("\x1b[H\x1b[J\x1b[?25l", 12);
	for (unsigned k = 0; k < steps; k++) {
		std::string s = text (rng, height / 16);
		sim.fail = 1 + rng () % 2;
		a.Write (s.data (), s.size ());
		sim.fail = 0;
		a.Write (s.data (), s.size ());
		b.Write (s.data (), s.size ());
		for (unsigned p = 0; p < height / 8; p++) {
			if (memcmp (sim.ram[p], good.ram[p], width) != 0) {
				printf ("step %u: page %u is not what was written again\n", k, p);
				return 1;
			}
		}
	}
	return 0;
}

#ifdef PATCHED
static int restart (unsigned width, unsigned height, unsigned steps, std::mt19937 &rng) {
	Sim sim, good;
	const unsigned rows = height / 16;
	CSSD1306Device b (width, height, &good, 0x3C, false, false);
	b.Initialize (); b.Write ("\x1b[?25l\x1b" "d+", 9);
	for (unsigned k = 0; k < steps; k++) {
		CSSD1306Device a (width, height, &sim, 0x3C, false, false);
		a.Initialize (); a.Write ("\x1b[?25l\x1b" "d+", 9);
		std::string s = "\x1b[H";
		for (unsigned i = 0; i < 20 * rows; i++) s += (char) (' ' + rng () % (256 - ' '));
		a.Write (s.data (), s.size ()); b.Write (s.data (), s.size ());
		if (sim.off || a.HasFailed ()) { printf ("start %u: %s\n", k, sim.off ? "off" : "failed, but nothing was lost"); return 1; }
		for (unsigned p = 0; p < height / 8; p++) {
			if (memcmp (sim.ram[p], good.ram[p], width) != 0) { printf ("start %u: page %u differs\n", k, p); return 1; }
			bool any = false;
			for (unsigned c = 0; c < width; c++) any = any || sim.ram[p][c] != 0;
			if (!any) { printf ("start %u: page %u is empty\n", k, p); return 1; }
		}
		sim.dead = true;
		a.Write ("\x1b[1;1Hx", 7);
		sim.dead = false; sim.off = true;
		memset (sim.ram, rng (), sizeof sim.ram);
		if (!a.HasFailed ()) { printf ("start %u: transfers lost, not noticed\n", k); return 1; }
	}
	return 0;
}
#endif

#ifdef PATCHED
// The same writes to an SH1106 and to an SSD1306 (some of the first's lost on the way, then written
// again): they show the same
static int sh1106 (unsigned steps, std::mt19937 &rng) {
	Sim1106 sim;
	Sim good;
	CSSD1306Device wrong (128, 32, &sim, 0x3C, false, false, true);
	if (wrong.Initialize ()) { printf ("128x32 is not one\n"); return 1; }
	CSSD1306Device a (128, 64, &sim, 0x3C, false, false, true), b (128, 64, &good, 0x3C, false, false);
	if (!a.Initialize () || !b.Initialize ()) return 2;
	a.Write ("\x1b[H\x1b[J\x1b[?25l\x1b" "d+", 15); b.Write ("\x1b[H\x1b[J\x1b[?25l\x1b" "d+", 15);
	if (sim.off || !sim.supply) { printf ("not on\n"); return 1; }
	for (unsigned k = 0; k < steps; k++) {
		std::string s = text (rng, 4);
		if (k % 4 == 0) { sim.fail = 1 + rng () % 4; a.Write (s.data (), s.size ()); sim.fail = 0; }
		a.Write (s.data (), s.size ());
		b.Write (s.data (), s.size ());
		for (unsigned p = 0; p < 8; p++)
			if (memcmp (sim.ram[p] + 2, good.ram[p], 128) != 0) { printf ("step %u: page %u differs\n", k, p); return 1; }
	}
	printf ("bytes %lu\n", sim.bytes / steps);
	return 0;
}
#endif

int main (int argc, char **argv) {
	unsigned width = atoi (argv[1]), height = atoi (argv[2]), steps = atoi (argv[3]);
	// (a frame past its buffer stays inside the object: no sanitizer sees it)
	if (width * height / 8 > sizeof CSSD1306Device::TFrameBufferUpdatePacket::FrameBuffer) {
		fprintf (stderr, "%ux%u: more than the frame buffer holds\n", width, height);
		return 2;
	}
	std::mt19937 rng (atoi (argv[4]));
#ifdef PATCHED
	if (argc > 5 && strcmp (argv[5], "sh1106") == 0) return sh1106 (steps, rng);
	if (argc > 5 && strcmp (argv[5], "restart") == 0) return restart (width, height, steps, rng);
#endif
	if (argc > 5) return lossy (width, height, steps, rng);
	Sim sim;
	CSSD1306Device oled (width, height, &sim, 0x3C, false, false);
	if (!oled.Initialize ()) { fprintf (stderr, "not initialized\n"); return 2; }
	auto put = [&] (const std::string &s) { oled.Write (s.data (), s.size ()); };
	put ("\x1b[H\x1b[J"); put ("\x1b[?25l\x1b" "d+");
	unsigned long start = sim.bytes;
	unsigned cols = 20, rows = height / 16;
	for (unsigned k = 0; k < steps; k++) {
		unsigned op = rng () % 100; std::string s;
		if (op < 75) {
			unsigned r = rng () % rows, c = rng () % cols, n = 1 + rng () % 6;
			char esc[32]; snprintf (esc, sizeof esc, "\x1b[%u;%uH", r + 1, c + 1); s = esc;
			for (unsigned i = 0; i < n; i++) s += (char) (' ' + rng () % 95);
		} else if (op < 82) s = "\x1b[H\x1b[J";
		else if (op < 90) { char esc[32]; snprintf (esc, sizeof esc, "\x1b[%u;%uH\x1b[K", 1 + rng () % rows, 1 + rng () % cols); s = esc; }
		else if (op < 95) s = "\x1b[1;1H";				// a write that changes nothing
		else { s = "ab\ncd\r\n"; for (unsigned i = 0; i < cols + 3; i++) s += (char) ('A' + rng () % 26); }
		put (s);
		unsigned long h = 1469598103u;
		for (unsigned p = 0; p < height / 8; p++) for (unsigned c = 0; c < width; c++) h = (h ^ sim.ram[p][c]) * 16777619u;
		printf ("%u %08lx\n", k, h & 0xFFFFFFFF);
	}
	printf ("bytes %lu\n", (sim.bytes - start) / steps);
	return 0;
}
