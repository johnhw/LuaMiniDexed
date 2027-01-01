// The core sid (sid-test.sh): reSID's render() against the chip clocked every cycle, then
// the TG: pitch, ends, thumps, wild values
#define protected public		// (the chip's own steps: Quick)
#include "tonegenerator.h"
#undef protected
using namespace sid;
namespace sid { extern const TCoreInfo Info; }
#include "../cores/everycore.h"
#include "../cores/tonesettings.h"
#include "tgparam.h"
#include <math.h>
#include <stdio.h>
#include <complex>
#include <vector>

static int s_nFailed = 0;
static void Check (bool bOK, const char *pWhat, double fGot = 0)
{
	printf ("%s: %s (%g)\n", bOK ? "ok" : "FAILED", pWhat, fGot);
	if (!bOK) s_nFailed++;
}

typedef std::vector<float> Sound;
static std::vector<double> Spectrum (const Sound &rX)	// (a power of 2 samples)
{
	const unsigned N = rX.size ();
	std::vector<std::complex<double>> A (N);
	for (unsigned i = 0; i < N; i++)
	{
		const double t = 2 * M_PI * i / N;
		A[i] = rX[i] * (.35875 - .48829 * cos (t) + .14128 * cos (2 * t) - .01168 * cos (3 * t));
	}
	for (unsigned i = 1, j = 0; i < N; i++)
	{
		unsigned b = N >> 1;
		for (; j & b; b >>= 1) j ^= b;
		j ^= b;
		if (i < j) std::swap (A[i], A[j]);
	}
	for (unsigned l = 2; l <= N; l <<= 1) for (unsigned i = 0; i < N; i += l) for (unsigned k = 0; k < l / 2; k++)
	{
		const std::complex<double> u = A[i + k], v = A[i + k + l / 2] * std::polar (1., -2 * M_PI * k / l);
		A[i + k] = u + v;
		A[i + k + l / 2] = u - v;
	}
	std::vector<double> P (N / 2);
	for (unsigned i = 0; i < N / 2; i++) P[i] = norm (A[i]);
	return P;
}

// The harmonics of fHz below 18 kHz, dB, and the sum of all else against them
static double Harmonics (const Sound &rX, double fRate, double fHz, std::vector<double> &rH)
{
	const std::vector<double> P = Spectrum (rX);
	const double fBin = fRate / rX.size ();
	std::vector<bool> Is (P.size (), false);
	double fIn = 0, fOut = 0;
	rH.clear ();
	for (unsigned k = 1; k * fHz < 18000; k++)
	{
		double f = 1e-20;
		const int c = lround (k * fHz / fBin);
		for (int j = c - 5; j <= c + 5; j++) if (j > 0) f += P[j], Is[j] = true;
		rH.push_back (10 * log10 (f));
		fIn += f;
	}
	for (unsigned j = 20; j * fBin < 18000; j++) if (!Is[j]) fOut += P[j];
	return 10 * log10 (fOut / fIn);
}

// A sound of three oscillators at two rates: every cycle, and render()'s ten at a time
static void Compare (const char *pWhat, chip_model Model, double fHz, const int (*pReg)[2], double fRatio, double fMostOff, double fMostOther)
{
	static const unsigned N = 1 << 14;
	Sound X[2];
	std::vector<double> H[2];
	double fOther[2];
	const unsigned nFreq = lround (fHz * 16777216 / 960000);
	fHz = nFreq * 960000. / 16777216;
	for (int m = 0; m < 2; m++)
	{
		SID S;
		S.set_chip_model (Model);
		S.reset ();
		S.write (24, 0x1F);
		for (const int (*p)[2] = pReg; (*p)[0] >= 0; p++) S.write ((*p)[0], (*p)[1]);
		S.frequency (0, nFreq);
		S.frequency (1, lround (nFreq * fRatio));
		S.frequency (2, nFreq);
		float Four[4];
		if (m == 0)
		{
			for (unsigned i = 0; i < 300000; i++) S.clock ();
			X[0].resize (N * 8);			// (480 kHz: every other cycle)
			for (float &r : X[0]) { S.clock (); S.clock (); r = S.output (); }
		}
		else
		{
			for (unsigned i = 0; i < 7500; i++) S.render (Four, 4, 10, 96000);
			X[1].resize (N);
			S.render (&X[1][0], N, 10, 96000);
		}
	}
	fOther[0] = Harmonics (X[0], 480000, fHz, H[0]);
	fOther[1] = Harmonics (X[1], 96000, fHz, H[1]);
	double fOff = 0, fMost = -1e9;
	for (double f : H[0]) fMost = fmax (fMost, f);
	const double fScale = 20 * log10 (8. * 4095 * 255 / 128 * 15 / 11);	// (its length; output ()'s units)
	for (unsigned k = 0; k < H[0].size (); k++) if (H[0][k] > fMost - 40) fOff = fmax (fOff, fabs (H[0][k] - H[1][k] - fScale));
	char Text[200];
	snprintf (Text, sizeof Text, "%s, %s, %.0f Hz: harmonics as cycle by cycle, dB off", Model == MOS6581 ? "6581" : "8580", pWhat, fHz);
	Check (fOff < fMostOff, Text, fOff);
	snprintf (Text, sizeof Text, "  and little else, dB (cycle by cycle: %.0f)", fOther[0]);
	Check (fOther[1] < fMostOther, Text, fOther[1]);
}

static const unsigned Rate = 48000, Chunk = 128;
static float s_fHz;
static Sound s_Last;
static float Play (CToneGenerator *p, float fMillis)	// its peak; and the cycles a second
{
	const unsigned nFrames = (unsigned) (fMillis * Rate / 1000);
	float fPeak = 0, fLast = 0;
	unsigned nFirst = 0, nLast = 0, nCycles = 0;
	s_Last.clear ();
	for (unsigned n = 0; n < nFrames; n += Chunk)
	{
		float B[Chunk];
		p->Render (B, Chunk);
		for (unsigned i = 0; i < Chunk; i++)
		{
			if (!(fabsf (B[i]) < 100)) { Check (false, "a finite sample", B[i]); return NAN; }
			s_Last.push_back (B[i]);
			fPeak = fmaxf (fPeak, fabsf (B[i]));
			if (fLast < 0 && B[i] >= 0)
			{
				if (nCycles++ == 0) nFirst = n + i;
				nLast = n + i;
			}
			fLast = B[i];
		}
	}
	s_fHz = nCycles > 1 ? (float) Rate * (nCycles - 1) / (nLast - nFirst) : 0;
	return fPeak;
}
static unsigned Sounding (CToneGenerator *p) { unsigned a, b; return p->GetVoiceCount (a, b); }

// The voices on stdin (a name, and each parameter): 16 bits a sample to stdout
static void Listen (void)
{
	static const uint8_t Phrase[] = { 48, 60, 63, 67, 72, 70, 67, 63 };
	char Name[64];
	while (scanf ("%63s", Name) == 1)
	{
		float V[CToneGenerator::VoiceParams];
		for (float &r : V) if (scanf ("%f", &r) != 1) return;
		for (unsigned nChip = 0; nChip < 2; nChip++)
		{
			CToneGenerator *p = new CToneGenerator ({ 16, Rate });
			V[ParamChip] = nChip;
			p->LoadVoiceParams (V);
			SetTone (*p);
			Sound All;
			auto Go = [&] (float fMillis) { Play (p, fMillis); All.insert (All.end (), s_Last.begin (), s_Last.end ()); };
			for (uint8_t k : Phrase) { p->keydown (k, 100); Go (160); p->keyup (k); Go (30); }
			for (uint8_t k : { 48, 60, 63, 67 }) p->keydown (k, 100);
			Go (1000);
			for (uint8_t k : { 48, 60, 63, 67 }) p->keyup (k);
			Go (500);
			double fSum = 0, fPeak = 0;
			for (float f : All) fSum += f * f, fPeak = fmax (fPeak, fabs (f));
			fprintf (stderr, "%-16s %s peak %.2f, loudness %.1f dB\n", Name, nChip ? "8580" : "6581", fPeak, 10 * log10 (fSum / All.size ()));
			for (float f : All)
			{
				const int16_t s = (int16_t) lround (fmaxf (-1, fminf (1, f)) * 32767);
				fwrite (&s, 2, 1, stdout);
			}
			delete p;
		}
	}
}

// The chip's quick ways, a run of samples at once (resid-quick.diff), against the plain ones: a sample at a time,
// chips by chance, to the bit
static void Quick (void)
{
	unsigned nSeed = 7;
	auto Any = [&] (unsigned nMost) { nSeed = nSeed * 1103515245 + 12345; return (nSeed >> 8) % nMost; };
	const int Most = WaveformGenerator::most;
	bool bWaves = true, bSync = true, bLevels = true;
	for (unsigned nCase = 0; nCase < 4000; nCase++)
	{
		SID a;
		a.set_chip_model (nCase & 1 ? MOS6581 : MOS8580);
		for (int v = 0; v < 3; v++)
		{
			WaveformGenerator &w = a.voice[v].wave;
			a.write (v * 7 + 4, Any (16) << 4 | (Any (16) == 0) << 3 | Any (2) << 2 | Any (2) << 1 | Any (2));
			w.freq = Any (8) == 0 ? 0 : Any (4) == 0 ? Any (65536) : Any (9000);
			w.pw = Any (8) == 0 ? Any (2) * 4095 : Any (4096);
			w.accumulator = Any (8) == 0 ? 0xffffff : Any (0x1000000);
		}
		const int n = 1 + Any (Most), nCycles = 5 + Any (7);
		float Got[3][Most], Want[3][Most];
		for (int v = 0; v < 3; v++)
		{
			WaveformGenerator x = a.voice[v].wave, y = x;
			const reg24 nSource = x.sync_source->accumulator, nStep = x.sync_source->test ? 0 : nCycles * x.sync_source->freq;
			x.clock_mean (Got[v], n, nCycles, nSource);
			for (int i = 0; i < n; i++) y.clock_mean (Want[v] + i, 1, nCycles, (nSource + i * nStep) & 0xffffff);
			bWaves = bWaves && memcmp (Got[v], Want[v], n * sizeof (float)) == 0 && x.accumulator == y.accumulator
				 && x.shift_register == y.shift_register;
		}
		// (a chip is not copied, as its oscillators know each other: the same one twice)
		const WaveformGenerator Start[3] = { a.voice[0].wave, a.voice[1].wave, a.voice[2].wave };
		const bool Sounds[3] = { Any (3) != 0, Any (3) != 0, Any (3) != 0 }, All[3] = { true, true, true };	// (what is not heard)
		a.clock_sync (Got, n, nCycles, Sounds);
		const WaveformGenerator End[3] = { a.voice[0].wave, a.voice[1].wave, a.voice[2].wave };
		for (int v = 0; v < 3; v++) a.voice[v].wave = Start[v];
		for (int i = 0; i < n; i++) a.clock_sync (nCycles, Want[0][i], Want[1][i], Want[2][i], All);
		for (int v = 0; v < 3; v++)
			bSync = bSync && (!Sounds[v] || memcmp (Got[v], Want[v], n * sizeof (float)) == 0) && End[v].accumulator == a.voice[v].wave.accumulator
				&& End[v].shift_register == a.voice[v].wave.shift_register;
	}
	for (unsigned nCase = 0; nCase < 400; nCase++)
	{
		EnvelopeGenerator x, y;
		for (unsigned nBlock = 0; nBlock < 200; nBlock++)
		{
			if (nBlock == 0 || Any (12) == 0)
			{
				const reg8 nAD = Any (4) << 4 | Any (6), nSR = Any (16) << 4 | Any (6), nGate = Any (3) != 0;
				for (EnvelopeGenerator *p : { &x, &y })
					p->writeATTACK_DECAY (nAD), p->writeSUSTAIN_RELEASE (nSR), p->writeCONTROL_REG (nGate);
			}
			const int n = 1 + Any (Most), nCycles = 5 + Any (7);
			float Got[Most];
			const bool bSounds = x.clock (Got, n, nCycles);
			bool bAny = false;
			for (int i = 0; i < n; i++)
			{
				y.clock (nCycles);
				bAny = bAny || y.output () != 0;
				bLevels = bLevels && Got[i] == (float) y.output ();
			}
			bLevels = bLevels && bSounds == bAny && x.rate_counter == y.rate_counter && x.state == y.state;
		}
	}
	Check (bWaves, "the waves' runs: the same samples as one at a time");
	Check (bSync, "synchronized, up to the next step at once: the same");
	Check (bLevels, "the envelopes' runs: the same levels");
}

// One chip's filters and gain, as they are meant, a sample after another (the state in f: s1, s2, s_lp, s_hp)
static void OnePlain (SID &r, float (&f)[4], float *pOut, int n, float fRate, float &rGain, float fStep, float &rPeak)
{
	float Vi[WaveformGenerator::most], Vnf[WaveformGenerator::most];
	const Filter &q = r.filter;
	const float g = tanf (3.14159265f * fminf (q.f0[q.fc], 0.45f * fRate) / fRate), k = 1 / (0.707f + q.res / 15.0f), a = 1 / (1 + g * (g + k));
	const float hp = q.hp_bp_lp >> 2 & 1, bp = q.hp_bp_lp >> 1 & 1, lp = q.hp_bp_lp & 1, fVolume = q.vol / (4095 * 255 / 128.0f * 15);
	const float gl = tanf (100000 / (2 * fmaxf (fRate, 80000))), glp = gl / (1 + gl), ghp = 100 / fRate;
	rPeak = 0;
	for (; n > 0; n -= WaveformGenerator::most)
	{
		const int m = n < WaveformGenerator::most ? n : WaveformGenerator::most;
		r.render_voices (Vi, Vnf, m, 10);
		for (int s = 0; s < m; s++)
		{
			const float v3 = -Vi[s] - f[1], v1 = a * (f[0] + g * v3), v2 = f[1] + g * v1;
			f[0] = 2 * v1 - f[0], f[1] = 2 * v2 - f[1];
			const float d = (Vnf[s] + (lp * v2 - bp * v1 + hp * (-Vi[s] - k * v1 - v2))) * fVolume - f[2];
			const float v = f[2] + d * glp;
			f[2] = v + d * glp;
			const float o = v - f[3];
			f[3] += o * ghp;
			rPeak = fmaxf (rPeak, fabsf (o));
			rGain += fStep;
			*pOut++ += o * rGain;
		}
	}
	if (fabsf (f[0]) < 1e-12f) f[0] = 0;
}

// One to four chips at once, against each alone
static void Four (void)
{
	unsigned nSeed = 3;
	auto Any = [&] (unsigned nMost) { nSeed = nSeed * 1103515245 + 12345; return (nSeed >> 8) % nMost; };
	bool bSame = true;
	for (unsigned nCase = 0; nCase < 300; nCase++)
	{
		SID a[4], b[4], *p[4];
		const int nChips = 1 + Any (4);
		float State[4][4] = { { 0 } }, Gain[4], Alone[4];
		for (int c = 0; c < nChips; c++)
		{
			p[c] = &a[c];
			Gain[c] = Alone[c] = Any (100) / 100.0f;
			const chip_model Model = Any (2) ? MOS6581 : MOS8580;
			a[c].set_chip_model (Model), b[c].set_chip_model (Model);
			for (int n = 0; n < 25; n++)
			{
				const int v = n % 7 == 4 && n < 21 ? Any (256) | 1 : n == 24 ? Any (128) | 15 : Any (256);
				a[c].write (n, v), b[c].write (n, v);
			}
		}
		for (int nBlock = 0; nBlock < 12; nBlock++)
		{
			const int n = 4 * (1 + Any (40));
			float Got[160] = { 0 }, Want[160] = { 0 }, Step[4], Peak[4], fPeak;
			for (int c = 0; c < nChips; c++) Step[c] = (Any (201) - 100.0f) * 1e-5f;
			SID::render (p, nChips, Got, n, 10, 96000, Gain, Step, Peak);
			for (int c = 0; c < nChips; c++)
			{
				OnePlain (b[c], State[c], Want, n, 96000, Alone[c], Step[c], fPeak);
				bSame = bSame && fPeak == Peak[c] && Alone[c] == Gain[c];
			}
			bSame = bSame && memcmp (Got, Want, sizeof Got) == 0;
		}
	}
	Check (bSame, "one to four chips at once: the same samples as one after another");
}

int main (int nArgs, char **ppArgs)
{
	typedef CToneGenerator G;
	if (nArgs > 1 && ppArgs[1][0] == 'r')
	{
		Listen ();
		return 0;
	}
	if (nArgs > 1)
	{
		for (unsigned n = 0; n < Info.nVoiceParams; n++) puts (Info.GetParamName (n));
		return 0;
	}

	// {register, value}: envelope 1 full; osc 1 through the filter, then what is tried
#define BASE {5, 0}, {6, 0xF0}, {2, 0}, {3, 6}, {23, 0x01}, {21, 7}
	static const int Saw[][2] = { BASE, {22, 0xE0}, {4, 0x21}, {-1, 0} };
	static const int Pulse[][2] = { BASE, {22, 0xE0}, {4, 0x41}, {-1, 0} };
	static const int Low[][2] = { BASE, {22, 0x60}, {23, 0xF1}, {4, 0x41}, {-1, 0} };
	static const int SawPulse[][2] = { BASE, {22, 0xE0}, {4, 0x61}, {-1, 0} };
	static const int All[][2] = { BASE, {22, 0xE0}, {4, 0x71}, {-1, 0} };
	// (osc 2 heard: rung or synchronized by osc 1, 1.5 times its frequency: periodic in two cycles)
	static const int Ring[][2] = { {12, 0}, {13, 0xF0}, {11, 0x15}, {23, 0x02}, {22, 0xE0}, {-1, 0} };
	static const int Sync[][2] = { {12, 0}, {13, 0xF0}, {11, 0x23}, {23, 0x02}, {22, 0xE0}, {-1, 0} };
	for (chip_model m : { MOS6581, MOS8580 })
	{
		Compare ("saw", m, 440, Saw, 1, 2.5, -45);
		Compare ("saw", m, 1760, Saw, 1, 2.5, -40);
		Compare ("pulse", m, 1760, Pulse, 1, 2.5, -42);
		Compare ("resonant pulse", m, 220, Low, 1, 1, -45);
		Compare ("saw and pulse", m, 1760, SawPulse, 1, 2.5, m == MOS6581 ? -25 : -40);
		Compare ("all three", m, 1760, All, 1, 2.5, m == MOS6581 ? -15 : -40);	// (a 6581's: a few spikes)
		Compare ("a synchronized saw", m, 440, Sync, 1.37, 2.5, -40);
	}
	Compare ("a rung triangle", MOS8580, 220, Ring, 3, 2.5, -45);

	Quick ();
	Four ();

	CToneGenerator *p = new CToneGenerator ({ G::MaxVoices, Rate });
	Check (Play (p, 20) == 0, "silent at rest");
	p->keydown (69, 127);
	float f = Play (p, 500);
	Check (f > 0.05f && f < 0.5f, "a note's level", f);
	Check (fabsf (s_fHz - 440) < 1, "A4 is 440 Hz", s_fHz);
	Check (fabsf (s_Last[0]) < 0.02f, "it starts with no thump", s_Last[0]);
	p->keyup (69);
	Play (p, 1000);
	Check (Sounding (p) == 0 && Play (p, 40) == 0, "it ends");
	p->SetVoiceParam (ParamFilterCutoff, 2047);
	p->keydown (117, 127);
	Play (p, 200);
	Check (fabsf (s_fHz - 7040) < 10, "a note above the chip's 4 kHz", s_fHz);
	p->Control (G::ControlPanic, 0);
	Play (p, 20);
	Check (Play (p, 20) == 0 && Sounding (p) == 0, "a panic is silence");

	// struck again and again: each attack at once (the chip's may be 33 ms late)
	p->SetVoiceParam (OscAttack, 0), p->SetVoiceParam (OscDecay, 5), p->SetVoiceParam (OscSustain, 0);
	p->SetVoiceParam (OscRelease, 9);
	float fLeast = 1;
	for (unsigned i = 0; i < 40; i++)
	{
		p->keydown (60, 127);
		fLeast = fminf (fLeast, Play (p, 12));
		Play (p, 30 + i * 7);
		p->keyup (60);
		Play (p, 5 + i);
	}
	Check (fLeast > 0.05f, "every attack in time", fLeast);
	p->Control (G::ControlPanic, 0);

	// the chip changed under a held note, and its own: a TG with all its notes
	for (float fChip : { 1.0f, 0.0f, 1.0f })
	{
		p->SetVoiceParam (ParamChip, fChip);
		for (uint8_t k = 40; k < 60; k++) p->keydown (k, 100);
		Check (Play (p, 200) < 4 && Sounding (p) == G::MaxVoices, "the other chip, all its notes", Sounding (p));
	}

	// values from a curve or a file that are anything
	unsigned nSeed = 1;
	auto Any = [&] { nSeed = nSeed * 1103515245 + 12345; return (nSeed >> 16) & 0x7FFF; };
	static const float Wild[] = { -1e30f, 1e30f, -1, 0, 1, 15, 99, 2047, 4095, 65536, -4096, 0.5f, 1e-30f, 7 };
	for (unsigned i = 0; i < 1500; i++)
	{
		const unsigned n = Any () % ParamCount;
		const float v = Wild[Any () % 14];
		if (Any () & 1) p->SetVoiceParam (n, v); else p->MoveVoiceParam (n, Any () % 4 ? v : NAN);
		if (Any () % 4 == 0) p->keydown (Any () & 127, Any () & 127);
		if (Any () % 4 == 0) p->keyup (Any () & 127);
		if (Any () % 16 == 0) p->Control (Any () % G::ControlUnknown, Any () & 127);
		if (!(Play (p, 3) < 50)) { Check (false, "wild values", i); break; }
	}
	p->Control (G::ControlPanic, 0);
	Play (p, 20);
	Check (Play (p, 20) == 0, "and silence after wild values");
	delete p;

	auto MakeTG = []
	{
		CToneGenerator *p = new CToneGenerator ({ G::MaxVoices, Rate });
		p->SetVoiceParam (OscWave, 1);		// (a triangle, past the filter)
		p->SetVoiceParam (OscSustain, 15);
		p->SetVoiceParam (OscRelease, 2);
		p->SetVoiceParam (OscFilter, 0);
		p->SetVoiceParam (ParamVelocity, 50);
		p->SetVoiceParam (ParamChip, 1);
		return p;
	};
	GivenUp (MakeTG, true, Check);
	Obeys (MakeTG, Check);
	Keys (MakeTG, Check);
	return s_nFailed != 0;
}
