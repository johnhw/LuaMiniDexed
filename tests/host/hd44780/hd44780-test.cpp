// Host test of circle-hd44780-fast.diff (hd44780-test.sh): a PCF8574 and an
// HD44780 simulated from the I2C bytes, driven through Circle's CCharDevice
// and CHD44780Device with random screen writes. Prints a hash of what the
// display shows (its DDRAM through the rows' addresses, and its font memory)
// after each step, then a line of timings: the script runs it with Circle's
// driver and with the patched one, and compares.
//
// With "lossy": one transfer of each run of characters is lost (a loose
// lead): each cell must then hold what it held or its new character, never
// another's; and the same run again must put it right.
//
// With "restart" (the patched driver, built with PATCHED): a display left in any
// state (after power on, in use, a transfer cut at any byte), then a driver new
// to it, as after a restart that left the display its power: what it then writes
// must show. And HasFailed must tell a transfer that was not taken.
//
// Usage: hd44780-test COLUMNS ROWS STEPS SEED [lossy|restart]
#include "hd44780device.h"
#include <stdio.h>
#include <string.h>
#include <string>
#include <random>
unsigned long g_nDelayUs = 0;

struct Sim : CI2CMaster {
	double bus_us = 0; unsigned long transfers = 0, bytes = 0;
	int fail = 0;			// the transfer from now that is lost (0: none)
	unsigned cut = 0;		// ... after so many of its bytes
	bool en = false, mode8 = true, two_lines = false, have_high = false, cgram = false;
	u8 high = 0, ac = 0; u8 ddram[128]; u8 cg[64];
	double last_done = -1e9, min_gap = 1e9, clear_gap = 1e9; bool last_clear = false;
	unsigned long instr = 0;
	Sim () { memset (ddram, ' ', sizeof ddram); }
	double now () { return bus_us + g_nDelayUs; }
	void incr () {
		if (cgram) { ac = (ac + 1) & 0x3F; return; }
		ac++;
		if (two_lines) { if (ac == 0x28) ac = 0x40; else if (ac == 0x68) ac = 0; }
		else if (ac == 0x50) ac = 0;
	}
	void exec (u8 v, bool rs, double t) {
		double gap = t - last_done;
		if (last_clear) { if (gap < clear_gap) clear_gap = gap; }
		else if (instr && gap < min_gap) min_gap = gap;
		instr++;
		last_clear = false;
		if (rs) { if (cgram) cg[ac] = v; else ddram[ac & 0x7F] = v; incr (); }
		else if (v & 0x80) { ac = v & 0x7F; cgram = false; }
		else if (v & 0x40) { ac = v & 0x3F; cgram = true; }
		else if (v & 0x20) { mode8 = v & 0x10; two_lines = v & 0x08; }
		else if (v == 0x01) { memset (ddram, ' ', sizeof ddram); ac = 0; cgram = false; last_clear = true; }
		last_done = t;
	}
	void latch (u8 b, double t) {
		u8 nib = b >> 4; bool rs = b & 1;
		if (mode8) { exec (nib << 4, rs, t); return; }
		if (!have_high) { high = nib; have_high = true; return; }
		have_high = false; exec ((high << 4) | nib, rs, t);
	}
	int Write (u8, const void *p, unsigned n) override {
		bool bFail = fail != 0 && --fail == 0;
		if (bFail) n = cut < n ? cut : n;
		transfers++; bytes += n;
		double start = now ();
		const u8 *b = (const u8 *) p;
		for (unsigned i = 0; i < n; i++) {
			double t = start + (2 + i) * 22.5;	// at 400 kHz: the address, then each byte
			bool e = b[i] & 4;
			if (en && !e) latch (b[i], t);
			en = e;
		}
		bus_us += (1 + n) * 22.5 + 5;		// + start/stop and the driver's own time
		return bFail ? -1 : (int) n;
	}
};

static unsigned addr (unsigned x, unsigned y, unsigned cols) {
	static const unsigned base[] = { 0, 0x40, 0, 0x40 };
	return base[y] + x + (y >= 2 ? cols : 0);
}

static int lossy (unsigned cols, unsigned rows, unsigned steps, std::mt19937 &rng) {
	Sim sim;
	CHD44780Device lcd (&sim, 0x27, cols, rows);
	lcd.Initialize ();
	lcd.Write ("\x1b[H\x1b[J\x1b[?25l", 12);
	std::string shown (cols * rows, ' ');
	auto check = [&] (unsigned k, const std::string &now) {
		for (unsigned i = 0; i < cols * rows; i++) {
			char c = sim.ddram[addr (i % cols, i / cols, cols)];
			if (c == now[i] || c == shown[i]) continue;
			printf ("step %u: column %u, row %u: '%c' (was '%c', written '%c')\n",
				k, i % cols, i / cols, c, shown[i], now[i]);
			return false;
		}
		return true;
	};
	for (unsigned k = 0; k < steps; k++) {
		unsigned r = rng () % rows, c = rng () % (cols - 1), n = 1 + rng () % (cols - c - 1);
		char esc[32]; snprintf (esc, sizeof esc, "\x1b[%u;%uH", r + 1, c + 1);
		std::string s = esc, now = shown;
		for (unsigned i = 0; i < n; i++) now[r * cols + c + i] = '!' + rng () % 94;
		s += now.substr (r * cols + c, n);
		sim.fail = 1 + rng () % (n + 2);
		lcd.Write (s.data (), s.size ());
		sim.fail = 0;
		if (!check (k, now)) return 1;
		lcd.Write (s.data (), s.size ());
		shown = now;
		if (!check (k, now)) return 1;
	}
	return 0;
}

#ifdef PATCHED
static int restart (unsigned cols, unsigned rows, unsigned steps, std::mt19937 &rng) {
	Sim sim;
	for (unsigned k = 0; k < steps; k++) {
		// (never deleted: its destructor would put the display back into 8-bit mode)
		CHD44780Device *lcd = new CHD44780Device (&sim, 0x27, cols, rows);
		lcd->Initialize ();
		std::string s = "\x1b[H\x1b[J\x1b[?25l\x1b" "d+\x1b[H", now;
		for (unsigned i = 0; i < cols * rows; i++) now += (char) ('!' + rng () % 94);
		s += now;
		lcd->Write (s.data (), s.size ());
		for (unsigned i = 0; i < cols * rows; i++) {
			char c = sim.ddram[addr (i % cols, i / cols, cols)];
			if (c == now[i]) continue;
			printf ("start %u: column %u, row %u: '%c', written '%c'\n", k, i % cols, i / cols, c, now[i]);
			return 1;
		}
		if (lcd->HasFailed ()) { printf ("start %u: failed, but nothing was lost\n", k); return 1; }
		switch (rng () % 3) {
		case 0:			// its power went
			sim.mode8 = true; sim.have_high = sim.cgram = sim.two_lines = false; sim.ac = 0;
			memset (sim.ddram, 0xFF, sizeof sim.ddram);
			break;
		case 1:			// a transfer cut
			sim.fail = 1 + rng () % 6; sim.cut = rng () % 4;
			lcd->Write ("\x1b[1;1HABCDEFG", 13);
			sim.fail = 0;
			if (!lcd->HasFailed ()) { printf ("start %u: a transfer lost, not noticed\n", k); return 1; }
			break;
		}
	}
	return 0;
}
#endif

int main (int argc, char **argv) {
	unsigned cols = atoi (argv[1]), rows = atoi (argv[2]), steps = atoi (argv[3]);
	std::mt19937 rng (atoi (argv[4]));
#ifdef PATCHED
	if (argc > 5 && strcmp (argv[5], "restart") == 0) return restart (cols, rows, steps, rng);
#endif
	if (argc > 5) return lossy (cols, rows, steps, rng);
	Sim sim;
	CHD44780Device lcd (&sim, 0x27, cols, rows);
	lcd.Initialize ();
	auto put = [&] (const std::string &s) { lcd.Write (s.data (), s.size ()); };
	put ("\x1b[H\x1b[J"); put ("\x1b[?25l\x1b" "d+");
	double t0 = sim.now (); unsigned long chars = 0;
	for (unsigned k = 0; k < steps; k++) {
		unsigned op = rng () % 100; std::string s;
		if (op < 70) {
			unsigned r = rng () % rows, c = rng () % cols, n = 1 + rng () % cols;
			char esc[32]; snprintf (esc, sizeof esc, "\x1b[%u;%uH", r + 1, c + 1); s = esc;
			for (unsigned i = 0; i < n; i++) s += (char) (' ' + rng () % 95);
			chars += n;
		} else if (op < 78) s = "\x1b[H\x1b[J";
		else if (op < 84) {
			u8 font[8]; for (auto &f : font) f = rng () & 0x1F;
			lcd.DefineCharFont ((char) (0x80 + rng () % 8), font);
			char esc[32]; snprintf (esc, sizeof esc, "\x1b[%u;1H", 1 + rng () % rows); s = esc;
			for (int i = 0; i < 8; i++) s += (char) (0x80 + i);
		} else if (op < 90) { char esc[32]; snprintf (esc, sizeof esc, "\x1b[%u;%uH\x1b[K", 1 + rng () % rows, 1 + rng () % cols); s = esc; }
		else { s = "ab\ncd\r\n"; for (unsigned i = 0; i < cols + 3; i++) s += (char) ('A' + rng () % 26); }
		put (s);
		unsigned long h = 1469598103u;
		for (unsigned y = 0; y < rows; y++) for (unsigned x = 0; x < cols; x++) h = (h ^ sim.ddram[addr (x, y, cols)]) * 16777619u;
		for (int i = 0; i < 64; i++) h = (h ^ sim.cg[i]) * 16777619u;
		printf ("%u %08lx\n", k, h & 0xFFFFFFFF);
	}
	double us = sim.now () - t0;
	// us a character, the least time between instructions, and after a clear
	printf ("timing %.0f %.1f %.0f\n", us / chars, sim.min_gap, sim.clear_gap);
	return 0;
}
