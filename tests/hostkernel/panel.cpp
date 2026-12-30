// panel.cpp: the simulated Pi's hardware in the host kernel (tests/hostkernel/run.sh -I, docker/mdx sim):
// pins that the knobs drive; an I2C bus with an HD44780 LCD on its backpack, an SSD1306 OLED and HT16K33s, each
// decoded from what Circle's driver sends and drawn on this terminal when it changes; keys that turn the
// knobs and press their switches, and play notes on the serial MIDI input; the sound written to a WAV file.
// What the kernel does with them is the Pi's own code: the encoder's interrupts, the buttons' debounce, the
// display's driver, the MIDI parser.
//
// In the environment (run.sh -I sets the first):
//   HOST_PANEL=1   all this; without it (the tests) the bus answers nothing and no key is taken
//   HOST_KNOBS     the knobs' clock,data,switch pins: default "5,6,13 12,16,26", the release's
//                  (hwconfig/luaminidexed.lua); the first is the menu's
//   HOST_I2C       what is on the bus: default "lcd:27 oled:3c" (hex addresses)
//                  add "seven:70 alpha:71" for two HT16K33 boards, addresses 70 to 77
//   HOST_LCD       the LCD's columns and rows: default 16x2
//   HOST_MIDI      a UDP port of 127.0.0.1 that is the far end of the serial MIDI, as a MIDI interface with both cables
//                  has it: a datagram there is MIDI in, and MIDI out goes to the port after it. For a program that has
//                  MIDI: tools/lua-sysex.py --port udp:127.0.0.1:PORT:PORT+1, the patch editor (patch_editor/tests/hands.mjs)
//   HOST_WAV       a file for the sound (16 bits, stereo, the rate set): sound.device is the null one here
//
// Licence: GPL 3, as MiniDexed. Ours.
// (this computer's sockets first, as in hostnet.cpp)
#include <arpa/inet.h>
#include <netinet/in.h>
#include <sys/socket.h>
#include "host.h"
#include "segment-wiring.h"
#include <circle/gpiopin.h>
#include <circle/i2cmaster.h>
#include <circle/serial.h>
#include <circle/logger.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <fcntl.h>
#include <unistd.h>

static bool s_bPanel = false;
static u64 s_nNow = 0;

// ------------------------------------------------------------------ the pins
// Each reads what the code drives it to, or what a knob drives it to, or its pull. A change that a knob
// makes calls the pin's interrupt handler, if one is connected for that edge
static struct { bool bOut, bHigh, bPull; int nKnob; CGPIOPin *pIRQ; } s_Pin[64];
static unsigned Level (unsigned n)
{
	if (n >= 64) return 0;
	auto &P = s_Pin[n];
	return P.bOut ? P.bHigh : P.nKnob >= 0 ? P.nKnob : P.bPull;
}
static bool Fires (TGPIOInterrupt I, bool bHigh)
{
	switch (I)
	{
	case GPIOInterruptOnRisingEdge: case GPIOInterruptOnAsyncRisingEdge: case GPIOInterruptOnHighLevel: return bHigh;
	case GPIOInterruptOnFallingEdge: case GPIOInterruptOnAsyncFallingEdge: case GPIOInterruptOnLowLevel: return !bHigh;
	default: return false;
	}
}
static void Drive (unsigned n, int nLevel)		// (-1: let go)
{
	unsigned nWas = Level (n);
	s_Pin[n].nKnob = nLevel;
	unsigned nNow = Level (n);
	CGPIOPin *p = s_Pin[n].pIRQ;
	if (nNow != nWas && p != 0 && p->m_pHandler != 0 && (Fires (p->m_Interrupt, nNow) || Fires (p->m_Interrupt2, nNow)))
	{
		(*p->m_pHandler) (p->m_pParam);
	}
}
static struct TPinsInit { TPinsInit () { for (auto &P : s_Pin) P.nKnob = -1; } } s_PinsInit;

CGPIOPin::CGPIOPin (unsigned n, TGPIOMode m, CGPIOManager *) : m_nPin (n), m_Mode (m), m_nValue (0), m_pHandler (0) { SetMode (m); }
CGPIOPin::CGPIOPin (void) : m_nPin (63), m_pHandler (0) {}
CGPIOPin::~CGPIOPin (void) { if (s_Pin[m_nPin & 63].pIRQ == this) s_Pin[m_nPin & 63].pIRQ = 0; }
void CGPIOPin::SetMode (TGPIOMode m, boolean)
{
	m_Mode = m;
	auto &P = s_Pin[m_nPin & 63];
	P.bOut = m == GPIOModeOutput;
	if (m == GPIOModeInputPullUp) P.bPull = true;
	if (m == GPIOModeInputPullDown || m == GPIOModeInput) P.bPull = false;
}
void CGPIOPin::SetPullMode (TGPIOPullMode m) { s_Pin[m_nPin & 63].bPull = m == GPIOPullModeUp; }
void CGPIOPin::Write (unsigned v) { s_Pin[m_nPin & 63].bHigh = v != 0; }
unsigned CGPIOPin::Read (void) const { return Level (m_nPin); }
u32 CGPIOPin::ReadAll (void) { u32 n = 0; for (unsigned i = 0; i < 28; i++) n |= Level (i) << i; return n; }
void CGPIOPin::ConnectInterrupt (TGPIOInterruptHandler *p, void *q, boolean b)
{
	m_pHandler = p; m_pParam = q; m_bAutoAck = b;
	m_Interrupt = m_Interrupt2 = GPIOInterruptUnknown;
	s_Pin[m_nPin & 63].pIRQ = this;
}
void CGPIOPin::DisconnectInterrupt (void) { m_pHandler = 0; if (s_Pin[m_nPin & 63].pIRQ == this) s_Pin[m_nPin & 63].pIRQ = 0; }
void CGPIOPin::EnableInterrupt (TGPIOInterrupt I) { m_Interrupt = I; }
void CGPIOPin::EnableInterrupt2 (TGPIOInterrupt I) { m_Interrupt2 = I; }
void CGPIOPin::DisableInterrupt (void) { m_Interrupt = GPIOInterruptUnknown; }
void CGPIOPin::DisableInterrupt2 (void) { m_Interrupt2 = GPIOInterruptUnknown; }
void CGPIOPin::AcknowledgeInterrupt (void) {}

// ------------------------------------------------------------- the LCD: HD44780 on a PCF8574 backpack
// The expander's byte: P0 RS, P1 RW, P2 E, P3 the backlight, P4-P7 D4-D7. The HD44780 takes the data
// lines as E falls; at power on it takes 8 bits at a time, until a function set says 4
static struct
{
	bool bThere, b4Bit, bHalf, bOn, bLight, bCGRAM, bDirty;
	u8 uchLast, uchHigh, uchAddress, DDRAM[128];
	unsigned nColumns, nRows;
	u64 nChanged;
} s_LCD;

static void LCDByte (u8 uchByte, bool bData)
{
	auto &L = s_LCD;
	if (bData)
	{
		if (!L.bCGRAM) { L.DDRAM[L.uchAddress & 0x7F] = uchByte; L.bDirty = true; }
		L.uchAddress = (L.uchAddress + 1) & 0x7F;
	}
	else if (uchByte & 0x80) { L.uchAddress = uchByte & 0x7F; L.bCGRAM = false; }
	else if (uchByte & 0x40) { L.bCGRAM = true; }
	else if (uchByte & 0x20) { L.b4Bit = !(uchByte & 0x10); L.bHalf = false; }
	else if (uchByte & 0x08) { L.bOn = uchByte & 0x04; L.bDirty = true; }
	else if (uchByte & 0x02) { L.uchAddress = 0; L.bCGRAM = false; }
	else if (uchByte & 0x01) { memset (L.DDRAM, ' ', sizeof L.DDRAM); L.uchAddress = 0; L.bCGRAM = false; L.bDirty = true; }
	if (L.bDirty) L.nChanged = s_nNow;
}

static void LCDWrite (const u8 *p, unsigned n)
{
	auto &L = s_LCD;
	for (unsigned i = 0; i < n; i++)
	{
		u8 b = p[i];
		if ((b & 8) != (L.uchLast & 8)) { L.bLight = b & 8; L.bDirty = true; L.nChanged = s_nNow; }
		if ((L.uchLast & 4) && !(b & 4) && !(L.uchLast & 2))		// (E falls, writing)
		{
			u8 uchNibble = L.uchLast & 0xF0;
			bool bData = L.uchLast & 1;
			if (!L.b4Bit) LCDByte (uchNibble, bData);
			else if (!L.bHalf) { L.uchHigh = uchNibble; L.bHalf = true; }
			else { L.bHalf = false; LCDByte (L.uchHigh | uchNibble >> 4, bData); }
		}
		L.uchLast = b;
	}
}

// The ROM's characters (A00, the usual one) as this terminal's: ASCII but for ¥ and the arrows, the
// katakana as JIS X 0201 has them, then Greek and signs; the 8 of the user's (CGRAM) as a shade
static const char *const Upper[32] = { "α", "ä", "β", "ε", "μ", "σ", "ρ", "g", "√", "¹", "j", "ˣ", "¢", "£", "ñ", "ö",
	"p", "q", "θ", "∞", "Ω", "ü", "Σ", "π", "x", "y", "千", "万", "円", "÷", " ", "█" };
static void PutChar (u8 c)
{
	if (c < 0x10) fputs ("▒", stdout);
	else if (c == 0x5C) fputs ("¥", stdout);
	else if (c == 0x7E) fputs ("→", stdout);
	else if (c == 0x7F) fputs ("←", stdout);
	else if (c >= 0x20 && c < 0x7E) putchar (c);
	else if (c >= 0xA1 && c <= 0xDF) { unsigned u = 0xFF61 + c - 0xA1; printf ("%c%c%c", 0xE0 | u >> 12, 0x80 | (u >> 6 & 0x3F), 0x80 | (u & 0x3F)); }
	else if (c >= 0xE0) fputs (Upper[c - 0xE0], stdout);
	else putchar (' ');
}

static void Rule (const char *pLeft, unsigned n, const char *pRight, const char *pNote)
{
	fputs (pLeft, stdout);
	while (n--) fputs ("─", stdout);
	printf ("%s%s\n", pRight, pNote);
}

static void LCDDraw (void)
{
	auto &L = s_LCD;
	static const u8 RowStart[4] = { 0x00, 0x40, 0x14, 0x54 };
	Rule ("┌", L.nColumns, "┐", !L.bOn ? " (display off)" : !L.bLight ? " (backlight off)" : "");
	for (unsigned r = 0; r < L.nRows && r < 4; r++)
	{
		fputs ("│", stdout);
		u8 uchStart = L.nColumns == 16 && r >= 2 ? (r == 2 ? 0x10 : 0x50) : RowStart[r];
		for (unsigned c = 0; c < L.nColumns; c++) PutChar (L.bOn ? L.DDRAM[(uchStart + c) & 0x7F] : ' ');
		fputs ("│\n", stdout);
	}
	Rule ("└", L.nColumns, "┘", "");
}

// ------------------------------------------------------------- the OLED: SSD1306 (or SH1106)
// The control byte: 0x00 commands follow, 0x80 one command, 0x40 data follow, 0xC0 one data byte. Its
// memory: 8 pages of 132 columns, each byte 8 rows. Written in the horizontal mode within a window
// (SSD1306: Circle's driver), or a page at a time from a column (SH1106, which shows columns 2 to 129)
static struct
{
	bool bThere, bOn, bInvert, bFlipX, bFlipY, bHorizontal, bSH1106, bDirty, bWritten;
	u8 RAM[8][132];
	unsigned nRows, nPage, nColumn, nC0, nC1, nP0, nP1;
	u8 Command[8]; unsigned nCommand;
	u64 nChanged;
} s_OLED = { false, false, false, false, false, false, false, false, false, {}, 64, 0, 0, 0, 127, 0, 7 };

static unsigned Arguments (u8 c)
{
	switch (c)
	{
	case 0x20: case 0x81: case 0x8D: case 0xA8: case 0xAD: case 0xD3: case 0xD5: case 0xD9: case 0xDA: case 0xDB: return 1;
	case 0x21: case 0x22: case 0xA3: return 2;
	case 0x29: case 0x2A: return 5;
	case 0x26: case 0x27: return 6;
	default: return 0;
	}
}

static void OLEDCommand (const u8 *C)
{
	auto &O = s_OLED;
	u8 c = C[0];
	if (c == 0x20) O.bHorizontal = C[1] == 0;
	else if (c == 0x21) { O.nC0 = O.nColumn = C[1] & 0x7F; O.nC1 = C[2] & 0x7F; O.bHorizontal = true; }
	else if (c == 0x22) { O.nP0 = O.nPage = C[1] & 7; O.nP1 = C[2] & 7; }
	else if (c == 0xA8) O.nRows = C[1] + 1 > 64 ? 64 : C[1] + 1;
	else if (c == 0xAE || c == 0xAF) O.bOn = c == 0xAF;
	else if (c == 0xA6 || c == 0xA7) O.bInvert = c == 0xA7;
	else if (c == 0xA0 || c == 0xA1) O.bFlipX = c == 0xA0;
	else if (c == 0xC0 || c == 0xC8) O.bFlipY = c == 0xC0;
	else if (c >= 0xB0 && c <= 0xB7) { O.nPage = c & 7; O.bHorizontal = false; O.bSH1106 = true; }
	else if (c < 0x10) O.nColumn = (O.nColumn & 0xF0) | c;
	else if (c < 0x20) O.nColumn = (O.nColumn & 0x0F) | (c & 0x0F) << 4;
	else return;
	O.bDirty = true; O.nChanged = s_nNow;
}

static void OLEDData (u8 d)
{
	auto &O = s_OLED;
	O.RAM[O.nPage & 7][O.nColumn % 132] = d;
	O.bDirty = true; O.nChanged = s_nNow;
	if (!O.bHorizontal) { O.nColumn++; return; }
	if (O.nColumn++ < O.nC1) return;
	O.nColumn = O.nC0;
	O.nPage = O.nPage >= O.nP1 ? O.nP0 : O.nPage + 1;
}

static void OLEDWrite (const u8 *p, unsigned n)
{
	auto &O = s_OLED;
	O.bWritten = true;
	for (unsigned i = 0; i < n; )
	{
		u8 uchControl = p[i++];
		bool bOne = uchControl & 0x80, bData = uchControl & 0x40;
		for (; i < n; )
		{
			if (bData) OLEDData (p[i++]);
			else
			{
				O.Command[O.nCommand++] = p[i++];
				if (O.nCommand > Arguments (O.Command[0])) { OLEDCommand (O.Command); O.nCommand = 0; }
			}
			if (bOne) break;
		}
	}
}

static bool OLEDPixel (unsigned x, unsigned y)
{
	auto &O = s_OLED;
	if (O.bFlipX) x = 127 - x;
	if (O.bFlipY) y = O.nRows - 1 - y;
	bool b = O.RAM[y / 8][x + (O.bSH1106 ? 2 : 0)] >> (y % 8) & 1;
	return b != O.bInvert;
}

static void OLEDDraw (void)		// (in Braille's dots, 2 by 4 to a cell)
{
	auto &O = s_OLED;
	static const u8 Dot[4][2] = { { 0x01, 0x08 }, { 0x02, 0x10 }, { 0x04, 0x20 }, { 0x40, 0x80 } };
	Rule ("┌", 64, "┐", O.bOn ? "" : " (display off)");
	for (unsigned y = 0; y < O.nRows; y += 4)
	{
		fputs ("│", stdout);
		for (unsigned x = 0; x < 128; x += 2)
		{
			unsigned u = 0x2800;
			for (unsigned dy = 0; dy < 4; dy++) for (unsigned dx = 0; dx < 2; dx++)
				if (O.bOn && OLEDPixel (x + dx, y + dy)) u |= Dot[dy][dx];
			printf ("%c%c%c", 0xE0 | u >> 12, 0x80 | (u >> 6 & 0x3F), 0x80 | (u & 0x3F));
		}
		fputs ("│\n", stdout);
	}
	Rule ("└", 64, "┘", "");
}

// ------------------------------------------------------------- HT16K33 backpacks
// Model the commands the driver sends. The pointer walks the 16 bytes
// of display RAM, including the unused high bytes on a seven-segment board.
struct TBackpack
{
	bool bThere, bAlpha, bRunning, bOn, bDirty;
	unsigned nPointer, nBrightness;
	u8 RAM[16];
};
static TBackpack s_Backpacks[8];

static void SegmentWrite (TBackpack &B, const u8 *p, unsigned n)
{
	if (!n) return;
	unsigned cmd = p[0];
	switch (cmd >> 4)
	{
	case 0:
		B.nPointer = cmd;
		if (n == 1) return;
		for (unsigned i = 1; i < n; i++) B.RAM[B.nPointer++ % 16] = p[i];
		break;
	case 2: B.bRunning = cmd & 1; break;
	case 8: B.bOn = cmd & 1; break;
	case 14: B.nBrightness = cmd & 15; break;
	default: return;
	}
	B.bDirty = true;
}

// Draw the actual bars, including a script's own glyphs. A..F run
// clockwise from the top. The alpha's centre bar is in two halves.
static void SegmentDraw (const TBackpack &B, unsigned a)
{
	const auto &W = B.bAlpha ? s_alpha : s_seven;
	bool bLit = B.bRunning && B.bOn;
	auto word = [&B, bLit] (unsigned i) -> unsigned
	{
		return bLit ? B.RAM[2*i] | B.RAM[2*i+1] << 8 : 0;
	};
	printf ("HT16K33 0x%02X %s brightness %u%s\n", a, B.bAlpha ? "alpha" : "seven",
		B.nBrightness, bLit ? "" : " (off)");
	for (unsigned y = 0; y < 5; y++)
	{
		fputs ("│", stdout);
		for (unsigned i = 0; i < 4; i++)
		{
			if (W.ColonMask && i == W.ColonAfter)
				putchar ((word (W.ColonWord) & W.ColonMask) && (y == 1 || y == 3) ? '.' : ' ');
			unsigned m = word (W.Word[i]);
			if (y == 0 || y == 4)
			{
				fputs (m & (y ? W.D : W.A) ? " ─── " : "     ", stdout);
			}
			else if (y == 2)
			{
				bool left = m & W.G, right = m & W.H;
				printf (" %s%s%s ", left ? "─" : " ", left || right ? "─" : " ", right ? "─" : " ");
			}
			else
			{
				bool top = y == 1;
				printf ("%s%s%s%s%s", m & (top ? W.F : W.E) ? "│" : " ",
					m & (top ? W.I : W.L) ? (top ? "╲" : "╱") : " ",
					m & (top ? W.J : W.M) ? "│" : " ",
					m & (top ? W.K : W.N) ? (top ? "╱" : "╲") : " ",
					m & (top ? W.B : W.C) ? "│" : " ");
			}
			putchar (y == 4 && (m & W.P) ? '.' : ' ');
		}
		fputs ("│\n", stdout);
	}
}

static void Redraw (void)
{
	s_LCD.bDirty = s_OLED.bDirty = true;
	for (auto &B : s_Backpacks) if (B.bThere) B.bDirty = true;
}

// ------------------------------------------------------------- the bus
static u8 s_uchLCD = 0x27, s_uchOLED = 0x3C;
static int Device (u8 a)
{
	if (!s_bPanel) return 0;
	if (s_LCD.bThere && a == s_uchLCD) return 1;
	if (s_OLED.bThere && a == s_uchOLED) return 2;
	return a >= 0x70 && a <= 0x77 && s_Backpacks[a-0x70].bThere ? 3 : 0;
}
static const int NoAnswer = -I2C_MASTER_ERROR_NACK;
int CI2CMaster::Write (u8 a, const void *p, unsigned n)
{
	switch (Device (a))
	{
	case 1: LCDWrite ((const u8 *) p, n); return n;
	case 2: OLEDWrite ((const u8 *) p, n); return n;
	case 3: SegmentWrite (s_Backpacks[a-0x70], (const u8 *) p, n); return n;
	default: return s_bPanel ? NoAnswer : 0;	// (no panel: as the stub that this stands for)
	}
}
int CI2CMaster::Read (u8 a, void *p, unsigned n)
{
	if (!Device (a)) return s_bPanel ? NoAnswer : 0;
	if (Device (a) == 3)
	{
		auto &B = s_Backpacks[a-0x70];
		for (unsigned i = 0; i < n; i++) ((u8 *) p)[i] = B.RAM[B.nPointer++ % 16];
		return n;
	}
	memset (p, Device (a) == 1 ? s_LCD.uchLast : 0, n);	// (the expander reads its pins; the OLED, its status: on)
	return n;
}
int CI2CMaster::WriteReadRepeatedStart (u8 a, const void *pWrite, unsigned nWrite, void *pRead, unsigned nRead)
{
	int r = Write (a, pWrite, nWrite);
	return r < 0 ? r : Read (a, pRead, nRead);
}

// ------------------------------------------------------------- the UART: serial MIDI's, which the keyboard's notes and HOST_MIDI's come in on
// (no panel: it does not start, as the stub that it stands for)
static u8 s_UART[4096];
static unsigned s_nUART = 0;
static int s_nWire = -1;		// (HOST_MIDI's socket)
static sockaddr_in s_WireOut = {};
static void WireStart (unsigned nPort)
{
	sockaddr_in In = {};
	In.sin_family = AF_INET; In.sin_addr.s_addr = htonl (INADDR_LOOPBACK); In.sin_port = htons (nPort);
	s_WireOut = In; s_WireOut.sin_port = htons (nPort + 1);
	s_nWire = socket (AF_INET, SOCK_DGRAM | SOCK_NONBLOCK | SOCK_CLOEXEC, 0);
	if (bind (s_nWire, (sockaddr *) &In, sizeof In) == 0) return;
	printf ("panel: port %u is another program's: no MIDI over it (another simulated Pi? HOST_PORTS)\n", nPort);
	close (s_nWire);
	s_nWire = -1;
}
CSerialDevice::CSerialDevice (CInterruptSystem *, boolean, unsigned) : m_nOptions (0) {}
CSerialDevice::~CSerialDevice (void) {}
boolean CSerialDevice::Initialize (unsigned, unsigned, unsigned, TParity) { return s_bPanel; }
unsigned CSerialDevice::GetOptions (void) const { return m_nOptions; }
void CSerialDevice::SetOptions (unsigned n) { m_nOptions = n; }
int CSerialDevice::Write (const void *p, size_t n)		// (MIDI out, thru: to nothing, if nobody listens)
{
	if (s_nWire >= 0) sendto (s_nWire, p, n, 0, (sockaddr *) &s_WireOut, sizeof s_WireOut);
	return n;
}
int CSerialDevice::Read (void *p, size_t n)
{
	if (s_nUART == 0 && s_nWire >= 0)	// (whole messages, never one in another)
	{
		ssize_t r = recv (s_nWire, s_UART, sizeof s_UART, 0);
		if (r > 0) s_nUART = r;
	}
	if (n > s_nUART) n = s_nUART;
	memcpy (p, s_UART, n);
	memmove (s_UART, s_UART + n, s_nUART -= n);
	return n;
}

// ------------------------------------------------------------- the keys
// Ctrl-T goes between the console and the panel. On the panel, keys are the knobs and a keyboard
// (Help); what they do is a list of pin changes and MIDI messages in time, played as the clock passes
static const char Help[] =
	"panel: ← → turn the menu knob   Enter click   Backspace long press   Tab double click\n"
	"       ↑ ↓ the second knob      Space its click, p its long press   Shift and an arrow: turned while pressed\n"
	"       Ctrl-K the menu knob held for 3 s (the lock)\n"
	"       a w s e d f t g y h u j k notes (z x: an octave down, up)   . half a second's pause\n"
	"       Ctrl-L the display again   Ctrl-T the console\n";
struct TKnob { unsigned nClock, nData, nSwitch; };
static TKnob s_Knob[2] = { { 5, 6, 13 }, { 12, 16, 26 } };
static unsigned s_nKnobs = 2;
struct TEvent { u64 nAt; int nPin, nLevel; u8 Message[3]; };
static TEvent s_Events[512];
static unsigned s_nEvents = 0;
static u64 s_nFree = 0;			// (when the last key's changes are done: the next one's begin)
static bool s_bOnPanel = false;
static int s_nOctave = 5;
static unsigned s_nEscape = 0;
static bool s_bShift = false;	// (an arrow with Shift: ESC [ 1 ; 2 C)

static void At (u64 nAt, int nPin, int nLevel, const u8 *pMessage = 0)		// (a message: nPin -1)
{
	if (s_nEvents == sizeof s_Events / sizeof s_Events[0]) return;	// (keys faster than they are played: dropped)
	TEvent &E = s_Events[s_nEvents++];
	E = { nAt, nPin, nLevel, {} };
	if (pMessage) memcpy (E.Message, pMessage, 3);
	if (nPin >= 0 && nAt > s_nFree) s_nFree = nAt;		// (a note keeps no knob waiting)
}
static u64 Start (void) { return s_nFree > s_nNow ? s_nFree + 2000 : s_nNow; }

static void Turn (unsigned nKnob, int nBy)	// (a detent: four changes, clock first one way, data first the other)
{
	if (nKnob >= s_nKnobs) return;
	unsigned a = nBy > 0 ? s_Knob[nKnob].nClock : s_Knob[nKnob].nData, b = nBy > 0 ? s_Knob[nKnob].nData : s_Knob[nKnob].nClock;
	u64 t = Start ();
	At (t, a, 0); At (t + 2000, b, 0); At (t + 4000, a, -1); At (t + 6000, b, -1);
}

static void Press (unsigned nKnob, unsigned nMs, unsigned nTimes = 1)
{
	if (nKnob >= s_nKnobs) return;
	unsigned p = s_Knob[nKnob].nSwitch;
	u64 t = Start ();
	for (unsigned i = 0; i < nTimes; i++, t += (nMs + 100) * 1000) { At (t, p, 0); At (t + nMs * 1000, p, -1); }
}

static void PressTurn (unsigned nKnob, int nBy)	// (turned a detent with its switch held)
{
	if (nKnob >= s_nKnobs) return;
	At (Start (), s_Knob[nKnob].nSwitch, 0);
	s_nFree += 50000;
	Turn (nKnob, nBy);
	At (s_nFree + 50000, s_Knob[nKnob].nSwitch, -1);
}

static void Note (unsigned nSemitone)
{
	unsigned n = s_nOctave * 12 + nSemitone;
	if (n > 127) return;
	u8 On[3] = { 0x90, (u8) n, 100 }, Off[3] = { 0x80, (u8) n, 64 };
	At (s_nNow, -1, 0, On); At (s_nNow + 400000, -1, 0, Off);
}

static void Key (u8 c)
{
	static const char Keys[] = "awsedftgyhujk";
	if (s_nEscape == 1) { s_nEscape = c == '[' || c == 'O' ? 2 : 0; s_bShift = false; return; }
	if (s_nEscape == 2)
	{
		s_nEscape = (c >= '0' && c <= '9') || c == ';' ? 2 : 0;
		if (c == ';') s_bShift = true;
		if (c == 'C' || c == 'D') (s_bShift ? PressTurn : Turn) (0, c == 'C' ? 1 : -1);
		if (c == 'A' || c == 'B') (s_bShift ? PressTurn : Turn) (1, c == 'A' ? 1 : -1);
		return;
	}
	const char *k = c ? strchr (Keys, c) : 0;
	if (c == 0x1B) s_nEscape = 1;
	else if (c == '\r' || c == '\n') Press (0, 60);
	else if (c == 0x7F || c == 0x08) Press (0, 900);
	else if (c == 0x0B) Press (0, 3000);
	else if (c == '\t') Press (0, 60, 2);
	else if (c == ' ') Press (1, 60);
	else if (c == 'p') Press (1, 900);
	else if (c == 'z' && s_nOctave > 0) printf ("panel: octave %d\n", --s_nOctave - 1);
	else if (c == 'x' && s_nOctave < 9) printf ("panel: octave %d\n", ++s_nOctave - 1);
	else if (c == 0x0C) Redraw ();
	else if (c == '.') s_nFree = Start () + 500000;		// (keys from a file come all at once: their pace)
	else if (k) Note (k - Keys);
}

int PanelFilter (char *p, int n)
{
	if (!s_bPanel || n <= 0) return n;
	int nKept = 0;
	for (int i = 0; i < n; i++)
	{
		if (p[i] == 0x14)
		{
			s_bOnPanel = !s_bOnPanel;
			s_nEscape = 0;
			fputs (s_bOnPanel ? Help : "panel: the console (Ctrl-T: the panel)\n", stdout);
			if (s_bOnPanel) Redraw ();
		}
		else if (s_bOnPanel) Key (p[i]);
		else p[nKept++] = p[i];
	}
	return nKept;
}

void PanelTick (u64 nNow)
{
	s_nNow = nNow;
	if (!s_bPanel) return;
	PadTick (nNow);
	for (unsigned i = 0; i < s_nEvents; )
	{
		TEvent E = s_Events[i];
		if (E.nAt > nNow) { i++; continue; }
		s_Events[i] = s_Events[--s_nEvents];
		if (E.nPin >= 0) Drive (E.nPin, E.nLevel);
		else if (s_nUART + 3 <= sizeof s_UART) { memcpy (s_UART + s_nUART, E.Message, 3); s_nUART += 3; }
	}
	for (unsigned i = 0; i < 8; i++)
	{
		auto &B = s_Backpacks[i];
		if (B.bDirty) { B.bDirty = false; SegmentDraw (B, 0x70 + i); }
	}
	// (drawn when it has kept still for 50 ms: a redraw is many writes)
	if (s_LCD.bThere && s_LCD.bDirty && s_LCD.uchLast && nNow - s_LCD.nChanged >= 50000) { s_LCD.bDirty = false; LCDDraw (); }
	if (s_OLED.bThere && s_OLED.bDirty && s_OLED.bWritten && nNow - s_OLED.nChanged >= 50000) { s_OLED.bDirty = false; OLEDDraw (); }
}

bool PanelStart (void)
{
	const char *p = getenv ("HOST_PANEL");
	if (!p || !*p || !strcmp (p, "0")) return false;
	s_bPanel = true;
	if ((p = getenv ("HOST_KNOBS")))
	{
		s_nKnobs = 0;
		for (unsigned c, d, s, n; s_nKnobs < 2 && sscanf (p, " %u,%u,%u%n", &c, &d, &s, &n) == 3; p += n)
			s_Knob[s_nKnobs++] = { c, d, s };
	}
	p = getenv ("HOST_I2C") ? getenv ("HOST_I2C") : "lcd:27 oled:3c";
	for (unsigned a, n; ; p += n)
	{
		char Kind[8];
		if (sscanf (p, " %7[a-z]:%x%n", Kind, &a, &n) != 2) break;
		if (a >= 0x70 && a <= 0x77 && (!strcmp (Kind, "seven") || !strcmp (Kind, "alpha")))
		{
			auto &B = s_Backpacks[a-0x70];
			B.bThere = true;
			B.bAlpha = !strcmp (Kind, "alpha");
		}
		if (!strcmp (Kind, "lcd")) { s_LCD.bThere = true; s_uchLCD = a; }
		if (!strcmp (Kind, "oled")) { s_OLED.bThere = true; s_uchOLED = a; }
	}
	if ((p = getenv ("HOST_MIDI")) && atoi (p) > 0) WireStart (atoi (p));
	s_LCD.nColumns = 16; s_LCD.nRows = 2;
	if ((p = getenv ("HOST_LCD"))) sscanf (p, "%ux%u", &s_LCD.nColumns, &s_LCD.nRows);
	if (s_LCD.nColumns < 8 || s_LCD.nColumns > 40) s_LCD.nColumns = 16;
	if (s_LCD.nRows < 1 || s_LCD.nRows > 4) s_LCD.nRows = 2;
	memset (s_LCD.DDRAM, ' ', sizeof s_LCD.DDRAM);
	return true;
}

// ------------------------------------------------------------- the sound: a WAV file
static FILE *s_pWAV = 0;
static unsigned s_nWAVRate = 0, s_nWAVBytes = 0;
static void WAVHeader (void)
{
	struct __attribute__ ((packed)) { char RIFF[4]; u32 nSize; char WAVE[8]; u32 nFmt; u16 nPCM, nChannels; u32 nRate, nByteRate;
		u16 nAlign, nBits; char Data[4]; u32 nData; }
	H = { {'R','I','F','F'}, 36 + s_nWAVBytes, {'W','A','V','E','f','m','t',' '}, 16, 1, 2, s_nWAVRate, s_nWAVRate * 4, 4, 16,
	      {'d','a','t','a'}, s_nWAVBytes };
	long nAt = ftell (s_pWAV);
	fseek (s_pWAV, 0, SEEK_SET);
	fwrite (&H, sizeof H, 1, s_pWAV);
	fseek (s_pWAV, nAt, SEEK_SET);
	fflush (s_pWAV);
}

// The null sound device's words, nWords of them (two to a frame, 24 bits in 32), at nRate frames a second
void HostSound (const u32 *pWords, unsigned nWords, unsigned nRate)
{
	static bool bTried = false;
	if (!bTried)
	{
		bTried = true;
		const char *p = getenv ("HOST_WAV");
		int f = p && *p ? open (p, O_WRONLY | O_CREAT | O_TRUNC, 0644) : -1;	// (not fopen: that is the card's)
		if (f >= 0 && (s_pWAV = fdopen (f, "wb")) != 0)
		{
			s_nWAVRate = nRate;
			WAVHeader ();
			fseek (s_pWAV, 44, SEEK_SET);
		}
	}
	if (!s_pWAV) return;
	s16 Out[256];
	for (unsigned i = 0; i < nWords; )
	{
		unsigned n = 0;
		for (; n < 256 && i < nWords; n++, i++) Out[n] = (s16) ((s32) pWords[i] >> 8);
		fwrite (Out, 2, n, s_pWAV);
		s_nWAVBytes += 2 * n;
	}
	if (s_nWAVBytes / 4 / nRate != (s_nWAVBytes - 2 * nWords) / 4 / nRate) WAVHeader ();	// (each second: a file whole if killed)
}

void PanelEnd (void)		// (the run ends: the WAV's length)
{
	if (s_pWAV) WAVHeader ();
}
