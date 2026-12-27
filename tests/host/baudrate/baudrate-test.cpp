// The serial MIDI's baud rate (src/midi/baudrate.h): whatever is asked for, a
// rate that Circle's serial.cpp does not assert, and the nearest there is.

#include "baudrate.h"
#include <initializer_list>
#include <stdio.h>
#include <stdlib.h>

// serial.cpp's own sums and asserts (CSerialDevice::Initialize)
static bool Asserts (unsigned nBaudrate, unsigned nClockRate)
{
	if (!(300 <= nBaudrate && nBaudrate <= 4000000)) return true;
	unsigned nBaud16 = nBaudrate * 16;
	unsigned nIntDiv = nClockRate / nBaud16;
	if (!(1 <= nIntDiv && nIntDiv <= 0xFFFF)) return true;
	unsigned nFractDiv2 = (nClockRate % nBaud16) * 8 / nBaudrate;
	unsigned nFractDiv = nFractDiv2 / 2 + nFractDiv2 % 2;
	return nFractDiv > 0x3F;
}

int main (void)
{
	int nFailed = 0;
	// a Pi 1 to 4's clock, a Pi 5's, QEMU's
	for (unsigned nClock : { 48000000u, 50000000u, 3000000u })
	{
		unsigned nWrong = 0, nMoved = 0, nAsserted = 0, nFurthest = 0;
		for (unsigned nRate = 300; nRate <= 4000000; nRate++)
		{
			unsigned nGot = NearestBaudRate (nRate, nClock);
			nAsserted += Asserts (nRate, nClock);
			nWrong += Asserts (nGot, nClock) || (nGot != nRate && !Asserts (nRate, nClock));
			nMoved += nGot != nRate;
			if (nRate <= nClock / 16 && (unsigned) abs ((int) (nGot - nRate)) > nFurthest)
			{
				nFurthest = abs ((int) (nGot - nRate));
			}
		}
		// (a tenth of a bit in the ten of a byte is nothing: 1%)
		bool bOK = nWrong == 0 && nMoved == nAsserted && nFurthest < nClock / 16 / 100;
		printf ("%s: clock %u: %u of the rates would halt; moved %u, by %u at most\n",
			bOK ? "ok" : "FAILED", nClock, nAsserted, nMoved, nFurthest);
		nFailed += !bOK;
	}
	for (unsigned nRate : { 0u, 1u, 299u, 4000001u, 0xFFFFFFFFu })
	{
		bool bOK = !Asserts (NearestBaudRate (nRate, 48000000), 48000000);
		if (!bOK) printf ("FAILED: %u\n", nRate);
		nFailed += !bOK;
	}
	return nFailed != 0;
}
