// cores-over-test.cpp: engine.oversampling in every synth core (see oversample-test.sh). At each factor a core's
// note has the pitch, the level and the envelopes that it has with the least; what is no harmonic of it falls; and it ends
// in silence, and can begin again
#include <math.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include <complex>
#include <fstream>
#include <map>
#include <sstream>
#include <string>
#include <vector>
#include "synthengine.h"
#include <fatfs/ff.h>
// (the pad's files: none is opened here)
const uint8_t *ff_file = 0;
uint32_t ff_size = 0, ff_fail_at = 0;
int ff_open_files = 0;
volatile unsigned g_nTraceMask = 0;
void TraceWrite (unsigned, const char *, ...) {}

static int s_nFailed = 0;
static void Check (bool bOK, const char *pCore, unsigned nTimes, const char *pWhat, double f = 0)
{
	if (bOK) return;
	s_nFailed++;
	printf ("FAILED: %s at %ux: %s (%g)\n", pCore, nTimes, pWhat, f);
}
static double dB (double f)	{ return 20 * log10 (f + 1e-12); }

typedef std::vector<float> Sound;
static const unsigned Rate = 48000, Chunk = 256;

// A voice whose notes hold, with the sound of one plain wave, is made by the parameters' names (Make). What is
// otherwise in a core is in tests/host/NAME/steady.txt: lines of a parameter and its value (as C++ has it); "bands"
// if its sound has no harmonics to measure; # begins a comment
struct TSteady
{
	std::map<std::string, float> Values;
	bool bBands = false;
};
static std::string s_Tests;
static const TSteady &Steady (const char *pName)
{
	static std::map<std::string, TSteady> Known;
	const auto i = Known.find (pName);
	if (i != Known.end ()) return i->second;
	TSteady &r = Known[pName];
	std::ifstream File (s_Tests + "/" + pName + "/steady.txt");
	for (std::string Line; std::getline (File, Line); )
	{
		std::istringstream Words (Line.substr (0, Line.find ('#')));
		std::string Name;
		float f;
		if (!(Words >> Name)) continue;
		if (Name == "bands") r.bBands = true;
		else if (Words >> f) r.Values[Name] = f;
		else printf ("FAILED: %s/steady.txt: %s: no value\n", pName, Name.c_str ()), exit (1);
	}
	return r;
}

static CTG *Make (unsigned nCore, unsigned nTimes, bool bBright)
{
	const TCoreInfo *pInfo = CSynthEngine::GetCoreInfo (nCore);
	CTG *p = (*pInfo->pCreate) (Rate, nTimes, 0, 0);
	p->SetInfo (pInfo);
	const TSteady &rSteady = Steady (pInfo->pName);
	for (unsigned n = 0; n < pInfo->nVoiceParams; n++)
	{
		const char *q = pInfo->GetParamName (n);
		auto Has = [q] (const char *pPart) { return strstr (q, pPart) != 0; };
		if (Has ("lfo") || Has ("eg") || Has ("route")) continue;		// (the host's: none)
		float f = 0;
		if (Has ("env.rate4")) f = 60;				// (a DX7's envelope: on at once, off soon)
		else if (Has ("env.level4")) f = 0;
		else if (Has ("env.rate") || Has ("env.level") || Has ("env.output_level")) f = 99;
		else if (Has ("attack") || Has ("decay")) f = 0;
		else if (Has ("release")) f = 50;
		else if (Has ("sustain")) f = 99;
		else if (!strcmp (q, "osc1.wave")) f = 3;		// (a saw)
		else if (!strcmp (q, "osc1.track")) f = 1;
		else if (!strcmp (q, "osc1.width")) f = 30;
		else if (!strcmp (q, "filter.cutoff")) f = bBright ? 136 : 80;
		else if (!strcmp (q, "filter.type")) f = 1;
		const auto i = rSteady.Values.find (q);
		p->SetVoiceParam (n, i == rSteady.Values.end () ? f : i->second);
	}
	for (const auto &r : rSteady.Values)
	{
		unsigned n = 0;
		while (n < pInfo->nVoiceParams && r.first != pInfo->GetParamName (n)) n++;
		if (n == pInfo->nVoiceParams) printf ("FAILED: %s/steady.txt: no parameter %s\n", pInfo->pName, r.first.c_str ()), exit (1);
	}
	return p;
}

// (the left side)
static Sound Play (CTG *p, unsigned nChunks)
{
	Sound S;
	static float Out[2 * Chunk];
	for (unsigned i = 0; i < nChunks; i++)
	{
		p->Render (Out, Chunk);
		S.insert (S.end (), Out, Out + Chunk);
	}
	return S;
}

// Below 18 kHz, of a steady tone near f: its harmonics' level, and that of all else. f is found first
static void Parts (const Sound &S, unsigned nFrom, double &f, double &fHarmonics, double &fRest)
{
	const unsigned n = 8192;
	auto At = [&] (double f)
	{
		std::complex<double> a = 0, w = 1, d = std::polar (1.0, -2 * M_PI * f / Rate);
		for (unsigned i = 0; i < n; i++, w *= d)
		{
			// (Blackman-Harris: 92 dB beside it)
			const double t = 2 * M_PI * i / n;
			a += w * (0.35875 - 0.48829 * cos (t) + 0.14128 * cos (2 * t) - 0.01168 * cos (3 * t)) * (double) S[nFrom + i];
		}
		return std::norm (a);
	};
	double fStep = f * 0.01;
	for (int k = 0; k < 24; k++, fStep *= 0.6)
	{
		const double a = At (f - fStep), b = At (f), c = At (f + fStep);
		if (a > b && a > c) f -= fStep; else if (c > b) f += fStep;
	}
	fHarmonics = fRest = 0;
	const double fBin = (double) Rate / n;
	for (double g = 100; g < 18000; g += fBin)
	{
		const double fNear = fabs (g / f - floor (g / f + 0.5)) * f;
		(fNear < 6 * fBin ? fHarmonics : fRest) += At (g);
	}
	fHarmonics = sqrt (fHarmonics), fRest = sqrt (fRest);
}

int main (int argc, char **argv)
{
	s_Tests = argv[1];
	for (unsigned c = 0; CSynthEngine::GetCoreInfo (c) != 0; c++)
	{
		const char *pName = CSynthEngine::GetCoreInfo (c)->pName;
		const bool bPad = Steady (pName).bBands;
		double fRest1 = 0, fPitch1 = 0;
		Sound First;
		std::string Rests;
		for (unsigned nTimes : { 1, 2, 4, 8, 16, 32 })
		{
			// A high, bright note
			CTG *p = Make (c, nTimes, true);
			p->keydown (100, 127);
			if (!bPad)
			{
				Sound S = Play (p, 110);
				double f = 440 * pow (2, (100 - 69) / 12.0), fHarmonics, fRest;
				Parts (S, 8192, f, fHarmonics, fRest);
				const double fDown = dB (fRest / fHarmonics);
				if (nTimes == 1) fRest1 = fDown, fPitch1 = f;
				char Text[40];
				snprintf (Text, sizeof Text, " %.0f", fDown);
				Rests += Text;
				Check (fabs (1200 * log2 (f / fPitch1)) < 0.1, pName, nTimes, "its pitch, cents", 1200 * log2 (f / fPitch1));
				Check (fDown < fRest1 + 1, pName, nTimes, "more beside the harmonics", fDown);
				if (!strcmp (pName, "square") && nTimes >= 4) Check (fDown < fRest1 - 20, pName, nTimes, "still aliased", fDown);
				if (!strcmp (pName, "sid") && nTimes >= 4) Check (fDown < fRest1 - 3, pName, nTimes, "no better", fDown);
			}
			delete p;

			// A low one, held and let go: its level all along
			p = Make (c, nTimes, false);
			p->keydown (48, 100);
			Sound S = Play (p, 90);
			p->keyup (48);
			const Sound Tail = Play (p, 60);
			S.insert (S.end (), Tail.begin (), Tail.end ());
			if (nTimes == 1) First = S;
			double fMost = 0, fPeak = 0;
			for (unsigned i = 0; i + 2048 <= S.size (); i += 2048)
			{
				double a = 0, b = 0;
				for (unsigned k = i; k < i + 2048; k++) a += S[k] * S[k], b += First[k] * First[k];
				fPeak = std::max (fPeak, b);
				if (b > fPeak * 1e-4) fMost = std::max (fMost, fabs (10 * log10 (a / b)));
			}
			Check (fPeak > 1e-4, pName, nTimes, "it sounds", fPeak);
			Check (fMost < 0.3, pName, nTimes, "its level from beginning to end, dB", fMost);

			// Then silence, no less; and it begins again as it did
			unsigned nDown, nPedals, n = 0;
			while (p->GetVoiceCount (nDown, nPedals) != 0 && n++ < 4000) Play (p, 1);
			Play (p, 24);
			bool bSilent = true;
			for (float f : Play (p, 8)) if (f != 0) bSilent = false;
			Check (n < 4000 && bSilent, pName, nTimes, "it ends in silence", n);
			p->keydown (48, 100);
			S = Play (p, 40);
			double a = 0, b = 0;
			for (unsigned k = 4096; k < S.size (); k++) a += S[k] * S[k], b += First[k] * First[k];
			Check (fabs (10 * log10 (a / b)) < (bPad ? 3 : 0.3), pName, nTimes, "it begins again, dB", 10 * log10 (a / b));
			p->ClearSound ();
			bSilent = true;
			for (float f : Play (p, 8)) if (f != 0) bSilent = false;
			Check (bSilent, pName, nTimes, "cleared, silent at once");

			// Notes at any moment and of every pitch: nothing out of its bounds (the sanitisers')
			for (unsigned k = 0; k < 60; k++)
			{
				p->keydown (k * 37 % 128, 1 + k * 53 % 127, k * 211 % 5000);
				p->keyup (k * 37 % 128, 4000 + k * 97 % 3000);
				for (float f : Play (p, 2)) if (!isfinite (f)) { Check (false, pName, nTimes, "a sample that is no number"); break; }
			}
			delete p;
		}
		printf ("%s: beside a high note's harmonics, dB, at 1 to 32 times:%s\n", pName, bPad ? " (bands: not measured)" : Rests.c_str ());
	}
	printf (s_nFailed ? "%d FAILED\n" : "ok\n", s_nFailed);
	return s_nFailed != 0;
}
