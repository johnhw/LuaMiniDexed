// grain-test.cpp: the core grain's sounds (clip.cpp: files of every form, damaged ones, no memory; the computed ones) and its grains
// (when, where, how high, how loud, to which side). grain-test.sh runs it.
//	grain-test names		the parameters' names
//	grain-test play < voices	a phrase of each voice, its shape's number and its parameters a line, as 16 bits stereo
#include "clip.h"
#include "tonegenerator.h"
#include "arena.h"
#include <fatfs/ff.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <string>
#include <vector>
using namespace grain;
namespace grain { extern const TCoreInfo Info; }
#include "../cores/everycore.h"

const uint8_t *ff_file = 0;
uint32_t ff_size = 0, ff_fail_at = ~0u;
int ff_open_files = 0;

typedef CToneGenerator G;
struct Stereo { std::vector<float> L, R; };
static const unsigned Rate = 48000, Block = 128;
static int s_nFailed = 0;
static void Check (bool bOK, const std::string &rWhat, double fGot = 0)
{
	printf ("%s: %s (%g)\n", bOK ? "ok" : "FAILED", rWhat.c_str (), fGot);
	if (!bOK) s_nFailed++;
}

static std::vector<float> Values (const std::string &rVoice)
{
	std::vector<float> V (G::VoiceParams, 0);
	CDX7Notes::Init (V.data () + ParamCount);
	V[ParamGrainSize] = 100, V[ParamGrainRate] = 10, V[ParamTrack] = 100;
	for (size_t n = 0; n < rVoice.size ();)
	{
		const size_t nIs = rVoice.find ('=', n), nEnd = std::min (rVoice.find (' ', n), rVoice.size ());
		unsigned i = 0;
		while (i < G::VoiceParams && rVoice.substr (n, nIs - n) != Info.GetParamName (i)) i++;
		if (nIs == nEnd || n == nEnd) { }
		else if (i == G::VoiceParams) Check (false, "no such parameter: " + rVoice);
		else V[i] = atof (rVoice.c_str () + nIs + 1);
		n = nEnd + 1;
	}
	return V;
}
static G *Make (const std::string &rVoice, unsigned nRate = Rate)
{
	G *p = new G ({ G::MaxVoices, nRate });
	p->LoadVoiceParams (Values (rVoice).data ());
	p->SetVoices (G::MaxVoices);
	return p;
}
static Stereo Play (G *p, unsigned nFrames)
{
	Stereo X;
	while (X.L.size () < nFrames)
	{
		float B[2 * Block] = { 0 };
		p->Render (B, Block);
		X.L.insert (X.L.end (), B, B + Block), X.R.insert (X.R.end (), B + Block, B + 2 * Block);
	}
	for (auto *pX : { &X.L, &X.R }) for (float f : *pX) if (!(fabsf (f) < 2000)) { Check (false, "a finite sample", f); break; }
	return X;
}
static Stereo One (const std::string &rVoice, int nKey, unsigned nFrames, unsigned nRate = Rate)
{
	G *p = Make (rVoice, nRate);
	p->keydown (nKey, 127);
	const Stereo X = Play (p, nFrames);
	delete p;
	return X;
}
static double Power (const std::vector<float> &X, size_t nFrom = 0, size_t nTo = ~(size_t) 0)
{
	double f = 0;
	nTo = std::min (nTo, X.size ());
	for (size_t i = nFrom; i < nTo; i++) f += X[i] * X[i];
	return f / (nTo - nFrom);
}
static double Level (const Stereo &X, size_t nFrom = 0, size_t nTo = ~(size_t) 0)
{
	return 10 * log10 (Power (X.L, nFrom, nTo) + Power (X.R, nFrom, nTo) + 1e-20);
}
static double Partial (const std::vector<float> &X, double fHz, unsigned nRate = Rate)	// dB
{
	double c = 0, s = 0;
	for (size_t i = 0; i < X.size (); i++)
	{
		const double w = 0.5 - 0.5 * cos (2 * M_PI * i / X.size ()), a = 2 * M_PI * fHz * i / nRate;
		c += w * X[i] * cos (a), s += w * X[i] * sin (a);
	}
	return 20 * log10 (4 * sqrt (c * c + s * s) / X.size () + 1e-12);
}
// Where there is sound after silence
static std::vector<size_t> Starts (const Stereo &X, unsigned nQuiet = 400)
{
	std::vector<size_t> Out;
	size_t nLast = 0;
	bool bAny = false;
	for (size_t i = 0; i < X.L.size (); i++) if (fabsf (X.L[i]) + fabsf (X.R[i]) > 1e-7f)
	{
		if (!bAny || i - nLast > nQuiet) Out.push_back (i);
		nLast = i, bAny = true;
	}
	return Out;
}

static unsigned Load (const std::vector<uint8_t> &rFile, unsigned nFrames, unsigned nFormat, unsigned nChannels, float fRate, unsigned nRoot = 60)
{
	ff_file = rFile.data (), ff_size = rFile.size ();
	const unsigned n = CClip::Open ("x", 0, nFrames, nFormat, nChannels, fRate, nRoot);
	float f = 0;
	while (n > 0 && f >= 0 && f < 1) f = CClip::Step (n, 5000);
	if (f < 0) { CClip::Close (n); return 0; }
	return n;
}
static void Put (std::vector<uint8_t> &rFile, float f, unsigned nFormat)
{
	if (nFormat == 5) { uint8_t b[4]; memcpy (b, &f, 4); rFile.insert (rFile.end (), b, b + 4); return; }
	const int32_t n = (int32_t) (f * 2147483000.0);
	if (nFormat == 1) rFile.push_back ((uint8_t) ((n >> 24) + 128));
	else for (unsigned i = 4 - nFormat; i < 4; i++) rFile.push_back ((uint8_t) ((uint32_t) n >> 8 * i));
}

static int Render (void)
{
	static const struct { float fOn, fOff; int nKey, nVelocity; } Notes[] = {
		{ 0, 2, 60, 90 }, { 2.5f, 4, 72, 120 }, { 4.5f, 7.5f, 48, 90 }, { 4.5f, 7.5f, 55, 90 }, { 4.5f, 7.5f, 64, 90 } };
	char Name[100];
	int nShape;
	while (scanf ("%99s %d", Name, &nShape) == 2)
	{
		const unsigned n = CClip::Open ((TShape) nShape);
		while (CClip::Step (n, 0) < 1) { }
		float V[G::VoiceParams];
		for (float &f : V) if (scanf ("%f", &f) != 1) return 2;
		V[ParamSoundFile] = n;
		G *p = new G ({ G::MaxVoices, Rate });
		p->LoadVoiceParams (V);
		p->SetVoices (G::MaxVoices);
		Stereo X;
		float fPeak = 0;
		for (unsigned k = 0; k < 9 * Rate; k += Block)
		{
			for (const auto &r : Notes)
			{
				if (k / Block == (unsigned) (r.fOn * Rate) / Block) p->keydown (r.nKey, r.nVelocity);
				if (k / Block == (unsigned) (r.fOff * Rate) / Block) p->keyup (r.nKey);
			}
			const Stereo B = Play (p, Block);
			for (unsigned i = 0; i < Block; i++) for (float f : { B.L[i], B.R[i] })
			{
				fPeak = fmaxf (fPeak, fabsf (f));
				const int16_t s = (int16_t) (32767 * (f > 1 ? 1 : f < -1 ? -1 : f));
				fwrite (&s, 2, 1, stdout);
			}
			X.L.insert (X.L.end (), B.L.begin (), B.L.end ()), X.R.insert (X.R.end (), B.R.begin (), B.R.end ());
		}
		fprintf (stderr, "%-24s peak %6.1f dB, a side %6.1f dB, a chord %6.1f dB\n", Name, 20 * log10 (fPeak), Level (X, Rate / 2, 2 * Rate) - 3, Level (X, 5 * Rate, 7 * Rate) - 3);
		delete p;
		CClip::Close (n);
	}
	return 0;
}

// A TG that makes its grains of what another plays: that one is a function of the time here
template <typename F> static Stereo Live (G *p, unsigned nFrames, F Source, size_t nFrom = 0)
{
	Stereo X;
	for (size_t n = nFrom; X.L.size () < nFrames; n += Block)
	{
		float S[Block];
		for (unsigned i = 0; i < Block; i++) S[i] = Source (n + i);
		CTap::Begin ();
		if (CTap::IsWanted (0)) CTap::Give (0, S, 0, 0, Block);
		const Stereo B = Play (p, Block);
		X.L.insert (X.L.end (), B.L.begin (), B.L.end ()), X.R.insert (X.R.end (), B.R.begin (), B.R.end ());
	}
	return X;
}
static G *MakeLive (const std::string &rVoice)
{
	const unsigned nRing = CClip::OpenRing (Rate, 10);
	while (CClip::Step (nRing, 0) < 1) { }
	G *p = new G ({ G::MaxVoices, Rate, 1, 2 });
	p->SetNumber (2);
	CTap::Begin (), CTap::Begin ();			// (what the test before gave is over)
	p->LoadVoiceParams (Values ("sound.file=" + std::to_string (nRing) + " sound.tg=1 grain.rate=40 grain.size=100 width=0 env.rate1=99 env.rate4=99 " + rVoice).data ());
	p->SetVoices (G::MaxVoices);
	return p;
}
static void EndLive (G *p)
{
	delete p;
	for (unsigned n = 1; n <= CClip::MaxClips; n++) CClip::Close (n);
}
static float Sine (size_t n, double fHz)	{ return 0.3f * sin (2 * M_PI * fHz * n / Rate); }
// How much of it is not at fHz or close by (the grains' comings and goings): dB
static double Besides (const std::vector<float> &X, double fHz)
{
	double c = 0, s = 0, t = 0;
	std::vector<float> Rest = X;
	for (size_t i = 0; i < X.size (); i++) Rest[i] *= pow (sin (M_PI * i / X.size ()), 4);
	const double fAll = Power (Rest);
	// (by a few narrow bands taken out one after the other)
	for (double f = fHz - 120; f <= fHz + 120; f += (double) Rate / Rest.size ())
	{
		c = s = 0;
		for (size_t i = 0; i < Rest.size (); i++) { const double a = 2 * M_PI * f * i / Rate; c += Rest[i] * cos (a), s += Rest[i] * sin (a); }
		c *= 2.0 / Rest.size (), s *= 2.0 / Rest.size ();
		for (size_t i = 0; i < Rest.size (); i++) { const double a = 2 * M_PI * f * i / Rate; Rest[i] -= c * cos (a) + s * sin (a); }
	}
	for (float f : Rest) t += f * f;
	return 10 * log10 (t / Rest.size () + 1e-20) - 10 * log10 (fAll + 1e-20);
}
static void TestLive (void)
{
	char Text[200];
	// As it is played, at its pitch; higher, lower, backwards, and no jump where the ring goes round or is written
	for (const char *pVoice : { "track=0", "coarse=12", "coarse=24 grain.size=400", "coarse=-12 grain.size=400", "track=0 grain.reverse=100", "track=0 grain.position=99.9 grain.size=300" })
	{
		G *p = MakeLive (pVoice);
		const double fHz = strstr (pVoice, "=12") ? 1000 : strstr (pVoice, "=24") ? 2000 : strstr (pVoice, "-12") ? 250 : 500;
		p->keydown (60, 127);
		Live (p, 11 * Rate, [] (size_t n) { return Sine (n, 500); });
		const size_t nAt = 11 * Rate / Block * Block + Block;
		const Stereo X = Live (p, Rate / 4, [] (size_t n) { return Sine (n, 500); }, nAt - Block + (nAt - Block < 11 * Rate ? Block : 0));
		const double f = Besides (X.L, fHz);
		sprintf (Text, "of another TG, %s: all at %g Hz, %.1f dB besides", pVoice, fHz, f);
		Check (f < -45 && Level (X) > -25, Text, Level (X));
		EndLive (p);
	}
	// How long ago: a knock is heard so much later. And how late at the soonest
	for (double fPosition : { 0.0, 5.0, 50.0 })
	{
		G *p = MakeLive ("track=0 grain.size=40 grain.rate=100 grain.position=" + std::to_string (fPosition));
		p->keydown (60, 127);
		const std::vector<size_t> nStart = Starts (Live (p, 7 * Rate, [] (size_t n) { return n >= Rate && n < Rate + 50 ? 0.5f : 0; }));
		const double fMs = nStart.empty () ? -1 : (nStart[0] - (double) Rate) * 1000 / Rate, fDue = fPosition * 0.01 * 524288 / Rate * 1000;
		sprintf (Text, "position %g: %.1f ms later", fPosition, fMs);
		Check (fMs >= fDue - 1 && fMs < fDue + 8, Text, fDue);
		EndLive (p);
	}
	// Frozen: what comes then is not heard, and what was there is, for as long as one likes, past the place where the samples are numbered anew
	{
		G *p = MakeLive ("track=0 grain.spray=10 grain.position=10 grain.jitter=100");
		auto Two = [] (size_t n) { return n < 3 * Rate ? Sine (n, 500) : Sine (n, 1700); };
		p->keydown (60, 127);
		Live (p, 3 * Rate - Block, Two);
		p->SetVoiceParam (ParamSoundFreeze, 1);
		Live (p, 20 * Rate, Two, 3 * Rate);
		Stereo X = Live (p, Rate, Two, 23 * Rate);
		Check (Partial (X.L, 1700) < Level (X) - 40 && Level (X) > -30, "frozen: the old one alone, 20 seconds on", Level (X));
		p->SetVoiceParam (ParamSoundFreeze, 0);
		Live (p, 4 * Rate, Two, 24 * Rate);
		X = Live (p, Rate, Two, 28 * Rate);
		Check (Partial (X.L, 500) < Level (X) - 40 && Level (X) > -30, "and going on again: the new one alone", Level (X));
		EndLive (p);
	}
	// What goes round: none, some, and all there is, loud: it stays within bounds
	for (int nFeedback : { 0, 50, 100 })
	{
		G *p = MakeLive ("track=0 grain.position=5 grain.spray=4 grain.size=200 level=" + std::string (nFeedback == 100 ? "24" : "0") + " sound.feedback=" + std::to_string (nFeedback));
		for (int k : { 60, 64, 67, 71 }) if (k == 60 || nFeedback == 100) p->keydown (k, 127);
		auto Burst = [] (size_t n) { return n < Rate / 4 ? Sine (n, 500) : 0; };
		Live (p, 3 * Rate, Burst);
		const Stereo X = Live (p, 2 * Rate, Burst, 3 * Rate);
		if (nFeedback == 100) Live (p, 20 * Rate, Burst, 5 * Rate);
		const Stereo Y = nFeedback == 100 ? Live (p, 2 * Rate, Burst, 25 * Rate) : X;
		sprintf (Text, "feedback %d: %.1f dB, later %.1f", nFeedback, Level (X), Level (Y));
		Check (nFeedback == 0 ? Level (X) < -150 : nFeedback == 50 ? Level (X) > -90 && Level (X) < -12 : fabs (Level (X) - Level (Y)) < 6, Text);
		EndLive (p);
	}
	// Its own number: nothing comes from elsewhere. None: the kernel's own sound again. Nobody left: nothing is copied
	{
		G *p = MakeLive ("track=0 sound.tg=3");
		p->keydown (60, 127);
		Check (Level (Live (p, Rate, [] (size_t n) { return Sine (n, 500); })) < -150, "of itself, with no feedback: silence");
		p->SetVoiceParam (ParamSoundTg, 1);
		const bool bWanted = CTap::IsWanted (0) && CTap::IsWanted (2);
		p->SetVoiceParam (ParamSoundTg, 0);
		Check (bWanted && !CTap::IsWanted (0) && !CTap::IsWanted (2), "a TG's sound is copied while it is wanted");
		EndLive (p);
	}
}

int main (int argc, char **argv)
{
	if (argc > 1 && !strcmp (argv[1], "names"))
	{
		for (unsigned i = 0; i < G::VoiceParams; i++) printf ("%s ", Info.GetParamName (i));
		return 0;
	}
	const size_t nMemory = 24 << 20;
	void *const pMemory = aligned_alloc (4096, nMemory);
	CArena::Large ().Setup (pMemory, nMemory);
	if (argc > 1) return Render ();
	char Text[200];

	// The sounds: each form of a file, the same
	const double fTone = 261.6256;
	for (unsigned nFormat : { 1u, 2u, 3u, 4u, 5u }) for (unsigned nChannels : { 1u, 2u, 3u })
	{
		std::vector<uint8_t> File;
		for (unsigned i = 0; i < 20000; i++) for (unsigned c = 0; c < nChannels; c++) Put (File, c == 2 ? 0.9f : (c + 1) * 0.3f * sinf (0.01f * i), nFormat);
		const unsigned n = Load (File, 20000, nFormat, nChannels, 44100);
		float fOff = n > 0 ? 0 : 99;
		if (n > 0) for (unsigned c = 0; c < 2; c++) for (unsigned i = 0; i < 20000; i++)
			fOff = fmaxf (fOff, fabsf (CClip::Get (n)->GetSide (c)[i] / 32768.0f - ((nChannels > 1 ? c : 0) + 1) * 0.3f * sinf (0.01f * i)));
		sprintf (Text, "a file of %u (5: a float) bytes a sample, %u channels", nFormat, nChannels);
		Check (fOff < (nFormat == 1 ? 0.009f : 0.0002f) && CClip::Get (n)->GetSides () == (nChannels > 1 ? 2u : 1u), Text, fOff);
		CClip::Close (n);
	}
	{
		const size_t nFree = CArena::Large ().GetFree ();
		std::vector<uint8_t> File (40000);
		ff_fail_at = 20000;
		Check (Load (File, 20000, 2, 1, 44100) == 0 && !CClip::NoMemory (), "a card that fails");
		ff_fail_at = ~0u;
		Check (Load (File, 30000, 2, 1, 44100) == 0, "a file shorter than it says");
		Check (Load (File, 200000000, 2, 1, 44100) == 0 && CClip::NoMemory (), "one that is too large");
		Check (Load (File, 20000, 7, 1, 44100) == 0 && Load (File, 20000, 2, 0, 44100) == 0 && Load (File, 20000, 2, 1, NAN) == 0
			&& Load (File, 3, 2, 1, 44100) == 0 && Load (File, 0xFFFFFFFFu, 2, 1, 44100) == 0, "numbers that cannot be");
		std::vector<unsigned> All;
		for (unsigned n; (n = Load (File, 1000, 2, 1, 44100)) > 0;) All.push_back (n);
		Check (All.size () == CClip::MaxClips && CClip::NoMemory (), "no more than there is place for", All.size ());
		for (unsigned n : All) CClip::Close (n);
		CClip::Step (3, 100), CClip::Close (3), CClip::Close (0), CClip::Close (999);
		Check (CArena::Large ().GetFree () == nFree && ff_open_files == 0, "all memory given back, and every file closed", ff_open_files);
	}
	for (int s = 0; s < Shapes; s++)
	{
		const unsigned n = CClip::Open ((TShape) s);
		while (CClip::Step (n, 0) < 1) { }
		const CClip *p = CClip::Get (n);
		int nPeak = 0;
		double f = 0, fJump = 0;
		for (unsigned i = 0; i < p->GetFrames (); i++)
		{
			const int x = p->GetSide (0)[i];
			nPeak = std::max (nPeak, abs (x)), f += (double) x * x;
			if (i % 512 == 0 && i > 0) fJump = fmax (fJump, abs (x - 2 * p->GetSide (0)[i - 1] + p->GetSide (0)[i - 2]));
		}
		f = 10 * log10 (f / p->GetFrames ()) - 90.3;
		sprintf (Text, "shape %d: %.1f dB, its peak %d, the sharpest corner between two steps %g", s, f, nPeak, fJump);
		Check (f > -28 && f < -12 && nPeak < 32700, Text, f);
		CClip::Close (n);
	}

	// A plain tone to cut from: two seconds, mono; its first half silent; and a stereo one
	std::vector<uint8_t> Tone, Late, Both;
	for (unsigned i = 0; i < 88200; i++)
	{
		const float f = 0.5f * sinf ((float) fmod (2 * M_PI * fTone * i / 44100, 2 * M_PI));
		Put (Tone, f, 2), Put (Late, i < 44100 ? 0 : f, 2), Put (Both, f, 2), Put (Both, 0, 2);
	}
	const unsigned nTone = Load (Tone, 88200, 2, 1, 44100), nLate = Load (Late, 88200, 2, 1, 44100), nBoth = Load (Both, 88200, 2, 2, 44100), nHigh = Load (Tone, 88200, 2, 1, 44100, 72);
	const std::string T = "sound.file=" + std::to_string (nTone) + " ", L = "sound.file=" + std::to_string (nLate) + " ", B = "sound.file=" + std::to_string (nBoth) + " ",
			  H = "sound.file=" + std::to_string (nHigh) + " ";

	// The pitch: the key's, at any rate, with the root, the tuning, the key track
	for (unsigned nRate : { 44100u, 48000u, 96000u, 192000u })
	{
		const Stereo X = One (T + "grain.size=400 grain.spray=50 grain.rate=20", 67, nRate, nRate);
		const double fHz = fTone * exp2 (7 / 12.0);
		const double fAt = Partial (X.L, fHz, nRate), fBeside = std::max (Partial (X.L, fHz * 1.03, nRate), Partial (X.L, fHz * 0.97, nRate));
		sprintf (Text, "a key's pitch, at %u Hz: so many dB above what is beside it", nRate);
		Check (fAt - fBeside > 12 && fAt > -40, Text, fAt - fBeside);
	}
	auto Pitched = [&] (const std::string &rVoice, int nKey, double fHz)
	{
		const Stereo X = One (rVoice + " grain.size=400 grain.spray=50 grain.rate=20", nKey, Rate);
		return Partial (X.L, fHz) - std::max (Partial (X.L, fHz * 1.05), Partial (X.L, fHz * 0.95));
	};
	double f = Pitched (T + "sound.root=72", 72, fTone);
	Check (f > 12, "its root", f);
	f = Pitched (H, 72, fTone);
	Check (f > 12, "the file's own root", f);
	f = Pitched (T + "track=0", 84, fTone);
	Check (f > 12, "no key track", f);
	f = Pitched (T + "coarse=-12", 72, fTone);
	Check (f > 12, "coarse", f);

	// When: even ones to the sample, in blocks or not; and by chance, as many
	{
		const std::vector<size_t> S = Starts (One (T + "grain.position=10 grain.rate=12.5 grain.size=20", 60, 2 * Rate));
		size_t nWorst = 0;
		for (size_t i = 2; i < S.size (); i++) nWorst = std::max (nWorst, (size_t) labs ((long) (S[i] - S[i - 1]) - 3840));
		Check (S.size () == 25 && nWorst <= 1, "12.5 a second, evenly (but the first, which its envelope lets in)", nWorst);
		const double fMany = Starts (One (T + "grain.position=10 grain.rate=6 grain.size=2 grain.jitter=100", 60, 600 * Rate), 50).size ();
		Check (fMany > 3350 && fMany < 3750, "3600 in ten minutes by chance, less those that fall together", fMany);
		const std::vector<size_t> U = Starts (One (T + "grain.position=10 grain.rate=5 grain.size=20 grain.rate_track=100", 72, 2 * Rate));
		Check (U.size () == 20, "twice as many an octave up", U.size ());
	}
	// A quick row of them is a tone of the rate's pitch, and clean, though its period is no whole number of frames
	{
		const Stereo X = One (T + "track=0 grain.rate=261.6256 grain.rate_track=100 grain.size=3 grain.position=10", 69, Rate);
		const double fOne = Partial (X.L, 440), fBetween = std::max (Partial (X.L, 660), Partial (X.L, 1100));
		Check (fOne - fBetween > 45, "a row at 440 Hz: its first partial above what is between", fOne - fBetween);
	}
	// Where: the position, the spray, the scan; forwards and back
	Check (Level (One (L + "grain.position=20", 60, Rate)) < -120, "from the silent half");
	Check (Level (One (L + "grain.position=70", 60, Rate)) > -40, "from the other");
	{
		const Stereo X = One (L + "grain.scan=100 grain.rate=40", 60, 2 * Rate);
		Check (Level (X, 0, 0.9 * Rate) < -120 && Level (X, 1.1 * Rate, 1.9 * Rate) > -40, "scanned as fast as it is", Level (X, 0, 0.9 * Rate));
		const Stereo Y = One (L + "grain.scan=50 grain.rate=40", 72, 4 * Rate);
		Check (Level (Y, 0, 1.5 * Rate) < -120 && Level (Y, 2.2 * Rate, 3.8 * Rate) > -40, "and at half that, an octave up", Level (Y, 0, 1.5 * Rate));
		const Stereo Z = One (L + "grain.scan=-100 grain.rate=40 grain.position=99", 60, 2 * Rate);
		Check (Level (Z, 0.1 * Rate, 0.8 * Rate) > -40 && Level (Z, 1.2 * Rate, 1.8 * Rate) < -120, "and backwards", Level (Z, 1.2 * Rate, 1.8 * Rate));
	}
	f = Level (One (T + "grain.reverse=100", 60, Rate)) - Level (One (T, 60, Rate));
	Check (fabs (f) < 0.5, "as loud backwards", f);
	// How loud: about the same however many there are
	{
		double fLeast = 99, fMost = -99;
		for (const char *p : { "20 grain.size=100", "50 grain.size=100", "100 grain.size=200", "200 grain.size=300", "40 grain.size=30" })
		{
			const double x = Level (One (T + "grain.spray=100 grain.jitter=100 grain.rate=" + p, 60, 4 * Rate));
			fLeast = fmin (fLeast, x), fMost = fmax (fMost, x);
		}
		Check (fMost - fLeast < 6, "as loud however many there are, to some dB", fMost - fLeast);
		Check (fMost < -5 && fLeast > -32, "and not too loud or soft", fMost);
	}
	// To which side
	{
		const Stereo M = One (T, 60, Rate), W = One (T + "width=100 grain.jitter=100 grain.rate=40", 60, 10 * Rate);
		Check (M.L == M.R, "no width: mono");
		f = 10 * log10 (Power (W.L) / Power (W.R));
		Check (fabs (f) < 2 && W.L != W.R, "a width: both sides, as loud", f);
		const Stereo X = One (B + "width=100 grain.jitter=100 grain.rate=40", 60, 4 * Rate);
		f = 10 * log10 (Power (X.L) / Power (X.R));
		Check (f > 6, "a stereo sound's left is on the left", f);
	}
	// The window's shape: where a grain is loudest
	{
		double a[3];
		unsigned k = 0;
		for (const char *p : { "-100", "0", "100" })
		{
			const Stereo X = One (T + "grain.rate=0.1 grain.size=500 grain.shape=" + p, 60, Rate / 2);
			size_t nBest = 0;
			for (size_t i = 0; i < X.L.size (); i++) if (fabsf (X.L[i]) > fabsf (X.L[nBest])) nBest = i;
			a[k++] = nBest / (Rate * 0.5);
		}
		sprintf (Text, "its shape: loudest at %.2f, %.2f and %.2f of it", a[0], a[1], a[2]);
		Check (a[0] < 0.1 && fabs (a[1] - 0.5) < 0.05 && a[2] > 0.9, Text);
	}
	// A script's own: to the frame, and as it says
	{
		G *p = Make (T + "width=100");
		Check (p->Ask ({ 1000, 0.1f, 0.05f, 12, 1, -1, 0, false }) && p->Ask ({ 20000, 0.1f, 0.05f, 0, 1, 1, 0, true }) && p->GetGrains () == 2, "two asked for");
		const Stereo X = Play (p, Rate);
		size_t nL = 0, nR = 0;
		while (nL < Rate && fabsf (X.L[nL]) < 1e-6f) nL++;
		while (nR < Rate && fabsf (X.R[nR]) < 1e-6f) nR++;
		sprintf (Text, "the left from frame %zu, the right from %zu", nL, nR);
		Check (labs ((long) nL - 1000) < 12 && labs ((long) nR - 20000) < 12 && p->GetGrains () == 0, Text);
		unsigned n = 0;
		while (p->Ask ({ 0, 0, 1, 0, 1, 0, 0, false })) n++;
		Check (n == G::MostGrains, "no more than there are", n);
		p->SetVoices (4);
		Play (p, 2 * Rate);
		for (n = 0; p->Ask ({ 0, 0, 1, 0, 1, 0, 0, false }); n++) { }
		Check (n == G::MostGrains / 4, "fewer notes, fewer grains", n);
		CClip::Get (nTone);
		Check (G::IsClipUsed (CClip::Get (nTone)) && !G::IsClipUsed (CClip::Get (nLate)), "the sound is known to be used");
		G::ClearClips ();
		Check (!G::IsClipUsed (CClip::Get (nTone)) && p->GetGrains () == 0, "and no more, all cleared");
		delete p;
	}
	// A note let go ends, and its grains with it
	{
		G *p = Make (T + "env.rate4=70 grain.size=1000 grain.rate=20");
		for (int k = 0; k < 20; k++) p->keydown (40 + k, 100), Play (p, Block);
		for (int k = 0; k < 20; k++) p->keyup (40 + k);
		const Stereo X = Play (p, 4 * Rate);
		Check (p->GetGrains () == 0 && Level (X, 3 * Rate, 4 * Rate) < -150, "let go: silence, and no grain left", p->GetGrains ());
		delete p;
	}
	// Anything at all: nothing outside the sound is read (the sanitisers), and every sample is a number
	srand (1);
	for (unsigned n = 0; n < 300; n++)
	{
		std::vector<float> V = Values (n % 2 ? T : B);
		for (unsigned i = 1; i < G::VoiceParams; i++) if (rand () % 3 == 0) V[i] = (rand () % 20001 - 10000) * (rand () % 2 ? 1 : 0.01f);
		G *p = new G ({ G::MaxVoices, n % 5 ? Rate : 192000 });
		p->LoadVoiceParams (V.data ());
		p->SetVoices (1 + rand () % G::MaxVoices);
		for (unsigned k = 0; k < 20; k++) p->keydown (rand () % 128, 1 + rand () % 127), Play (p, Block * (1 + rand () % 8)), p->MoveVoiceParam (1 + rand () % (G::VoiceParams - 1), k % 4 ? rand () % 2000 - 1000 : NAN);
		p->Ask ({ (unsigned) rand () % 1000, 9, 1e9f, 1e9f, -5, 7, 3, true });
		Play (p, Block * 40);
		delete p;
	}
	Check (true, "300 voices of any numbers");
	// A panic ends the grains that a script asked for, those that wait too
	{
		G *p = Make ("sound.file=" + std::to_string (nTone));
		p->Ask ({ 0, 0, 6, 0, 1, 0, 0, false });
		p->Ask ({ 3 * Rate, 0, 6, 0, 1, 0, 0, false });
		const double fBefore = Level (Play (p, 2 * Rate));
		p->Control (G::ControlPanic, 0);
		Play (p, 2 * Block);
		const double fAfter = Level (Play (p, 2 * Rate));
		Check (fBefore > -60 && fAfter < -150, "a script's grains after a panic, dB", fAfter);
		delete p;
	}
	// A TG that has gone to another synth holds no clip, though its grains never ended
	{
		G *p = Make ("sound.file=" + std::to_string (nTone));
		p->Ask ({ 0, 0, 6, 0, 1, 0, 0, false });
		Play (p, Block);
		p->SetVoiceParam (ParamSoundFile, 0);
		Play (p, Block);
		const bool bUsed = G::IsClipUsed (CClip::Get (nTone));
		for (unsigned i = 0; i < 3; i++) CTap::Begin ();	// (chunks that it has no part in)
		Check (bUsed && !G::IsClipUsed (CClip::Get (nTone)), "a clip is free once its TG is not played any more");
		delete p;
	}
	// Its envelopes go at the speed of every other synth's (twice as fast, it is at the top in less than a second)
	{
		G *p = Make ("eg1.rate1=30 eg1.level1=99 eg1.level2=99 eg1.level3=99 route1.source=" + std::to_string ((unsigned) CNoteMod::SourceEG) + " route1.target=3 route1.depth=1");
		p->keydown (60, 100);
		Play (p, Rate);
		const double fHalf = p->m_NoteMod[0].Own[0].nLevel;
		Play (p, 2 * Rate);
		const double fAll = p->m_NoteMod[0].Own[0].nLevel;
		Check (p->m_Mod.IsUsed () && fAll > 0 && fHalf / fAll > 0.4 && fHalf / fAll < 0.85, "EG 1 after one second of two, of its top", fHalf / fAll);
		delete p;
	}
	// What every core's notes do
	auto Any = [] { return Make ("env.rate4=90 grain.rate=100 grain.size=50 grain.spray=20"); };
	GivenUp (Any, false, Check);
	Keys (Any, Check);
	for (unsigned n : { nTone, nLate, nBoth, nHigh }) CClip::Close (n);
	TestLive ();
	free (pMemory);
	printf ("%d failed\n", s_nFailed);
	return s_nFailed > 0;
}
