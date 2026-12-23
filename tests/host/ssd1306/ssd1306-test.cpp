// Host test of circle-ssd1306-changes.diff (ssd1306-test.sh): an SSD1306
// simulated from the I2C bytes (commands, their arguments, the column and
// page window, horizontal addressing), driven through Circle's CCharDevice
// and CSSD1306Device with random screen writes. Prints a hash of what the
// display shows after each step, then the bytes sent: the script runs it
// with Circle's driver and with the patched one, and compares.
//
// Usage: ssd1306-test WIDTH HEIGHT STEPS SEED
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
		if (cmd == 0x21) { c0 = args[0]; c1 = args[1]; col = c0; }
		else if (cmd == 0x22) { p0 = args[0] & 7; p1 = args[1] & 7; page = p0; }
		else if (cmd == 0x20 && args[0] != 0) { fprintf (stderr, "not horizontal addressing\n"); exit (2); }
	}
	void data (u8 b) {
		if (col < 132 && page < 8) ram[page][col] = b;
		if (++col > c1) { col = c0; if (++page > p1) page = p0; }
	}
	int Write (u8, const void *p, unsigned n) override {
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

int main (int argc, char **argv) {
	unsigned width = atoi (argv[1]), height = atoi (argv[2]), steps = atoi (argv[3]);
	// (a frame past its buffer stays inside the object: no sanitizer sees it)
	if (width * height / 8 > sizeof CSSD1306Device::TFrameBufferUpdatePacket::FrameBuffer) {
		fprintf (stderr, "%ux%u: more than the frame buffer holds\n", width, height);
		return 2;
	}
	std::mt19937 rng (atoi (argv[4]));
	Sim sim;
	CSSD1306Device oled (width, height, &sim, 0x3C, false, false);
	if (!oled.Initialize ()) { fprintf (stderr, "not initialized\n"); return 2; }
	auto put = [&] (const std::string &s) { oled.Write (s.data (), s.size ()); };
	put ("\x1b[H\x1b[J"); put ("\x1b[?25l\x1b" "d+");
	unsigned long start = sim.bytes;
	unsigned cols = 20, rows = 2;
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
