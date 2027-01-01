// drums-test.cpp: the core drums: which drum a key plays, its layers, its pitch and its fall, how fast it dies away and by which curve, the filter and
// its sweep, chokes, claps, pans, one drum over the keyboard, any numbers at all. drums-test.sh runs it.
//	drums-test names		the parameters' names
//	drums-test play < voices	each kit: its drums one by one, then a beat, as 16 bits stereo
#include "tonegenerator.h"
using namespace drums;
namespace drums { extern const TCoreInfo Info; }
#include "../cores/everycore.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <string>
#include <vector>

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
	// (sixteen plain drums, a key each from 40 on)
	for (unsigned d = 0; d < Drums; d++)
	{
		float *p = V.data () + ParamDrum1 + d * DrumParams;
		p[DrumKey] = p[DrumLast] = 40 + d, p[DrumPitch] = 60, p[DrumTime] = 75, p[DrumBendTime] = p[DrumSweepTime] = 50, p[DrumCurve] = p[DrumBendCurve] = p[DrumSweepCurve] = 70;
		p[DrumOn] = 1, p[DrumHz] = 100, p[DrumClaps] = 1, p[DrumCutoff] = 100, p[DrumRatio] = 1;
	}
	for (size_t n = 0; n < rVoice.size ();)
	{
		const size_t nIs = rVoice.find ('=', n), nEnd = std::min (rVoice.find (' ', n), rVoice.size ());
		unsigned i = 0;
		if (nEnd > n)
		{
			while (i < G::VoiceParams && rVoice.substr (n, nIs - n) != Info.GetParamName (i)) i++;
			if (i == G::VoiceParams) Check (false, "no such parameter: " + rVoice.substr (n, nIs - n));
			else V[i] = atof (rVoice.c_str () + nIs + 1);
		}
		n = nEnd + 1;
	}
	return V;
}
static G *Make (const std::string &rVoice, unsigned nRate = Rate)
{
	G *p = new G ({ G::MaxVoices, nRate });
	p->LoadVoiceParams (Values (rVoice).data ());
	p->SetVoices (G::MaxVoices);
	float B[2 * Block];				// (a new TG's volume comes up in its first block)
	p->Render (B, Block);
	return p;
}
static Stereo Play (G *p, unsigned nFrames)
{
	Stereo X;
	while (X.L.size () < nFrames)
	{
		float B[2 * Block] = { 0 };
		if (p->Render (B, Block)) p->FinishChunk (B, Block);
		X.L.insert (X.L.end (), B, B + Block), X.R.insert (X.R.end (), B + Block, B + 2 * Block);
	}
	for (auto *pX : { &X.L, &X.R }) for (float f : *pX) if (!(fabsf (f) < 1e5f)) { Check (false, "a finite sample", f); break; }
	return X;
}
static Stereo One (const std::string &rVoice, int nKey, unsigned nFrames, unsigned nRate = Rate, int nVelocity = 127)
{
	G *p = Make (rVoice, nRate);
	p->keydown (nKey, nVelocity);
	const Stereo X = Play (p, nFrames);
	delete p;
	return X;
}
static double Level (const std::vector<float> &X, size_t nFrom = 0, size_t nTo = ~(size_t) 0)
{
	double f = 1e-20;
	nTo = std::min (nTo, X.size ());
	for (size_t i = nFrom; i < nTo; i++) f += X[i] * X[i];
	return 10 * log10 (f / (nTo - nFrom));
}
// Its pitch there, by where it goes up through nothing
static double Hz (const std::vector<float> &X, size_t nFrom, size_t nTo, unsigned nRate = Rate)
{
	double fFirst = -1, fLast = -1;
	unsigned n = 0;
	for (size_t i = nFrom + 1; i < nTo; i++) if (X[i - 1] < 0 && X[i] >= 0)
	{
		fLast = i - X[i] / (X[i] - X[i - 1]);
		if (fFirst < 0) fFirst = fLast; else n++;
	}
	return n > 0 ? n * nRate / (fLast - fFirst) : 0;
}
static double Key (double fHz)	{ return 69 + 12 * log2 (fHz / 440); }
static unsigned Notes (G *p)	{ unsigned a, b; return p->GetVoiceCount (a, b); }

static int Render (void)
{
	char Name[100];
	while (scanf ("%99s", Name) == 1)
	{
		float V[G::VoiceParams];
		for (float &f : V) if (scanf ("%f", &f) != 1) return 2;
		G *p = new G ({ G::MaxVoices, Rate });
		p->LoadVoiceParams (V);
		p->SetVoices (G::MaxVoices);
		fprintf (stderr, "%-16s", Name);
		auto Put = [] (const Stereo &X) { for (size_t i = 0; i < X.L.size (); i++) for (float f : { X.L[i], X.R[i] })
		{
			const int16_t s = (int16_t) (32767 * (f > 1 ? 1 : f < -1 ? -1 : f));
			fwrite (&s, 2, 1, stdout);
		} };
		float fPeak = 0;
		auto Peak = [&] (const Stereo &X) { float f = 0; for (size_t i = 0; i < X.L.size (); i++) f = fmaxf (f, fmaxf (fabsf (X.L[i]), fabsf (X.R[i]))); fPeak = fmaxf (fPeak, f); return f; };
		const bool bKit = V[ParamPlay] < 1;
		static const int Tune[8] = { 36, 48, 43, 51, 60, 55, 63, 67 };
		for (unsigned d = 0; d < 8; d++)	// (each: its peak, and its loudest tenth of a second)
		{
			const int nKey = bKit ? (int) V[ParamDrum1 + d * DrumParams + DrumKey] + (d == 1) : Tune[d];
			p->keydown (nKey, 110);
			const Stereo X = Play (p, Rate / 2);
			p->keyup (nKey);
			Put (X);
			fprintf (stderr, " %5.1f/%5.1f", 20 * log10 (Peak (X) + 1e-9), 10 * log10 (pow (10, Level (X.L, 0, 4800) / 10) + pow (10, Level (X.R, 0, 4800) / 10)));
		}
		static const struct { int nKey; const char *pSteps; } Beat[] = {
			{ 36, "x..x..x...x.....x..x..x...x....." }, { 38, "....x.......x..o....x.......x..." }, { 42, "x.o.x.o.x.o.x...x.o.x.o.x.o.x..." }, { 46, "..............x...............x." },
			{ 39, "....................x.......x..." }, { 45, "..........................x..x.." }, { 41, "...........................x...x" }, { 56, "..x..x..x.....x................." }, { 49, "x..............................." } };
		double fBeat = 0;
		for (unsigned s = 0; s < 40; s++)
		{
			for (const auto &r : Beat) if (bKit && s < 32 && r.pSteps[s] != '.') p->keydown (r.nKey, r.pSteps[s] == 'x' ? 110 : 60);
			if (!bKit && s < 32) p->keydown (Tune[s % 8], 100);
			const Stereo X = Play (p, Rate / 8);
			if (!bKit && s < 32) p->keyup (Tune[s % 8]);
			Put (X), Peak (X);
			fBeat += pow (10, Level (X.L) / 10) + pow (10, Level (X.R) / 10);
		}
		fprintf (stderr, "  beat %5.1f, peak %5.1f\n", 10 * log10 (fBeat / 40), 20 * log10 (fPeak));
		delete p;
	}
	return 0;
}

// A drum off is silent, at once if it sounds, and keeps its key; its layer sounds without it. A fixed one is at its
// frequency, whatever else there is that moves a pitch
static void OnAndFixed (void)
{
	const std::string Two = "drum1.tone=99 drum2.tone=99 drum2.layer=1 drum2.pitch=72 drum2.key=100 drum2.last=100 drum3.tone=99 drum3.key=30 drum3.last=60 ";
	Check (Level (One (Two + "drum1.on=0 drum2.on=0", 40, 9600).L) < -120, "both off: silent, and the drum under it does not take the key");
	const Stereo Layer = One (Two + "drum1.on=0", 40, 9600);
	Check (fabs (Key (Hz (Layer.L, 1000, 9000)) - 72) < 0.05, "off: its layer sounds without it", Key (Hz (Layer.L, 1000, 9000)));
	G *p = Make ("drum1.tone=99");
	p->keydown (40, 127);
	const double fBefore = Level (Play (p, 4800).L);
	p->LoadVoiceParams (Values ("drum1.tone=99 drum1.on=0").data ());
	Play (p, 960);
	Check (fBefore > -40 && Level (Play (p, 4800).L) < -120 && Notes (p) == 0, "turned off as it sounds: gone in a moment", fBefore);
	delete p;

	for (const char *pMore : { "", "drum1.track=100", "tune=12", "play=1", "drum1.pitch=90" })
	{
		p = Make (std::string ("drum1.tone=99 drum1.key=40 drum1.last=60 drum1.fixed=1 drum1.hz=333.5 ") + pMore);
		TPlaying Now;
		Now.Set (p, TGParamPitchBendRange, 2), Now.Set (p, TGParamPitchBend, 8191);
		p->keydown (55, 127);
		const double f = Hz (Play (p, 9600).L, 1000, 9000);
		Check (fabs (f - 333.5) < 0.5, std::string ("fixed: its own frequency, ") + pMore, f);
		delete p;
	}
	const double f = Hz (One ("drum1.tone=99 drum1.fixed=1 drum1.hz=200 drum1.bend=12 drum1.bend_curve=0 drum1.bend_time=99", 40, 2400).L, 0, 2400);
	Check (f > 390, "fixed: it is bent at the stroke all the same", f);
}

int main (int argc, char **argv)
{
	if (argc > 1 && !strcmp (argv[1], "names"))
	{
		for (unsigned i = 0; i < G::VoiceParams; i++) printf ("%s ", Info.GetParamName (i));
		return Info.GetParamName (G::VoiceParams) != 0;
	}
	if (argc > 1) return Render ();
	char Text[200];

	// A tone: its pitch at each rate, and the key has none of it in a kit
	for (unsigned nRate : { 44100u, 48000u, 96000u, 192000u })
	{
		const double f = Key (Hz (One ("drum1.tone=99 drum1.pitch=57", 40, nRate, nRate).L, nRate / 10, nRate / 2, nRate));
		sprintf (Text, "its pitch, at %u Hz", nRate);
		Check (fabs (f - 57) < 0.02, Text, f);
	}
	OnAndFixed ();
	// Which drum
	auto Which = [&] (const std::string &rKeys, int nKey)	// (each of another pitch)
	{
		std::string V = rKeys;
		for (unsigned d = 0; d < 8; d++) V += " drum" + std::to_string (d + 1) + ".tone=99 drum" + std::to_string (d + 1) + ".pitch=" + std::to_string (50 + 4 * d);
		const Stereo X = One (V, nKey, Rate / 2);
		return Level (X.L) < -100 ? 0 : (int) lround ((Key (Hz (X.L, Rate / 10, Rate / 2)) - 50) / 4) + 1;
	};
	bool bAll = true;
	for (int d = 0; d < 8; d++) bAll = bAll && Which ("", 40 + d) == d + 1;
	Check (bAll, "a key each");
	bAll = true;
	for (int d = 0; d < 8; d++) for (int o = -3; o <= 6; o++) bAll = bAll && Which ("", 40 + d + 12 * o) == d + 1;
	Check (bAll, "and again in each octave");
	const std::string Over = "drum1.key=40 drum1.last=50 drum2.key=44 drum2.last=46 drum3.key=49 drum3.last=70 drum4.key=46 drum4.last=46";
	for (int k = 5; k <= 8; k++) bAll = bAll && Which (Over + " drum" + std::to_string (k) + ".key=0 drum" + std::to_string (k) + ".last=0", 42) == 1;
	const std::string Away = Over + " drum5.key=0 drum5.last=0 drum6.key=0 drum6.last=0 drum7.key=0 drum7.last=0 drum8.key=0 drum8.last=0";
	Check (bAll && Which (Away, 44) == 2 && Which (Away, 45) == 2 && Which (Away, 46) == 4 && Which (Away, 48) == 1 && Which (Away, 49) == 3 && Which (Away, 50) == 1 && Which (Away, 51) == 3,
		"over each other: the one that begins there, else the one with fewer keys");
	double f = Key (Hz (One ("drum1.tone=99 drum1.pitch=50 drum1.last=50 drum1.track=100", 47, Rate).L, Rate / 10, Rate / 2));
	f = Key (Hz (One ("drum1.tone=99 drum1.pitch=50 drum1.last=52 drum1.track=100", 50, Rate).L, Rate / 10, Rate / 2));
	Check (fabs (f - 60) < 0.02, "its pitch goes up with its keys", f);
	f = Key (Hz (One ("play=1 drum1.tone=99 drum1.pitch=50", 67, Rate).L, Rate / 10, Rate / 2));
	Check (fabs (f - 57) < 0.02, "one drum over the keyboard", f);
	// The bend: from above down to its pitch
	{
		const Stereo X = One ("drum1.tone=99 drum1.pitch=57 drum1.bend=24 drum1.bend_time=61 drum1.time=99", 40, Rate);
		const double a = Key (Hz (X.L, 0, Rate / 50)), b = Key (Hz (X.L, Rate * 3 / 4, Rate));
		sprintf (Text, "a bend: from %.1f to %.2f", a, b);
		Check (a > 75 && a < 81 && fabs (b - 57) < 0.1, Text);
	}
	// How fast they die away: 60 dB in the time
	for (int r : { 45, 60, 75 })
	{
		const double fTime = 0.001 * pow (10, r * 4 / 99.0);
		for (const char *pWhat : { "tone", "noise" })
		{
			const Stereo X = One ("drum1." + std::string (pWhat) + "=99 drum1.time=" + std::to_string (r), 40, (unsigned) (Rate * fTime) + Block);
			const size_t n = (size_t) (fTime * Rate), w = n / 5;
			const double fFall = Level (X.L, 0, w) - Level (X.L, 3 * w, 4 * w);
			sprintf (Text, "%s, time %d: so many dB down in three fifths of its %.3f s", pWhat, r, fTime);
			Check (fabs (fFall - 36) < (r == 45 ? 6 : 4), Text, fFall);
		}
	}
	// The curves: how much of it is left a quarter and a half of the way, by its loudest there
	for (int c : { -70, 0, 35, 70, 99 })
	{
		const double e = c == 0 ? 0.001 : c * 0.1;
		const std::vector<float> X = One ("drum1.tone=99 drum1.pitch=93 drum1.time=75 drum1.curve=" + std::to_string (c), 40, Rate * 1.1).L;
		auto Peak = [&] (double t) { float m = 0; for (size_t i = (size_t) (t * 1.0723 * Rate), n = i + 60; i < n; i++) m = fmaxf (m, fabsf (X[i])); return m; };
		const double fMost = Peak (0.0005);
		bool bIs = true;
		for (double t : { 0.25, 0.5 }) bIs = bIs && fabs (Peak (t) / fMost - (exp (-e * t) - exp (-e)) / (1 - exp (-e))) < 0.02;
		sprintf (Text, "curve %d: what is left half way", c);
		Check (bIs && Peak (0.999) < 0.02 * fMost, Text, Peak (0.5) / fMost);
	}
	// The stroke: whole within a millisecond
	{
		const std::vector<float> X = One ("drum1.noise=99 drum1.time=50", 40, Rate / 10).L;
		Check (Level (X, 0, 48) > Level (X, 48, 480) - 1.5, "its first millisecond is as loud as what comes after", Level (X, 0, 48) - Level (X, 48, 480));
	}
	// A second sine: sidebands where a DX7 has them: the tone's own goes, the others come
	{
		auto Part = [] (const std::vector<float> &X, double fHz)
		{
			double c = 0, s = 0;
			for (size_t i = 0; i < X.size (); i++)
			{
				const double w = 0.5 - 0.5 * cos (2 * M_PI * i / X.size ()), a = 2 * M_PI * fHz * i / Rate;
				c += w * X[i] * cos (a), s += w * X[i] * sin (a);
			}
			return 20 * log10 (sqrt (c * c + s * s) + 1e-9);
		};
		const std::vector<float> X = One ("drum1.tone=99 drum1.pitch=81 drum1.mod=80 drum1.ratio=0.5 drum1.bend_time=99 drum1.time=99 drum1.bend_curve=0", 40, Rate / 2).L;
		// (index 13.07 rad * 2^(-19/8) = 2.52, a little less as it falls: J0 -0.06, J1 0.49, J2 0.45)
		const double a = Part (X, 880), b = Part (X, 1320), c = Part (X, 1760);
		sprintf (Text, "moved by a second sine: %.1f dB, beside it %.1f and %.1f", a, b, c);
		Check (b > a + 8 && fabs (b - c) < 4, Text);
	}
	// The noise's filter, white and metal
	for (const char *pKind : { "0", "1", "2" })
	{
		auto Of = [&] (const char *pFilter, const char *pCutoff) { const std::vector<float> X = One (std::string ("drum1.noise=99 drum1.time=99 drum1.source=") + pKind + " drum1.filter=" + pFilter + " drum1.cutoff=" + pCutoff, 40, Rate / 2).L;
			double d = 0; for (size_t i = 1; i < X.size (); i++) d += pow (X[i] - X[i - 1], 2); return 10 * log10 (d / X.size ()) - Level (X); };	// (how high it is: its slope against itself)
		const double l = Of ("1", "70"), b = Of ("2", "95"), h = Of ("3", "120"), o = Of ("0", "0");
		sprintf (Text, "noise %s, low, band, high, without: %.1f, %.1f, %.1f, %.1f", pKind, l, b, h, o);
		Check (l < b - 3 && b < h - 3 && l < o - 3 && o < h + 1, Text);
	}
	f = Level (One ("drum1.noise=99 drum1.filter=1 drum1.cutoff=100", 40, 8820, 44100).L) - Level (One ("drum1.noise=99 drum1.filter=1 drum1.cutoff=100", 40, 35280, 176400).L);
	Check (fabs (f) < 1.5, "white noise is as loud at any rate", f);
	// The filter moves, and has the tone too
	{
		const std::string Low = "drum1.tone=99 drum1.pitch=84 drum1.time=99 drum1.curve=0 drum1.filter=1 drum1.cutoff=48";
		const std::vector<float> A = One (Low, 40, Rate).L, B = One (Low + " drum1.sweep=60 drum1.sweep_time=67", 40, Rate).L;
		Check (Level (B, 0, 2400) > Level (A, 0, 2400) + 20 && fabs (Level (B, Rate * 3 / 4) - Level (A, Rate * 3 / 4)) < 0.5,
			"a filter that moves, on the tone: open as it is struck, then where it was", Level (B, 0, 2400) - Level (A, 0, 2400));
	}
	// Layers: struck with their drum, whatever their own keys; not by their own; choked with it; one note of them all
	{
		const std::string Two = "drum1.tone=99 drum1.pitch=45 drum9.tone=99 drum9.pitch=81 drum9.layer=1 drum9.key=100 drum9.last=100 ";
		const Stereo A = One (Two, 40, 9600), B = One ("drum1.tone=99 drum1.pitch=45", 40, 9600), C = One ("drum1.tone=99 drum1.pitch=81", 40, 9600);
		float e = 0;
		for (size_t i = 0; i < A.L.size (); i++) e = fmaxf (e, fabsf (A.L[i] - B.L[i] - C.L[i]));
		Check (e < 1e-4, "a layer: both, and nothing else", e);
		const Stereo D = One (Two, 100, 9600);		// (100 is 40 again, five octaves up)
		e = 0;
		for (size_t i = 0; i < A.L.size (); i++) e = fmaxf (e, fabsf (A.L[i] - D.L[i]));
		Check (e < 1e-4, "a layer's own key plays none of it by itself", e);
		G *p = Make (Two + "drum1.choke=2 drum2.choke=2 drum2.noise=99 drum2.time=10 drum9.time=99 drum1.time=99");
		p->keydown (40, 100), Play (p, 4800);
		const unsigned nOne = Notes (p);
		p->keydown (41, 100), Play (p, 4800);
		Check (nOne == 1 && Notes (p) == 0, "its layers are one note, and are choked with it", nOne);
		delete p;
		// Every drum a layer, struck faster than there is room for: the loudest stay, and it ends
		std::string All = "drum1.tone=99 drum1.last=70";
		for (unsigned d = 2; d <= Drums; d++) All += " drum" + std::to_string (d) + ".tone=80 drum" + std::to_string (d) + ".layer=1";
		p = Make (All);
		for (int k = 40; k < 70; k++) p->keydown (k, 100), Play (p, Block);
		Play (p, Rate * 2);
		Check (Notes (p) == 0, "sixteen layers, thirty strokes: it ends");
		delete p;
	}
	// Choked: by its group, by itself, and by no other
	{
		auto After = [&] (const std::string &rVoice, int nFirst, int nThen)
		{
			G *p = Make ("drum1.noise=99 drum1.time=95 drum2.noise=99 drum2.time=5 " + rVoice);
			p->keydown (nFirst, 127);
			Play (p, 4800);
			if (nThen > 0) p->keydown (nThen, 127);
			Play (p, 4800);
			const unsigned n = Notes (p);
			delete p;
			return n;
		};
		Check (After ("drum1.choke=1 drum2.choke=1", 40, 41) == 0 && After ("drum1.choke=1 drum2.choke=2", 40, 41) == 1 && After ("", 40, 41) == 1 && After ("", 40, 40) == 1
			&& After ("drum1.last=52 drum1.key=40", 40, 48) >= 1 && After ("play=1", 40, 45) == 2, "chokes: its group, itself struck again, and no other");
	}
	// Claps
	{
		const std::vector<float> X = One ("drum1.noise=99 drum1.claps=4 drum1.time=40", 40, Rate / 4).L;
		unsigned n = 0;
		bool bUp = false;
		for (size_t i = 0; i + 96 < X.size (); i += 96)
		{
			const double a = Level (X, i, i + 96), b = i >= 96 ? Level (X, i - 96, i) : -200;
			if (a > b + 5 && a > -40 && !bUp) n++, bUp = true; else if (a < b) bUp = false;
		}
		Check (n == 4, "four hands", n);
	}
	// Its side, its level by velocity, the drive
	{
		const Stereo L = One ("drum1.tone=99 drum1.pan=-100", 40, 4800), M = One ("drum1.tone=99", 40, 4800);
		Check (Level (L.R) < -80 && M.L == M.R && fabs (Level (L.L) - Level (M.L) - 3) < 0.1, "its side", Level (L.L) - Level (M.L));
		f = Level (One ("drum1.tone=99 drum1.velocity=3", 40, 4800, Rate, 127).L) - Level (One ("drum1.tone=99 drum1.velocity=3", 40, 4800, Rate, 64).L);
		Check (f > 7 && f < 11 && One ("drum1.tone=99", 40, 4800, Rate, 1).L == M.L, "softer by velocity, or not", f);
		const std::vector<float> D = One ("drum1.tone=99 drum1.drive=99", 40, 4800).L;
		float a = 0, b = 0;
		for (float x : D) a = fmaxf (a, fabsf (x));
		for (float x : M.L) b = fmaxf (b, fabsf (x));
		Check (Level (D) > Level (M.L) + 1.5 && a < 1.3 * b, "driven: denser, and not much higher", Level (D) - Level (M.L));
	}
	// A key let go: nothing, or its end
	{
		auto After = [&] (const char *pVoice) { G *p = Make (std::string ("drum1.tone=99 drum1.time=95 ") + pVoice); p->keydown (40, 100); Play (p, 4800); p->keyup (40); Play (p, Rate / 2); const unsigned n = Notes (p); delete p; return n; };
		Check (After ("") == 1 && After ("gate=1") == 0, "a key let go ends it if the kit says so");
	}
	// Any numbers
	srand (1);
	for (unsigned n = 0; n < 300; n++)
	{
		std::vector<float> V = Values ("");
		for (float &v : V) if (rand () % 3) v = (rand () % 20001 - 10000) * (rand () % 2 ? 1 : 0.01f);
		G *p = new G ({ G::MaxVoices, n % 5 ? Rate : 192000 });
		p->LoadVoiceParams (V.data ());
		p->SetVoices (1 + rand () % G::MaxVoices);
		for (unsigned k = 0; k < 20; k++) p->keydown (rand () % 128, 1 + rand () % 127), Play (p, Block * (1 + rand () % 8)), p->MoveVoiceParam (rand () % G::VoiceParams, k % 4 ? rand () % 2000 - 1000 : NAN);
		delete p;
	}
	Check (true, "300 kits of any numbers");
	// What every core does, by one drum over the keyboard whose notes hold
	auto Any = [] { return Make ("play=1 gate=1 drum1.tone=99 drum1.time=99 drum1.curve=-99 drum1.velocity=3"); };
	GivenUp (Any, false, Check);
	Obeys (Any, Check);
	Keys (Any, Check);
	printf ("%d failed\n", s_nFailed);
	return s_nFailed > 0;
}
