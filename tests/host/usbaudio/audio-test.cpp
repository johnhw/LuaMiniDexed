// Sound to a USB audio interface (src/audio/usbsound.cpp, usbaudioformat.cpp, src/core/secondoutput.cpp) through
// Circle's whole USB host stack for a Pi 4, on the made-up controller (../xhci/world.h) to made-up interfaces with real
// ones' descriptors (audio.h). Each scene is a process of its own; what was done, and what for, stands at each.
//
// audio-test: the quick ones. audio-test long: an hour's sound counted, and thousands more of those with chance in them.
#include "audio.h"
#include "../xhci/scenes.h"
#include "audio/usbsound.h"

// ---- the synth: the main loop, and on core 1 a chunk each time the DAC's clock wants one

static unsigned s_nRate = 48000, s_nChunk = 128, s_nTransferMs = 1;

class CSynth : public CApp
{
public:
	void Start (void)
	{
		m_pOutput = new CUSBOutput (s_nRate, s_nChunk, s_nTransferMs);
		if (m_bOn) m_pOutput->Start ();
		CApp::Start ();
		m_Began = g_Now;
		g_OtherCore = [this] { Chunk (); };
	}

	// A ramp up of 1024 (of 24 bits) a frame, round and round, and its negative on the right
	void Chunk (void)
	{
		if (g_Now < m_Began + m_nChunks * s_nChunk / (s_nRate * (1 + m_fPPM * 1e-6)) * 1e6) return;
		m_nChunks++;
		if (!m_bPlays) return;
		static float Mix[2 * CSecondOutput::MaxWriteFrames];
		for (unsigned i = 0; i < s_nChunk; i++, m_nRamp += 1024)
		{
			const int32_t v = (int32_t) (m_nRamp << 8) >> 8;
			Mix[2 * i] = v / 8388608.0f;
			Mix[2 * i + 1] = -Mix[2 * i];
		}
		m_pOutput->Write (Mix, s_nChunk, false);
	}

	void Pass (void)
	{
		CApp::Pass ();
		m_pOutput->Process ();
	}

	void Run (double fMs) { for (u64 End = g_Now + (u64) (fMs * 1000); g_Now < End;) Pass (); }

	// The same without the rest of the application, two passes a ms: for hours
	void RunQuickly (double fSeconds)
	{
		for (u64 End = g_Now + (u64) (fSeconds * 1e6); g_Now < End;)
		{
			m_pOutput->Process ();
			Step (500);
		}
	}

	md_usb_audio_info Info (void) { md_output_info o; md_usb_audio_info i; m_pOutput->GetInfo (&o, &i); return i; }
	md_output_info Output (void) { md_output_info o; md_usb_audio_info i; m_pOutput->GetInfo (&o, &i); return o; }

	CUSBOutput *m_pOutput = 0;
	bool m_bOn = true, m_bPlays = true;
	double m_fPPM = 0;
	u64 m_Began = 0, m_nChunks = 0;
	u32 m_nRamp = 0;
};

static CSynth *Begin (bool bOn = true)
{
	new CDeviceNameService;
	CSynth *a = new CSynth;
	a->m_bOn = bOn;
	a->Start ();
	a->Run (300);
	a->m_Longest = 0;
	return a;
}

// It plays, and what comes is what the synth made
static void CheckPlays (CSynth *a, TAudio *d, const char *pWhen, unsigned nMs = 300)
{
	a->Run (100);
	const u64 nFrames = d->nFrames, nJumps = d->nJumps, nSilent = d->nSilent, nWrong = d->nWrong, Start = g_Now;
	a->Run (nMs);
	const double fSaid = a->Info ().why ? 0 : 1, fRate = (d->nFrames - nFrames) / ((g_Now - Start) * 1e-6);
	CHECK (fSaid, "%s: %s", pWhen, a->Info ().why);
	CHECK (a->Output ().running, "%s: it does not play", pWhen);
	CHECK (fabs (fRate / s_nRate - 1) < 0.02, "%s: %.0f frames a second", pWhen, fRate);
	CHECK (d->nJumps == nJumps && d->nSilent == nSilent && d->nWrong == nWrong, "%s: %lu jumps, %lu silent, %lu wrong", pWhen,
	       d->nJumps - nJumps, d->nSilent - nSilent, d->nWrong - nWrong);
}

// ---- Real devices, each at each rate: the right setting, rate, volume; every frame once and in order; MIDI too

struct TKnown
{
	const char *pName;
	int nMost;				// its highest rate of ours, Hz
	int nChannels, nBits, nBytes, nSync, nFeedback;	// at 48 kHz
	bool bMIDI;
};
static const TKnown Known[] =
{
	{ "cmedia-headphone", 48000, 2, 16, 2, 2, 0, false },
	{ "pcm2902", 48000, 2, 16, 2, 2, 0, false },
	{ "hud-mx2", 96000, 2, 24, 3, 2, 0, false },
	{ "prodigy-cube", 96000, 2, 24, 3, 2, 0, false },
	{ "xone-23c", 48000, 2, 24, 3, 1, 1, true },
	{ "rubix24", 96000, 4, 24, 4, 1, 1, true },
	{ "umc202hd", 96000, 2, 24, 4, 1, 1, false },
	{ "scarlett-18i8", 96000, 10, 24, 4, 1, 1, true },
	{ "tone2-pro", 96000, 2, 32, 4, 1, 1, false },
	{ "cmedia-hd", 96000, 2, 24, 4, 1, 1, false },
	{ "made-full-asynchronous", 96000, 2, 24, 3, 1, 1, false },
};
static const int nKnown = sizeof Known / sizeof Known[0];
static const unsigned Rates[] = { 44100, 48000, 88200, 96000 };

static void Real (int nDevice, int nRate, int nTransferMs)
{
	const TKnown &K = Known[nDevice];
	s_nRate = nRate;
	s_nTransferMs = nTransferMs;
	CSynth *a = Begin ();
	TAudio *d = NewAudio (K.pName);
	d->fPPM = K.nSync == 1 ? 150 : 0;
	d->bLag = nDevice % 2;
	if (nDevice == 1 || nDevice == 2) d->nRate = nRate;	// (these two follow what they are sent)
	Plug (a->m_pHub, 1, d->pDevice);
	a->Run (1500);
	const md_usb_audio_info i = a->Info ();
	if (nRate > K.nMost || (nDevice == 4 && nRate != 48000) || (nDevice == 3 && nRate == 88200))
	{
		CHECK (i.why && strstr (i.why, "sample_rate") && !a->Output ().running && !d->bOpen, "%s: it has not this rate: %s", K.pName, i.why);
		CHECK (i.events == 1, "it said so %u times", i.events);
	}
	else
	{
		CheckPlays (a, d, K.pName, 500);
		CHECK (K.nChannels == (int) i.channels && K.nBits == (int) i.bits && K.nBytes == (int) i.bytes
		       && K.nSync == (int) i.sync && K.nFeedback == (int) i.feedback,
		       "%s: %u channels, %u bits in %u, sync %u, feedback %u", K.pName, i.channels, i.bits, i.bytes, i.sync, i.feedback);
		CHECK (d->nOpened == 1, "its setting was chosen %lu times", d->nOpened);
		CHECK (i.events == 1 && i.errors == 0 && i.stalls == 0 && i.feedback_bad == 0, "%u events, %u errors, %u stalls, %u bad",
		       i.events, i.errors, i.stalls, i.feedback_bad);
		CHECK (a->Output ().dry == 0 && a->Output ().refused == 0, "dry %u, refused %u", a->Output ().dry, a->Output ().refused);
		CHECK (!K.nFeedback || abs (i.feedback_ppm - 150) <= (d->bFast () ? 12 : 70), "feedback %d ppm", i.feedback_ppm);
		CHECK (d->nRanDry == 0 && d->nRanOver == 0, "its buffer: dry %lu, over %lu", d->nRanDry, d->nRanOver);
		CHECK ((int) d->nRate == nRate, "it runs at %u", d->nRate);
		// (what it was sent for each control that its output has, and no input's)
		if (nDevice == 0) CHECK (d->Mute == (std::map<int, int> { { 0x900, 0 } }) && d->Volume == (std::map<int, int> { { 0x901, 0 }, { 0x902, -256 } }), "its volume");
		if (nDevice == 6) CHECK (d->Mute.size () == 3 && d->Mute.begin ()->first == 0xA00 && d->Volume.size () == 3 && d->Volume[0xA02] == -256, "its volume");
	}
	if (K.bMIDI)
	{
		d->MIDI.In.push_back ({ 0x09, 0x90, 60, 100 });
		a->Run (100);
		CHECK (a->m_nNotes == 1, "%u notes", a->m_nNotes);
	}
	Unplug (a->m_pHub, 1);
	a->Run (500);
	CHECK (!a->Output ().running && a->Info ().events == 2 - (i.why != 0), "gone, %u events", a->Info ().events);
	CheckNothingLeft ();
}

// The setting off: nobody asks the interface anything of its class, and its MIDI plays
static void Off (int nDevice, int, int)
{
	CSynth *a = Begin (false);
	TAudio *d = NewAudio (Known[nDevice].pName);
	Plug (a->m_pHub, 1, d->pDevice);
	a->Run (1000);
	CHECK (!d->bOpen && d->nClassRequests == 0 && a->Info ().vendor == 0, "it was asked %lu times", d->nClassRequests);
	d->MIDI.In.push_back ({ 0x09, 0x90, 60, 100 });
	a->Run (100);
	CHECK (a->m_nNotes == Known[nDevice].bMIDI, "%u notes", a->m_nNotes);
	Unplug (a->m_pHub, 1);
	a->Run (500);
	CheckNothingLeft ();
}

// ---- Each transfer failing in turn, from the plug to when it has long played (nMoment: which), and what comes after

enum { OneError, OneStall, OneMissed, PulledOut };

static void AtMoment (int nDevice, int nWhat, int nMoment)
{
	CSynth *a = Begin ();
	TAudio *d = NewAudio (Known[nDevice].pName);
	const u64 First = g_nMoment;
	int nFault = 0;
	u64 Back = 0;
	g_AtMoment = [&] (u64 n)
	{
		if (n - First != (u64) nMoment) return;
		if (nWhat != PulledOut) { nFault = nWhat == OneError ? Error : nWhat == OneStall ? Stall : Missed; return; }
		Unplug (a->m_pHub, 1);
		d->bOpen = false;
		Back = g_Now + 300000;
	};
	g_Fault = [&] (TDevice *p) { int n = p == d->pDevice ? nFault : 0; if (n) nFault = 0; return n; };
	Plug (a->m_pHub, 1, d->pDevice);
	for (int i = 0; i < 25; i++)
	{
		a->Run (100);
		if (Back && g_Now >= Back) { Back = 0; Plug (a->m_pHub, 1, d->pDevice); }
	}
	CHECK (a->m_Longest < 2500000, "a pass took %lu ms", a->m_Longest / 1000);
	// (refused at one thing it was asked: it may say so, or play; or it is no device of ours: that was its name)
	if (nWhat == OneStall && (a->Info ().why || a->Info ().events == 0)) CHECK (!a->Output ().running, "refused, and plays");
	else CheckPlays (a, d, "after it");

	g_AtMoment = nullptr;
	Unplug (a->m_pHub, 1);
	a->Run (500);
	CheckNothingLeft ();
}

// ---- In and out at random, with others beside it and one transfer in 200 failing

static void Random (int nSeed, int nTimes, int)
{
	srand (nSeed);
	CSynth *a = Begin ();
	TAudio *d1 = NewAudio (Known[rand () % nKnown].pName), *d2 = NewAudio (Known[rand () % nKnown].pName);
	TMIDI *m = NewMIDI ();
	TDevice *pHub2 = NewHub (4);
	TDevice *Devices[] = { d1->pDevice, d2->pDevice, m->pDevice, pHub2, NewDisk () };
	std::function<int (TDevice *)> Faults = [] (TDevice *) { static const int F[] = { Stall, Error, Babble, Missed }; return rand () % 200 ? 0 : F[rand () % 4]; };
	auto IsIn = [] (TDevice *d) { return d->pParent && d->pParent->Port[d->nParentPort].pDevice == d; };
	for (int i = 1; i <= nTimes; i++)
	{
		g_Fault = rand () % 4 ? Faults : nullptr;
		TDevice *d = Devices[rand () % 5];
		TDevice *pHub = d != pHub2 && rand () % 3 == 0 ? pHub2 : a->m_pHub;
		const int nPort = rand () % 4;
		if (IsIn (d)) Unplug (d->pParent, d->nParentPort);
		else if (!pHub->Port[nPort].pDevice) Plug (pHub, nPort, d);
		a->Run (rand () % (rand () % 3 ? 700 : 20));
		if (i % 100 == 0)
		{
			for (TDevice *p : Devices) if (IsIn (p)) Unplug (p->pParent, p->nParentPort);
			g_Fault = nullptr;
			a->Run (4000);
			CheckNothingLeft ();
			CHECK (!a->Output ().running, "none is there");
		}
	}
	Plug (a->m_pHub, 1, d1->pDevice);
	a->Run (2000);
	if (!a->Info ().why) CheckPlays (a, d1, "after all of it");
}

// ---- Descriptors with a few bytes wrong, or wrong answers: nothing halts, hangs, or is left; now and then one plays all the same

static void BadDescriptors (int nFirst, int nLast, int)
{
	CSynth *a = Begin ();
	unsigned nPlayed = 0;
	for (int nSeed = nFirst; nSeed < nLast; nSeed++)
	{
		srand (nSeed);
		TAudio *d = NewAudio (Known[nSeed % nKnown].pName);
		TBytes &c = d->pDevice->ConfigDesc;
		Damage (c, 9);
		if (rand () % 8) { c[2] = c.size (); c[3] = c.size () >> 8; }
		if (rand () % 3 == 0)				// (and it answers anything)
		{
			auto Own = d->pDevice->Control;
			d->pDevice->Control = [Own] (const TSetupData &S, u8 *p)
			{
				const int n = Own (S, p);
				if ((S.bmRequestType & 0xE0) != 0xA0 || rand () % 3 == 0) return n;
				for (int i = 0; i < S.wLength; i++) p[i] = Odd ();
				return (int) S.wLength;
			};
		}
		Plug (a->m_pHub, 1, d->pDevice);
		a->Run (300);
		nPlayed += a->Output ().running;
		Unplug (a->m_pHub, 1);
		a->Run (200);
		const int nBefore = s_nFailed;
		CheckNothingLeft ();
		if (s_nFailed != nBefore) { printf ("seed %d\n", nSeed); break; }
		delete d->pDevice;
		delete d;
	}
	CHECK (nPlayed * 4 > (unsigned) (nLast - nFirst), "%u played", nPlayed);
	CHECK (a->m_Longest < 7000000, "a pass took %lu ms", a->m_Longest / 1000);
}

// What each of these did to Circle's own driver (notes/usb-audio.md): said, and nothing halts
static void Wrong (int nWhat, int, int)
{
	CSynth *a = Begin ();
	const char *pName = nWhat == 3 || nWhat == 9 ? "cmedia-headphone" : "umc202hd";
	TAudio *d = NewAudio (pName);
	TBytes &c = d->pDevice->ConfigDesc;
	auto Find = [&] (TBytes v) { auto i = std::search (c.begin (), c.end (), v.begin (), v.end ()); assert (i != c.end ()); return i - c.begin (); };
	auto Grow = [&] (int nAt, const TBytes &v) { c.insert (c.begin () + nAt, v.begin (), v.end ()); c[2] = c.size (); c[3] = c.size () >> 8; };
	bool bPlays = true;
	switch (nWhat)
	{
	case 0: Grow (Find ({ 0x12, 0x24, 6, 10 }), { 0x12, 0x24, 6, 10, 2, 0x0F, 0, 0, 0, 0x0F, 0, 0, 0, 0x0F, 0, 0, 0, 0 }); break;	// an ID twice
	case 1: Grow (Find ({ 0x12, 0x24, 6, 10 }), { 17, 0x24, 4, 50, 12, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2 }); break;	// a mixer of 12 sources
	case 2: c[Find ({ 0x11, 0x24, 2, 2 }) + 8] = 200; break;			// a terminal of 200 channels
	case 3: c[Find ({ 0x0A, 0x24, 6, 9 }) + 5] = 0; break;				// a feature unit whose controls take 0 bytes
	case 4: c[Find ({ 0x12, 0x24, 6, 10 }) + 4] = 10; break;			// a unit that is its own source
	case 5: Grow (Find ({ 0x12, 0x24, 6, 10 }), { 7, 0x24, 5, 60, 1, 61, 0, 7, 0x24, 5, 61, 2, 60, 2 }); break;	// a ring of two
	case 6:										// it says that it has 65,535 rates
		{
			auto Own = d->pDevice->Control;
			d->pDevice->Control = [Own] (const TSetupData &S, u8 *p)
			{
				if (S.bmRequestType == 0xA1 && S.bRequest == 2) { memset (p, 0xFF, S.wLength); return (int) S.wLength; }
				return Own (S, p);
			};
		}
		break;
	case 7: c[Find ({ 7, 5, 1, 5, 200 }) + 6] = 0; c[Find ({ 7, 5, 1, 5, 100 }) + 6] = 0; bPlays = false; break;	// bInterval 0
	case 8: c[Find ({ 7, 5, 1, 5, 200 }) + 6] = 33; bPlays = true; break;		// ... 33, and the 16-bit setting is right
	case 9: Grow (Find ({ 0x0A, 0x24, 6, 9 }), { 8, 0x24, 10, 41, 3, 7, 0, 9, 8, 0x24, 11, 40, 1, 41, 3, 13 }); break;	// clocks of class 2.0 in 1.0
	case 10: c[Find ({ 0x11, 0x24, 2, 2 }) + 7] = 99; bPlays = false; break;	// a clock that it has not
	case 11: c[Find ({ 8, 0x24, 11, 40 }) + 5] = 40; bPlays = false; break;	// a clock that runs by itself
	}
	Plug (a->m_pHub, 1, d->pDevice);
	a->Run (1000);
	if (bPlays) CheckPlays (a, d, "all the same");
	else CHECK (a->Info ().why && !a->Output ().running, "refused");
	Unplug (a->m_pHub, 1);
	a->Run (500);
	CheckNothingLeft ();
}

// ---- Feedback that lies, or says nothing: the rate stays the last good one, and the sound whole

static void Lies (int nWhat, int nFast, int)
{
	CSynth *a = Begin ();
	TAudio *d = NewAudio (nFast ? "umc202hd" : "made-full-asynchronous");
	d->fPPM = 100;
	Plug (a->m_pHub, 1, d->pDevice);
	a->Run (1000);
	CheckPlays (a, d, "honest");
	const unsigned nBad = a->Info ().feedback_bad;
	const int nTrue = a->Info ().feedback_ppm;
	const u32 nRight = nFast ? 6 * 65536 : 48 * 16384;
	d->FeedbackLie = [=] (u8 *p)
	{
		u32 v = 0;
		switch (nWhat)
		{
		case 0: return (int) NAK;
		case 1: return 0;
		case 2: return 1;
		case 3: v = 0; break;
		case 4: v = 0xFFFFFFFF; break;
		case 5: v = nRight + nRight / 4; break;
		case 6: v = nRight - nRight / 6; break;
		case 7: v = rand () % 2 ? 0 : nRight * 3 / 2; break;
		case 8: v = rand (); break;			// (one in four may be believed)
		}
		memcpy (p, &v, nFast ? 4 : 3);
		return nFast ? 4 : 3;
	};
	a->Run (1000);
	CHECK (a->Info ().feedback_bad > nBad + 50, "%u bad", a->Info ().feedback_bad - nBad);
	CHECK (a->Info ().why == 0 && a->Output ().running && a->Info ().errors == 0, "it plays on");
	if (nWhat != 8)
	{
		CHECK (a->Info ().feedback_ppm == nTrue, "it believed %d ppm", a->Info ().feedback_ppm);
		CheckPlays (a, d, "while it lies");
	}
	d->FeedbackLie = nullptr;
	a->Run (1000);
	CHECK (abs (a->Info ().feedback_ppm - 100) < 70, "honest again: %d ppm", a->Info ().feedback_ppm);
}

// What an honest one may say in another way than the specification's: also believed
static void OtherFormats (int nWhat, int, int)
{
	CSynth *a = Begin ();
	TAudio *d = NewAudio ("umc202hd");
	d->fPPM = 100;
	const double fRight = 6 * 1.0001;
	d->FeedbackLie = [=] (u8 *p)
	{
		const u32 v = (u32) (nWhat == 0 ? fRight * 8 * 65536 : nWhat == 1 ? fRight * 16384 : nWhat == 2 ? fRight * 8 * 16384 : fRight * 65536);
		memcpy (p, &v, 4);
		return nWhat == 3 ? 3 : 4;
	};
	Plug (a->m_pHub, 1, d->pDevice);
	a->Run (1000);
	CHECK (abs (a->Info ().feedback_ppm - 100) <= 15 && a->Info ().feedback_bad == 0, "%d ppm, %u bad", a->Info ().feedback_ppm, a->Info ().feedback_bad);
	CheckPlays (a, d, "so");
}

// One that says how full its buffer is, not its clock: it is followed there and does not swing
static void ByFill (int nFast, int nPPM, int)
{
	CSynth *a = Begin ();
	TAudio *d = NewAudio (nFast ? "umc202hd" : "made-full-asynchronous");
	d->Feedback = TAudio::FeedbackFIFO;
	d->fPPM = nPPM;
	Plug (a->m_pHub, 1, d->pDevice);
	a->Run (3000);
	d->fLowest = d->fHighest = d->fLevel;
	a->Run (5000);
	CHECK (d->nRanDry == 0 && d->nRanOver == 0 && d->fHighest - d->fLowest < 48 * 2.5, "from %.0f to %.0f frames", d->fLowest, d->fHighest);
	CHECK (a->Output ().dry == 0 && a->Output ().refused == 0 && d->nJumps == 0, "dry %u, refused %u, %lu jumps", a->Output ().dry, a->Output ().refused, d->nJumps);
}

// ---- When it stops

// Every isochronous packet fails for 3 s, or the controller has no time for one in ten: the main loop goes on, and so does the sound after it
static void Fails (int nWhat, int, int)
{
	CSynth *a = Begin ();
	TAudio *d = NewAudio ("umc202hd");
	Plug (a->m_pHub, 1, d->pDevice);
	a->Run (1000);
	g_Fault = [nWhat] (TDevice *) { return !g_bIsochronous ? 0 : nWhat == 0 ? (int) Error : rand () % 10 ? 0 : (int) Missed; };
	const u64 nMoments = g_nMoment;
	a->m_Longest = 0;
	a->Run (3000);
	const md_usb_audio_info i = a->Info ();
	CHECK (i.errors > 5 && (i.stalls == 0 || nWhat == 1), "%u errors, %u stalls", i.errors, i.stalls);
	if (nWhat == 0) CHECK (i.failing && g_nMoment - nMoments < 3000, "it says so, and does not try all the time: %lu packets", g_nMoment - nMoments);
	CHECK (a->m_Longest < 100000, "a pass took %lu ms", a->m_Longest / 1000);
	g_Fault = nullptr;
	a->Run (1000);
	CHECK (!a->Info ().failing, "it is well again");
	CheckPlays (a, d, "after it");
}

// The controller gives a transfer back never: all are taken back and made again. If it goes on so, it is given up, with a word
static void Hangs (int nTimes, int, int)
{
	CSynth *a = Begin ();
	TAudio *d = NewAudio ("rubix24");
	Plug (a->m_pHub, 1, d->pDevice);
	a->Run (1000);
	int nLeft = nTimes;
	g_Fault = [&] (TDevice *p) { if (p != d->pDevice || !g_bIsochronous || nLeft == 0) return 0; nLeft--; return (int) Hang; };
	a->m_Longest = 0;
	a->Run (nTimes < 100 ? 2000 : 8000);
	g_Fault = nullptr;
	CHECK (a->m_Longest < 100000, "a pass took %lu ms", a->m_Longest / 1000);
	if (nTimes < 100)
	{
		a->Run (500);
		CHECK (a->Info ().stalls >= 1, "%u stalls", a->Info ().stalls);
		CheckPlays (a, d, "after it");
	}
	else CHECK (a->Info ().why && !a->Output ().running, "given up");
	d->MIDI.In.push_back ({ 0x09, 0x90, 60, 100 });
	a->Run (100);
	CHECK (a->m_nNotes == 1, "its MIDI goes on: %u", a->m_nNotes);
	Unplug (a->m_pHub, 1);
	a->Run (500);
	CheckNothingLeft ();
}

// It answers no request of its class: how long the main loop waits, and that it says so
static void NoAnswer (int nWhich, int, int)
{
	CSynth *a = Begin ();
	TAudio *d = NewAudio (nWhich % 2 ? "umc202hd" : "cmedia-headphone");
	auto Own = d->pDevice->Control;
	d->pDevice->Control = [=] (const TSetupData &S, u8 *p)
	{
		return (S.bmRequestType & 0x60) == 0x20 && (nWhich < 2 || S.wValue >> 8 == 2) ? (int) Hang : Own (S, p);
	};
	Plug (a->m_pHub, 1, d->pDevice);
	a->Run (12000);
	CHECK (a->m_Longest < 4500000, "a pass took %lu ms", a->m_Longest / 1000);
	CHECK (a->Info ().why && strstr (a->Info ().why, "answer"), "%s", a->Info ().why);
	CHECK (a->Info ().events == 1, "said %u times", a->Info ().events);
}

// The synth late: silence, the count, and the sound again
static void Late (int, int, int)
{
	CSynth *a = Begin ();
	TAudio *d = NewAudio ("umc202hd");
	Plug (a->m_pHub, 1, d->pDevice);
	a->Run (1000);
	a->m_bPlays = false;
	a->Run (100);
	a->m_bPlays = true;
	a->Run (300);
	CHECK (a->Output ().dry == 1 && d->nSilent > 4000, "dry %u, %lu silent", a->Output ().dry, d->nSilent);
	CHECK (d->nRanDry == 0 && a->Info ().errors == 0, "the interface ran dry");
	d->nJumps = 0;
	CheckPlays (a, d, "after it");
}

// Two of them: the first plays and the second is told no; the first goes, the second is plugged in again
static void Two (int, int, int)
{
	CSynth *a = Begin ();
	TAudio *d1 = NewAudio ("umc202hd"), *d2 = NewAudio ("rubix24");
	Plug (a->m_pHub, 1, d1->pDevice);
	a->Run (1000);
	Plug (a->m_pHub, 2, d2->pDevice);
	a->Run (1000);
	CHECK (a->Info ().why && strstr (a->Info ().why, "another") && a->Info ().events == 2 && !d2->bOpen, "the second: %s", a->Info ().why);
	CHECK (a->Output ().running, "the first plays on");
	d2->MIDI.In.push_back ({ 0x09, 0x90, 60, 100 });
	a->Run (100);
	CHECK (a->m_nNotes == 1, "the second's MIDI: %u notes", a->m_nNotes);
	Unplug (a->m_pHub, 1);
	a->Run (500);
	CHECK (!a->Output ().running, "the first has gone");
	Unplug (a->m_pHub, 2);
	a->Run (500);
	Plug (a->m_pHub, 2, d2->pDevice);
	a->Run (1000);
	CheckPlays (a, d2, "the second");
	Unplug (a->m_pHub, 2);
	a->Run (500);
	CheckNothingLeft ();
}

// Buffers that would lie across 64 KB
static void Across64K (int, int, int)
{
	CSynth *a = Begin ();
	g_bAcross64K = true;
	TAudio *d = NewAudio ("scarlett-18i8");
	Plug (a->m_pHub, 1, d->pDevice);
	a->Run (500);
	CheckPlays (a, d, "so");
}

// ---- A long time: every frame counted. For an adaptive or a synchronous one as many as the rate has, for an asynchronous
// one as many as its clock took; each once and in order; the DAC's clock 60 ppm away

static void Count (int nRate, int nKind, int nSeconds)
{
	static const char *const Names[] = { "hud-mx2", "hud-mx2", "made-full-asynchronous", "umc202hd", "umc202hd", "umc202hd" };
	const int nSync = nKind % 3 == 0 ? 2 : nKind % 3 == 1 ? 3 : 1;
	s_nRate = nRate;
	CSynth *a = Begin ();
	a->m_fPPM = 60;
	TAudio *d = NewAudio (Names[nKind], nSync);
	d->fPPM = nSync == 1 ? -120 : 0;
	Plug (a->m_pHub, 1, d->pDevice);
	a->Run (1000);
	CheckPlays (a, d, "at first");
	const u64 Start = g_Now, nFrames = d->nFrames;
	const double fLevel = d->fLevel;
	a->RunQuickly (nSeconds);
	const double fWanted = (g_Now - Start) * 1e-6 * d->TrueRate () + (nSync == 1 ? d->fLevel - fLevel : 0);
	const double fMore = (d->nFrames - nFrames) - fWanted;
	CHECK (fabs (fMore) < nRate / 1000 + 2, "%.1f frames more than %.0f", fMore, fWanted);
	CHECK (d->nRanDry == 0 && d->nRanOver == 0, "its buffer: dry %lu, over %lu", d->nRanDry, d->nRanOver);
	const md_usb_audio_info i = a->Info ();
	CHECK (a->Output ().dry == 0 && a->Output ().refused == 0 && d->nJumps == 0 && d->nWrong == 0, "dry %u, refused %u, %lu jumps, %lu wrong",
	       a->Output ().dry, a->Output ().refused, d->nJumps, d->nWrong);
	CHECK (i.errors == 0 && i.stalls == 0 && i.feedback_bad == 0, "%u errors, %u stalls, %u bad", i.errors, i.stalls, i.feedback_bad);
	if (nSeconds > 200) CHECK (abs (a->Output ().ppm - (60 - (int) d->fPPM)) <= 5, "the resampler: %d ppm", a->Output ().ppm);
}

// ---- the scenes

int main (int argc, char **argv)
{
	const bool bLong = argc > 1 && strcmp (argv[1], "long") == 0;
	if (bLong) { argc--; argv++; }

	std::vector<TRun> Runs;
	for (int i = 0; i < nKnown; i++)
	{
		for (unsigned nRate : Rates) for (int nMs = 1; nMs <= (bLong ? 3 : 1); nMs++) Runs.push_back ({ "real devices", Real, i, (int) nRate, nMs });
		if (bLong || i % 3 == 1) Runs.push_back ({ "the setting off", Off, i, 0, 0 });
	}
	Runs.push_back ({ "real devices", Real, 6, 48000, 3 });
	for (int i = 1; i <= (bLong ? 80 : 48); i++)
	{
		for (int nDevice : { 0, 4, 5, 6 })
		{
			if (!bLong && (i + nDevice) % 8) continue;
			Runs.push_back ({ "one transfer fails", AtMoment, nDevice, OneError, i });
			Runs.push_back ({ "one is refused", AtMoment, nDevice, OneStall, i });
			Runs.push_back ({ "one is missed", AtMoment, nDevice, OneMissed, i });
			Runs.push_back ({ "pulled out, and back", AtMoment, nDevice, PulledOut, i });
		}
	}
	for (int i = 1; i <= (bLong ? 40 : 2); i++) Runs.push_back ({ "in and out at random", Random, i, bLong ? 400 : 100, 0 });
	for (int i = 0; i < (bLong ? 10000 : 300); i += 100) Runs.push_back ({ "bad descriptors", BadDescriptors, i, i + 100, 0 });
	for (int i = 0; i < 12; i++) Runs.push_back ({ "what halted Circle's driver", Wrong, i, 0, 0 });
	for (int i = 0; i < 9; i++) for (int f = 0; f < 2; f++) Runs.push_back ({ "feedback lies", Lies, i, f, 0 });
	for (int i = 0; i < 4; i++) Runs.push_back ({ "feedback in other formats", OtherFormats, i, 0, 0 });
	for (int f = 0; f < 2; f++) for (int p : { 200, -200 }) Runs.push_back ({ "feedback by its buffer", ByFill, f, p, 0 });
	for (int i = 0; i < 2; i++) Runs.push_back ({ "all fail for a time", Fails, i, 0, 0 });
	for (int i : { 1, 2, 5, 1000 }) Runs.push_back ({ "the controller gives nothing back", Hangs, i, 0, 0 });
	for (int i = 0; i < 4; i++) Runs.push_back ({ "it does not answer", NoAnswer, i, 0, 0 });
	Runs.push_back ({ "the synth is late", Late, 0, 0, 0 });
	Runs.push_back ({ "two interfaces", Two, 0, 0, 0 });
	Runs.push_back ({ "buffers across 64 KB", Across64K, 0, 0, 0 });
	for (int k = 0; k < 6; k++) for (unsigned nRate : Rates)
	{
		Runs.push_back ({ bLong ? "an hour" : "ten seconds", Count, (int) nRate, k, bLong ? 3600 : 10 });
	}
	return RunScenes (Runs, argc, argv, bLong ? 300 : 60);
}
