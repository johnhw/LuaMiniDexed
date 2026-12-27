// A Pi 5's SPI (Circle's lib/spimaster-rp1.cpp, with circle-spi-rp1.diff) on a
// made-up controller: two FIFOs of 64 bytes, a clock that changes only while
// it is switched off, and other tasks that take the CPU as the driver yields.
#include <circle/spimaster.h>
#include <deque>
#include <stdio.h>
#include <stdlib.h>
#include <vector>

double g_Now = 0;				// us
unsigned g_nWarnings = 0;
static double s_ReadUs, s_TaskUs;		// a register's read; another task's turn, 1 in 100

static std::deque<u8> s_Send, s_Receive;	// the FIFOs
static bool s_bEnabled = false;
static u32 s_nDivider = 0, s_nControl = 0, s_nInterrupts = 0, s_nSelected = 0;
static double s_LineFree = 0;

static void Run (void)				// (MISO is wired to MOSI)
{
	const double ByteUs = 8.0 * s_nDivider / 200;	// (of 200 MHz)
	while (!s_Send.empty () && s_nSelected && s_bEnabled && s_LineFree + ByteUs <= g_Now)
	{
		s_LineFree += ByteUs;
		if (s_Receive.size () == 64) s_nInterrupts |= 8;	// (overflow: the byte is lost)
		else s_Receive.push_back (s_Send.front ());
		s_Send.pop_front ();
	}
}

u32 read32 (uintptr nAddress)
{
	g_Now += s_ReadUs;
	Run ();
	switch (nAddress & 0xFF)
	{
	case 0x20: return s_Send.size ();
	case 0x24: return s_Receive.size ();
	case 0x34: return s_nInterrupts;
	case 0x48: s_nInterrupts = 0; return 0;
	case 0x5C: return 0x3430322A;			// (the version)
	case 0x60:
		if (s_Receive.empty ()) { s_nInterrupts |= 4; return 0; }
		u8 uchByte = s_Receive.front ();
		s_Receive.pop_front ();
		return uchByte;
	}
	return 0;
}

void write32 (uintptr nAddress, u32 nValue)
{
	g_Now += 0.1;
	Run ();
	switch (nAddress & 0xFF)
	{
	case 0x00: if (!s_bEnabled) s_nControl = nValue; break;
	case 0x08: if (!nValue) { s_Send.clear (); s_Receive.clear (); } s_bEnabled = nValue; break;
	case 0x10: s_nSelected = nValue; s_LineFree = g_Now; break;
	case 0x14: if (!s_bEnabled) s_nDivider = nValue; break;
	case 0x60:
		if (s_Send.empty () && s_LineFree < g_Now) s_LineFree = g_Now;
		if (s_Send.size () == 64) s_nInterrupts |= 2;
		else s_Send.push_back (nValue);
		break;
	}
}

void CScheduler::Yield (void) { g_Now += 0.5 + (rand () % 100 == 0 ? s_TaskUs : 0); }

int main (void)
{
	int nFailed = 0;
	static const struct { double ReadUs, TaskUs; unsigned nLength; } Cases[] =
	{
		{ 0.1, 0, 480 }, { 0.3, 10, 480 }, { 0.3, 40, 480 }, { 0.3, 1000, 480 }, { 0.7, 0, 480 }, { 0.7, 1000, 64 },
		{ 1.5, 100, 1024 },
	};
	for (auto &C : Cases)
	{
		s_ReadUs = C.ReadUs;
		s_TaskUs = C.TaskUs;
		CSPIMaster SPI (15000000, 0, 0, 0);
		SPI.Initialize ();
		std::vector<u8> Out (C.nLength), In (C.nLength);
		unsigned nErrors = 0, nWrong = 0;
		for (unsigned i = 0; i < 1000; i++)
		{
			for (u8 &b : Out) b = rand ();
			if (SPI.WriteRead (0, Out.data (), In.data (), C.nLength) != (int) C.nLength) nErrors++;
			else if (Out != In) nWrong++;
		}
		bool bOK = nErrors == 0 && nWrong == 0;
		printf ("%s: %4u bytes at 15 MHz, a read %.1f us, another task %4.0f us: of 1000, %u errors, %u with wrong bytes\n",
			bOK ? "ok" : "FAILED", C.nLength, C.ReadUs, C.TaskUs, nErrors, nWrong);
		nFailed += !bOK;
	}

	// after a transfer: an MCP3008's clock, another device's mode
	s_ReadUs = 0.1;
	s_TaskUs = 0;
	CSPIMaster SPI (15000000, 0, 0, 0);
	SPI.Initialize ();
	u8 Data[3] = { 1, 2, 3 };
	SPI.WriteRead (0, Data, Data, 3);
	SPI.SetClock (1000000);
	SPI.SetMode (1, 1);
	double Start = g_Now;
	std::vector<u8> Out (125, 7), In (125);
	int nResult = SPI.WriteRead (0, Out.data (), In.data (), 125);
	bool bOK = nResult == 125 && In == Out && g_Now - Start > 950 && (s_nControl >> 6 & 3) == 3;
	printf ("%s: a transfer's own clock and mode: 1000 bits at 1 MHz took %.0f us\n", bOK ? "ok" : "FAILED", g_Now - Start);
	nFailed += !bOK;
	return nFailed != 0;
}
