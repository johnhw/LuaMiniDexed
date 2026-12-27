// A USB audio interface in the made-up world (../xhci/world.h), made from a real one's descriptors (devices/): it takes
// the requests that its descriptors promise and refuses others, runs on a clock of its own, gives feedback, and counts
// what it is sent. It is written from the class specifications 1.0 and 2.0, not from the driver.
#pragma once
#include "../xhci/devices.h"
#include <math.h>
#include <fstream>
#include <sstream>

#ifndef DEVICES
#define DEVICES "tests/host/usbaudio/devices/"
#endif

struct TAudio
{
	TDevice *pDevice;
	TMIDI MIDI;				// its MIDI port, if it has one

	// What it does
	std::vector<u32> Rates = { 44100, 48000, 88200, 96000 };	// (2.0: its clock's; 1.0's are in its descriptors)
	double fPPM = 0;			// its own clock beside the bus's
	int nSyncOverride = -1;			// bmAttributes' bits 2-3 of its output, as if it had been made so
	enum { FeedbackClock, FeedbackFIFO } Feedback = FeedbackClock;	// what it says: its clock, or how full it is
	std::function<int (u8 *p)> FeedbackLie;	// instead of that: the bytes and their number
	bool bSaysRate = true, bTakesRate = true, bLag = false;	// (bLag: it tells the new rate only 50 ms later)

	// What came
	bool bOpen = false;			// its output's setting is chosen
	unsigned nFrameBytes = 0, nBytes = 0, nChannels = 0;
	u32 nRate = 32000;			// its clock (its output's, 1.0)
	u64 nFrames = 0, nPackets = 0, nWrong = 0, nSilent = 0, nJumps = 0, nOpened = 0, nClassRequests = 0;
	u64 nRanDry = 0, nRanOver = 0;		// its own buffer
	double fLevel = 0, fLowest = 0, fHighest = 0;
	std::map<int, int> Mute, Volume;	// by unit << 8 | channel: as it was made, muted and at -60 dB

	int32_t nLast = 0;
	bool bStarted = false;
	u64 LastAt = 0, RateAt = 0;
	u32 nOldRate = 0;
	double fFraction = 0;

	bool bFast (void) const { return pDevice->Speed != USBSpeedFull; }

	// The descriptors, by a walk that trusts them (the configuration may have been damaged since: an end is an end)
	template <class F> void Each (F f)
	{
		const TBytes &c = pDevice->ConfigDesc;
		const u8 *pInterface = 0;
		for (size_t i = 0; i + 1 < c.size () && c[i] >= 2 && i + c[i] <= c.size (); i += c[i])
		{
			if (c[i + 1] == 4 && c[i] >= 9) pInterface = &c[i];
			if (pInterface) f (&c[i], pInterface);
		}
	}

	// Its entity of class 2.0 or 1.0: the subtype, 0: none
	int Entity (int nID)
	{
		int nType = 0;
		Each ([&] (const u8 *p, const u8 *pInterface)
		{
			if (pInterface[5] == 1 && pInterface[6] == 1 && p[1] == 0x24 && p[0] >= 5 && p[2] != 1 && p[3] == nID) nType = p[2];
		});
		return nType;
	}

	int Control (const TSetupData &S, u8 *p)
	{
		const int nType = S.bmRequestType, nEntity = S.wIndex >> 8, nControl = S.wValue >> 8, nChannel = S.wValue & 255;
		if (nType == 0x01 && S.bRequest == 11) return Choose (S.wIndex, S.wValue);
		if ((nType & 0x60) != 0x20) return NAK;
		nClassRequests++;

		if ((nType & 0x1F) == 2)				// 1.0: the endpoint's rate
		{
			if (nControl != 1 || S.wLength != 3) return Stall;
			if (nType == 0x22 && S.bRequest == 1)
			{
				if (!bTakesRate) return Stall;
				nRate = p[0] | p[1] << 8 | p[2] << 16;
				return 0;
			}
			if (nType == 0xA2 && S.bRequest == 0x81 && bSaysRate) { memcpy (p, &nRate, 3); return 3; }
			return Stall;
		}

		bool bControl = false, bVersion2 = false;
		Each ([&] (const u8 *q, const u8 *pInterface)
		{
			if (q == pInterface && q[2] == (S.wIndex & 255) && q[5] == 1 && q[6] == 1) { bControl = true; bVersion2 = q[7] == 0x20; }
		});
		if (!bControl) return Stall;				// (sent to an interface that has no units)
		const bool bSet = nType == 0x21 && S.bRequest == 1;
		const bool bGet = nType == 0xA1 && S.bRequest == (bVersion2 ? 1 : 0x81);
		const bool bRange = nType == 0xA1 && S.bRequest == (bVersion2 ? 2 : 0x83);
		const int nUnit = nEntity << 8 | nChannel;
		switch (Entity (nEntity))
		{
		case 10:						// a clock
			if (nControl != 1) return Stall;
			if (bSet && S.wLength == 4)
			{
				u32 n;
				memcpy (&n, p, 4);
				if (!bTakesRate || std::find (Rates.begin (), Rates.end (), n) == Rates.end ()) return Stall;
				nOldRate = nRate;
				RateAt = g_Now;
				nRate = n;
				return 0;
			}
			if (bGet && bSaysRate)
			{
				const u32 n = bLag && g_Now < RateAt + 50000 ? nOldRate : nRate;
				memcpy (p, &n, 4);
				return 4;
			}
			if (bRange)					// (Circle's own driver asks this; ours does not)
			{
				TBytes v = { (u8) Rates.size (), 0 };
				for (u32 n : Rates) for (u32 k : { n, n, 0u }) for (int b = 0; b < 32; b += 8) v.push_back (k >> b);
				const int n = std::min ((int) v.size (), (int) S.wLength);
				memcpy (p, v.data (), n);
				return n;
			}
			return Stall;
		case 11:						// a selector of clocks, at its first
			if (nControl != 1 || S.wLength != 1) return Stall;
			if (bGet) { p[0] = 1; return 1; }
			return bSet && p[0] == 1 ? 0 : Stall;
		case 6:							// mute and volume
			if (nControl == 1 && S.wLength == 1)
			{
				if (bSet) { Mute[nUnit] = p[0]; return 0; }
				if (bGet) { p[0] = Mute[nUnit]; return 1; }
			}
			if (nControl == 2)
			{
				s16 v[4] = { 1, -60 * 256, nChannel == 2 ? -256 : 6 * 256, 256 };	// (the right one's goes to -1 dB)
				if (bRange) { memcpy (p, bVersion2 ? v : v + 2, bVersion2 ? 8 : 2); return bVersion2 ? 8 : 2; }
				if (bSet && S.wLength == 2)
				{
					memcpy (v, p, 2);
					if (v[0] > v[2]) return Stall;
					Volume[nUnit] = v[0];
					return 0;
				}
			}
			return Stall;
		}
		return Stall;
	}

	int Choose (int nInterface, int nAlternate)
	{
		bool bThere = false, bThis = false;
		int nData = 0;
		unsigned nNewBytes = 0, nNewChannels = 0;
		Each ([&] (const u8 *p, const u8 *pInterface)
		{
			if (pInterface[2] != nInterface || pInterface[3] != nAlternate) return;
			bThere = true;
			if (pInterface[5] != 1 || pInterface[6] != 2) return;
			bThis = true;
			const bool bVersion2 = pInterface[7] == 0x20;
			if (p[1] == 0x24 && p[2] == 1 && bVersion2 && p[0] >= 11) nNewChannels = p[10];
			if (p[1] == 0x24 && p[2] == 2 && p[0] >= 6)
			{
				if (!bVersion2) nNewChannels = p[4];
				nNewBytes = bVersion2 ? p[4] : p[5];
			}
			if (p[1] == 5 && p[0] >= 7 && !(p[2] & 0x80) && (p[3] & 3) == 1) nData = p[2];
		});
		if (!bThere) return Stall;
		if (bThis && nData)
		{
			bOpen = true;
			nOpened++;
			nBytes = nNewBytes;
			nChannels = nNewChannels;
			nFrameBytes = nBytes * nChannels;
			bStarted = false;
			fLevel = 0;
			LastAt = 0;
			nFrames = nPackets = nSilent = nJumps = 0;
		}
		return 0;
	}

	double TrueRate (void) const { return nRate * (1 + fPPM * 1e-6); }

	// Its converter takes what came in, once it has 3 ms
	void Play (void)
	{
		if (LastAt == 0)
		{
			if (fLevel < 0.003 * nRate) return;
			LastAt = g_Now;
			fLowest = fHighest = fLevel;
		}
		fLevel -= (g_Now - LastAt) * 1e-6 * TrueRate ();
		LastAt = g_Now;
		if (fLevel < 0) { nRanDry++; fLevel = 0; LastAt = 0; }
		if (fLevel > 0.012 * nRate) { nRanOver++; fLevel = 0.003 * nRate; }
		fLowest = std::min (fLowest, fLevel);
		fHighest = std::max (fHighest, fLevel);
	}

	// A packet: whole frames, a ramp that never stands still or jumps on the left, its negative on the right,
	// silence on the others (the synth's: audio-test.cpp)
	int Data (const u8 *p, int n)
	{
		if (!bOpen || nFrameBytes == 0 || n % nFrameBytes != 0) { nWrong++; return n; }
		nPackets++;
		Play ();
		for (int i = 0; i < n; i += nFrameBytes)
		{
			auto Sample = [&] (unsigned c)
			{
				u32 v = 0;
				memcpy ((u8 *) &v + 4 - nBytes, p + i + c * nBytes, nBytes);
				return (int32_t) v;
			};
			const int32_t l = Sample (0) >> 8, r = Sample (1) >> 8;
			for (unsigned c = 2; c < nChannels; c++) if (Sample (c) != 0) nWrong++;
			nFrames++;
			if (l == 0 && r == 0 && (!bStarted || abs (nLast) > 2048))	// (not the ramp's own zero)
			{
				nSilent++;
				bStarted = false;
				continue;
			}
			if (abs (l + r) > 512) nWrong++;		// (half a step of 16 bits, twice)
			if (bStarted && nLast < 0x780000 && l > -0x780000)
			{
				const int nStep = l - nLast;
				if (nStep < 1024 - 300 || nStep > 1024 + 300) nJumps++;
			}
			nLast = l;
			bStarted = true;
		}
		fLevel += n / nFrameBytes;
		return n;
	}

	int SayFeedback (u8 *p, int n, unsigned nPacketRate)
	{
		if (FeedbackLie) return FeedbackLie (p);
		if (!bOpen) return NAK;
		Play ();
		double f = TrueRate ();
		if (Feedback == FeedbackFIFO) f = nRate * (1 + std::max (-0.02, std::min (0.02, (0.005 * nRate - fLevel) / (0.05 * nRate))));
		f = f / nPacketRate * (n == 3 ? 16384 : 65536) + fFraction;	// (what is cut off comes the next time)
		const u32 v = (u32) f;
		fFraction = f - v;
		memcpy (p, &v, n);
		return n;
	}
};

// The descriptors of devices/NAME.txt
static TDevice *ReadDevice (const char *pName)
{
	std::ifstream File (std::string (DEVICES) + pName + ".txt");
	std::string Line, Word;
	TBytes Bytes;
	TDevice *d = new TDevice;
	while (std::getline (File, Line))
	{
		std::istringstream Words (Line.substr (0, Line.find ('#')));
		while (Words >> Word)
		{
			if (Word == "full" || Word == "high") d->Speed = Word == "full" ? USBSpeedFull : USBSpeedHigh;
			else Bytes.push_back (std::stoi (Word, 0, 16));
		}
	}
	assert (Bytes.size () > 18 + 9);
	d->DeviceDesc.assign (Bytes.begin (), Bytes.begin () + 18);
	d->ConfigDesc.assign (Bytes.begin () + 18, Bytes.end ());
	d->Strings = { { 1, "Maker" }, { 2, "Thing" }, { 3, "Thing" } };
	return d;
}

// Its endpoints work whether their setting is chosen or not: what comes too early is counted as wrong
static TAudio *NewAudio (const char *pName, int nSync = -1)
{
	TAudio *a = new TAudio;
	TDevice *d = a->pDevice = a->MIDI.pDevice = ReadDevice (pName);
	d->Control = [a] (const TSetupData &S, u8 *p) { return a->Control (S, p); };
	bool bOutput = false;
	int nIn = 0, nOut = 0;
	a->Each ([&] (const u8 *p, const u8 *pInterface)
	{
		if (p == pInterface) bOutput = false;
		if (p[1] != 5) return;
		const int nAddress = p[2];
		if (pInterface[5] == 1 && pInterface[6] == 3) (nAddress & 0x80 ? nIn : nOut) = nAddress;
		if (pInterface[5] != 1 || pInterface[6] != 2) return;
		if (!(nAddress & 0x80))
		{
			bOutput = true;
			if (nSync >= 0) ((u8 *) p)[3] = (p[3] & ~12) | nSync << 2;
			d->Endpoint[nAddress].Transfer = [a] (u8 *q, int n) { return a->Data (q, n); };
		}
		else if (bOutput)
		{
			// (all of these give a packet's, or a millisecond's if that is what a packet is)
			const unsigned nRate = !a->bFast () || pInterface[7] != 0x20 ? 1000 : 8000;
			d->Endpoint[nAddress].Transfer = [a, nRate] (u8 *q, int n) { return a->SayFeedback (q, n, nRate); };
		}
	});
	if (nIn && nOut) AddMIDI (&a->MIDI, nIn, nOut);
	return a;
}
