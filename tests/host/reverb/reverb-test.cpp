// Host tests of src/audio/effect_dattorro.cpp (run by reverb-test.sh):
//
//   reverb-test ir SAMPLES BANDWIDTH_HZ DAMPING_HZ DECAY DD1 ID1 ID2
//       the impulse response at 29761 Hz without modulation, one "L R" line
//       per sample (compared with reverb-ref.py)
//   reverb-test props
//       properties: finite and bounded at the extremes, the tail dies away,
//       a longer decay rings longer, Clear silences, the channels differ;
//       the tank's modulation, the low cut and freeze
//   reverb-test level
//       the wet level of each reverb for the same input and settings
//   reverb-test bench
//       the time per sample of each reverb
//
// Exit status 0 if every property holds.

#include "effect_dattorro.h"
#include "effect_plate.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <vector>

typedef CDattorroReverb R;
static const unsigned Block = 256;

static int s_nFailed = 0;

static void Check (bool bOK, const char *pWhat)
{
	printf ("%s: %s\n", bOK ? "ok" : "FAILED", pWhat);
	if (!bOK) s_nFailed++;
}

// Deterministic white noise in -1..1
static float Noise (void)
{
	static unsigned s = 12345;
	s = s * 1664525u + 1013904223u;
	return (float) (int) s / 2147483648.0f;
}

// Runs nFrames of input (bNoise: noise, else silence); returns the output's
// RMS, and in *pPeak its peak; *pFinite false if any sample is not finite
static double Run (R &r, unsigned nFrames, bool bNoise, float *pPeak = 0, bool *pFinite = 0,
		   double *pCorrelation = 0)
{
	float inL[Block], inR[Block], outL[Block], outR[Block];
	double fSum = 0, fLR = 0, fLL = 0, fRR = 0;
	float fPeak = 0;
	bool bFinite = true;
	for (unsigned n = 0; n < nFrames; n += Block)
	{
		for (unsigned i = 0; i < Block; i++)
		{
			inL[i] = bNoise ? 0.5f * Noise () : 0.0f;
			inR[i] = bNoise ? 0.5f * Noise () : 0.0f;
		}
		r.Process (inL, inR, outL, outR, Block);
		for (unsigned i = 0; i < Block; i++)
		{
			if (!isfinite (outL[i]) || !isfinite (outR[i])) bFinite = false;
			fSum += outL[i] * outL[i] + outR[i] * outR[i];
			fLR += outL[i] * outR[i];
			fLL += outL[i] * outL[i];
			fRR += outR[i] * outR[i];
			fPeak = fmaxf (fPeak, fmaxf (fabsf (outL[i]), fabsf (outR[i])));
		}
	}
	if (pPeak) *pPeak = fPeak;
	if (pFinite) *pFinite = bFinite;
	if (pCorrelation) *pCorrelation = fLR / sqrt (fLL * fRR + 1e-30);
	return sqrt (fSum / (2.0 * nFrames));
}

// The time (s) until the tail is 60 dB below its level as the input stops
static double DecayTime (R &r, float fRate)
{
	Run (r, (unsigned) fRate, true);
	double fStart = Run (r, Block, false);
	for (unsigned n = 1; n < 60 * fRate / Block; n++)
	{
		if (Run (r, Block, false) < fStart * 0.001) return n * Block / fRate;
	}
	return 60.0;
}

static int IR (int argc, char **argv)
{
	if (argc < 9) return 2;
	unsigned nSamples = atoi (argv[2]);
	R r (29761.0f);
	r.SetParameter (R::ParameterModulation, 0.0f);
	r.SetParameter (R::ParameterBandwidth, atof (argv[3]));
	r.SetParameter (R::ParameterDamping, atof (argv[4]));
	r.SetParameter (R::ParameterDecay, atof (argv[5]));
	r.SetParameter (R::ParameterDecayDiffusion1, atof (argv[6]));
	r.SetParameter (R::ParameterInputDiffusion1, atof (argv[7]));
	r.SetParameter (R::ParameterInputDiffusion2, atof (argv[8]));
	for (unsigned i = 0; i < nSamples; i++)
	{
		float x = i == 0 ? 1.0f : 0.0f, l, rr;
		r.Process (&x, &x, &l, &rr, 1);
		printf ("%.9g %.9g\n", l / R::OutputGain, rr / R::OutputGain);	// the paper's level
	}
	return 0;
}

// The performance's default settings (src/lua/synth.lua): size 70, high damp
// 50, low damp 50, low pass 30, diffusion 65
static void Defaults (R &r)
{
	r.SetSize (0.70f); r.SetHighDamp (0.50f); r.SetLowPass (0.30f); r.SetDiffusion (0.65f);
}

static void Defaults (AudioEffectPlateReverb &p)
{
	p.size (0.70f); p.hidamp (0.50f); p.lodamp (0.50f); p.lowpass (0.30f); p.diffusion (0.65f);
	p.level (1.0f);
}

static int Props (void)
{
	const float fRate = 48000.0f;

	// Every parameter at its extremes: all high, all low, then each alone
	for (int nCase = 0; nCase < 2 + 2 * R::ParameterUnknown; nCase++)
	{
		R r (fRate);
		for (unsigned p = 0; p < R::ParameterUnknown; p++)
		{
			bool bAll = nCase < 2;
			bool bHigh = bAll ? nCase == 0 : nCase % 2 == 0;
			if (bAll || (unsigned) (nCase - 2) / 2 == p)
			{
				r.SetParameter ((R::TParameter) p, bHigh ? 1e9f : -1e9f);
			}
		}
		r.SetParameter (R::ParameterUnknown, 1.0f);		// ignored
		r.SetParameter (R::ParameterDecay, NAN);		// ignored
		float fPeak;
		bool bFinite;
		Run (r, 10 * (unsigned) fRate, true, &fPeak, &bFinite);
		char Text[100];
		snprintf (Text, sizeof Text, "extremes case %d: finite and bounded (peak %.2f)", nCase, fPeak);
		Check (bFinite && fPeak < 20.0f, Text);
	}

	// The longest decay still dies away: a minute of noise, then silence
	{
		R r (fRate);
		r.SetParameter (R::ParameterDecay, 0.99f);
		Run (r, 60 * (unsigned) fRate, true);
		double fStart = Run (r, Block, false);
		Run (r, 120 * (unsigned) fRate, false);
		double fEnd = Run (r, Block, false);
		Check (fEnd < fStart * 1e-3, "decay 0.99: the tail dies away within 2 minutes");
	}

	// A longer decay rings longer; damping shortens it
	{
		R a (fRate), b (fRate), c (fRate);
		a.SetParameter (R::ParameterDecay, 0.3f);
		b.SetParameter (R::ParameterDecay, 0.8f);
		c.SetParameter (R::ParameterDecay, 0.8f);
		c.SetParameter (R::ParameterDamping, 1000.0f);
		double ta = DecayTime (a, fRate), tb = DecayTime (b, fRate), tc = DecayTime (c, fRate);
		printf ("RT60: decay 0.3 %.2f s, 0.8 %.2f s, 0.8 damped at 1 kHz %.2f s\n", ta, tb, tc);
		Check (ta < tb, "a longer decay rings longer");
		Check (tc < tb, "damping shortens the tail");
	}

	// The performance's size maps onto the decay: monotonic
	{
		double fLast = 0;
		bool bMonotonic = true;
		for (int n = 0; n <= 4; n++)
		{
			R r (fRate);
			r.SetSize (n / 4.0f);
			double t = DecayTime (r, fRate);
			bMonotonic = bMonotonic && t > fLast;
			fLast = t;
		}
		Check (bMonotonic, "the performance's size lengthens the tail");
	}

	// Clear silences at once
	{
		R r (fRate);
		Run (r, (unsigned) fRate, true);
		r.Clear ();
		float fPeak;
		Run (r, Block, false, &fPeak);
		Check (fPeak == 0.0f, "Clear silences the tail");
	}

	// The plate reverb's clear (added for MiniDexed) silences it too
	{
		AudioEffectPlateReverb *p = new AudioEffectPlateReverb (fRate);
		float inL[Block], inR[Block], outL[Block], outR[Block];
		for (unsigned n = 0; n < fRate; n += Block)
		{
			for (unsigned i = 0; i < Block; i++) { inL[i] = 0.5f * Noise (); inR[i] = 0.5f * Noise (); }
			p->doReverb (inL, inR, outL, outR, Block);
		}
		memset (inL, 0, sizeof inL);
		memset (inR, 0, sizeof inR);
		p->doReverb (inL, inR, outL, outR, Block);
		float fBefore = fabsf (outL[Block - 1]) + fabsf (outR[Block - 1]);
		p->clear ();
		p->doReverb (inL, inR, outL, outR, Block);
		float fAfter = 0.0f;
		for (unsigned i = 0; i < Block; i++) fAfter = fmaxf (fAfter, fabsf (outL[i]) + fabsf (outR[i]));
		Check (fBefore > 0.0f && fAfter == 0.0f, "the plate reverb's clear silences its tail");
		delete p;
	}

	// The plate's taps are modulated: the same impulse a second later comes
	// back otherwise, in both channels; and cleanly: a sine's output has next
	// to nothing above 5 kHz (a tap that jumps clicks). (The LFOs once stood
	// still, their steps 0; and the right channel's last tap took its place
	// from one LFO and its fraction from the other)
	{
		static float Out[2][2][48000];
		for (int k = 0; k < 2; k++)
		{
			AudioEffectPlateReverb *p = new AudioEffectPlateReverb (fRate);
			Defaults (*p);
			float in[Block], l[Block], rr[Block];
			memset (in, 0, sizeof in);
			for (int n = 0; k == 1 && n < 48128; n += Block) p->doReverb (in, in, l, rr, Block);
			for (unsigned n = 0; n + Block <= 48000; n += Block)
			{
				in[0] = n == 0 ? 1.0f : 0.0f;
				p->doReverb (in, in, Out[k][0] + n, Out[k][1] + n, Block);
			}
			delete p;
		}
		for (int c = 0; c < 2; c++)
		{
			double fDiff = 0, fAll = 0;
			for (int i = 0; i < 48000; i++)
			{
				fDiff += pow (Out[0][c][i] - Out[1][c][i], 2);
				fAll += pow (Out[0][c][i], 2);
			}
			printf ("the plate's impulse a second later, %s: %.2f of its energy differs\n",
				c ? "right" : "left", fDiff / fAll);
			Check (fDiff > 0.01 * fAll, "the plate reverb's taps are modulated");
		}
	}
	{
		AudioEffectPlateReverb *p = new AudioEffectPlateReverb (fRate);
		Defaults (*p);
		p->lowpass (1.0f);
		float in[Block], Wet[2][Block];
		double fHigh[2] = { 0, 0 }, fAll[2] = { 0, 0 };
		float State[2][8] = {};		// eight one-pole high passes at 5 kHz in turn, and
		float Last[2][8] = {};		// each one's last input
		const float a = 1.0f / (1.0f + 2 * 3.14159265f * 5000.0f / fRate);
		unsigned t = 0;
		for (unsigned n = 0; n < 4 * fRate; n += Block)
		{
			for (unsigned i = 0; i < Block; i++, t++) in[i] = 0.25f * sinf (2 * 3.14159265f * (t % 48) / 48);
			p->doReverb (in, in, Wet[0], Wet[1], Block);
			for (int c = 0; c < 2; c++)
			{
				for (unsigned i = 0; i < Block; i++)
				{
					float x = Wet[c][i];
					if (n > 2 * fRate) fAll[c] += x * x;
					for (int k = 0; k < 8; k++)
					{
						float y = a * (State[c][k] + x - Last[c][k]);
						Last[c][k] = x;
						State[c][k] = x = y;
					}
					if (n > 2 * fRate) fHigh[c] += x * x;
				}
			}
		}
		delete p;
		for (int c = 0; c < 2; c++)
		{
			printf ("a 1 kHz sine through the plate, %s: %.1f dB high-passed\n",
				c ? "right" : "left", 10 * log10 (fHigh[c] / fAll[c]));
			Check (fHigh[c] < 1e-10 * fAll[c], "the plate reverb's modulation is smooth");
		}
	}

	// The two channels are decorrelated (a stereo tail from a mono input)
	{
		R r (fRate);
		double fCorrelation;
		Run (r, 2 * (unsigned) fRate, true, 0, 0, &fCorrelation);
		printf ("L/R correlation %.3f\n", fCorrelation);
		Check (fabs (fCorrelation) < 0.3, "the channels are decorrelated");
	}

	// The predelay delays the onset
	{
		R r (fRate);
		r.SetParameter (R::ParameterPreDelay, 100.0f);
		r.Clear ();			// (else it goes there over the first block)
		float in[Block] = { 1.0f }, l[Block], rr[Block], zero[Block] = { 0 };
		unsigned nFirst = 0;
		for (unsigned n = 0; n < fRate && !nFirst; n += Block)
		{
			r.Process (n == 0 ? in : zero, n == 0 ? in : zero, l, rr, Block);
			for (unsigned i = 0; i < Block && !nFirst; i++)
				if (l[i] != 0.0f || rr[i] != 0.0f) nFirst = n + i;
		}
		printf ("predelay 100 ms: first output at %.1f ms\n", nFirst * 1000.0 / fRate);
		Check (nFirst >= 0.1f * fRate, "the predelay delays the onset");
	}

	// The tank's modulation keeps the tail's length (allpass interpolation
	// neither loses nor adds energy to speak of)
	{
		R a (fRate), b (fRate);
		a.SetParameter (R::ParameterDecay, 0.8f);
		b.SetParameter (R::ParameterDecay, 0.8f);
		b.SetParameter (R::ParameterTankModulation, 4.0f);
		double ta = DecayTime (a, fRate), tb = DecayTime (b, fRate);
		printf ("RT60 at decay 0.8: %.2f s, with tank modulation 4 %.2f s\n", ta, tb);
		Check (fabs (tb / ta - 1.0) < 0.1, "the tank's modulation keeps the tail's length");
	}

	// The low cut takes the lows out of the tail: a 60 Hz tone, then silence
	{
		double fTail[2];
		for (int k = 0; k < 2; k++)
		{
			R r (fRate);
			r.SetParameter (R::ParameterDecay, 0.8f);
			r.SetParameter (R::ParameterLowCut, k ? 300.0f : 0.0f);
			float in[Block], l[Block], rr[Block];
			unsigned t = 0;
			for (unsigned n = 0; n < 2 * fRate; n += Block)
			{
				for (unsigned i = 0; i < Block; i++, t++) in[i] = 0.5f * sinf (2 * 3.14159265f * 60 * t / fRate);
				r.Process (in, in, l, rr, Block);
			}
			Run (r, (unsigned) fRate / 2, false);	// the first pass, as it came
			fTail[k] = Run (r, (unsigned) fRate, false);
		}
		printf ("a 60 Hz tail: %.4f, with a low cut at 300 Hz %.4f\n", fTail[0], fTail[1]);
		Check (fTail[1] < 0.25 * fTail[0], "the low cut takes the lows out of the tail");
	}

	// Frozen, the tail holds for minutes, whatever comes in, and is never
	// louder than as it froze, even at the most modulation (which adds a
	// little energy each loop); let go, it dies away again
	{
		R r (fRate);
		r.SetParameter (R::ParameterDecay, 0.7f);
		r.SetParameter (R::ParameterModulation, 4.0f);
		r.SetParameter (R::ParameterModulationRate, 10.0f);
		r.SetParameter (R::ParameterTankModulation, 8.0f);
		r.SetParameter (R::ParameterLowCut, 200.0f);
		double fPlaying = Run (r, (unsigned) fRate, true);
		r.SetParameter (R::ParameterFreeze, 1.0f);
		Run (r, (unsigned) fRate, true);
		double fStart = Run (r, (unsigned) fRate, true);
		float fPeak;
		bool bFinite;
		double fMost = 0;
		for (int s = 0; s < 180; s += 10)
		{
			fMost = fmax (fMost, Run (r, 10 * (unsigned) fRate, true, &fPeak, &bFinite));
		}
		double fEnd = Run (r, (unsigned) fRate, true);
		printf ("playing: RMS %.4f; frozen %.4f, after 3 minutes %.4f (at most %.4f)\n",
			fPlaying, fStart, fEnd, fMost);
		Check (bFinite && fEnd > 0.5 * fStart && fMost < 1.2 * fPlaying, "frozen, the tail holds and does not grow");
		r.SetParameter (R::ParameterFreeze, 0.0f);
		Run (r, 30 * (unsigned) fRate, false);
		double fAfter = Run (r, Block, false);
		Check (fAfter < fEnd * 1e-3, "let go, the frozen tail dies away");
	}

	printf (s_nFailed ? "PROPERTIES FAILED: %d\n" : "properties hold\n", s_nFailed);
	return s_nFailed ? 1 : 0;
}

static int Level (void)
{
	const float fRate = 48000.0f;
	float inL[Block], inR[Block], outL[Block], outR[Block];
	for (int nSetting = 0; nSetting < 3; nSetting++)
	{
		R r (fRate);
		AudioEffectPlateReverb *p = new AudioEffectPlateReverb (fRate);
		Defaults (r);
		Defaults (*p);
		float fLowPass = nSetting == 0 ? 0.30f : nSetting == 1 ? 0.6f : 1.0f;
		r.SetLowPass (fLowPass);
		p->lowpass (fLowPass);
		double fR = 0, fP = 0;
		const unsigned nFrames = 4 * (unsigned) fRate;
		for (unsigned n = 0; n < nFrames; n += Block)
		{
			for (unsigned i = 0; i < Block; i++)
			{
				inL[i] = 0.25f * Noise ();
				inR[i] = 0.25f * Noise ();
			}
			r.Process (inL, inR, outL, outR, Block);
			for (unsigned i = 0; i < Block; i++) fR += outL[i] * outL[i] + outR[i] * outR[i];
			p->doReverb (inL, inR, outL, outR, Block);
			for (unsigned i = 0; i < Block; i++) fP += outL[i] * outL[i] + outR[i] * outR[i];
		}
		printf ("low pass %.2f: RMS dattorro %.4f plate %.4f (dattorro/plate %.2f dB)\n", fLowPass,
			sqrt (fR / (2.0 * nFrames)), sqrt (fP / (2.0 * nFrames)),
			10 * log10 (fR / fP));
		delete p;
	}
	return 0;
}

static double Seconds (void)
{
	struct timespec t;
	clock_gettime (CLOCK_MONOTONIC, &t);
	return t.tv_sec + t.tv_nsec * 1e-9;
}

static int Bench (void)
{
	const float fRate = 48000.0f;
	const unsigned nFrames = 60 * 48000;		// a minute of audio
	static float inL[Block], inR[Block], outL[Block], outR[Block];
	for (unsigned i = 0; i < Block; i++) { inL[i] = 0.1f * Noise (); inR[i] = 0.1f * Noise (); }

	R r (fRate);
	Defaults (r);
	double t0 = Seconds ();
	for (unsigned n = 0; n < nFrames; n += Block) r.Process (inL, inR, outL, outR, Block);
	double fDattorro = (Seconds () - t0) / nFrames * 1e9;

	R a (fRate);			// with the tank's modulation and the low cut
	Defaults (a);
	a.SetParameter (R::ParameterTankModulation, 2.0f);
	a.SetParameter (R::ParameterLowCut, 100.0f);
	t0 = Seconds ();
	for (unsigned n = 0; n < nFrames; n += Block) a.Process (inL, inR, outL, outR, Block);
	double fAmbient = (Seconds () - t0) / nFrames * 1e9;

	AudioEffectPlateReverb *p = new AudioEffectPlateReverb (fRate);
	Defaults (*p);
	t0 = Seconds ();
	for (unsigned n = 0; n < nFrames; n += Block) p->doReverb (inL, inR, outL, outR, Block);
	double fPlate = (Seconds () - t0) / nFrames * 1e9;
	delete p;

	printf ("ns per frame: dattorro %.1f (tank modulation and low cut on: %.1f), plate %.1f\n",
		fDattorro, fAmbient, fPlate);
	return 0;
}

// The plate at a rate: its tail from a burst of noise that is the same sound at each rate (below 12
// kHz), as the time to -60 dB, and its energy and its share above 3 kHz
struct TTail { double fSeconds, fEnergy, fHigh; };
static TTail Tail (float fRate, unsigned nHalvings)		// (halved so often, it is measured)
{
	CPlateReverb *p = new CPlateReverb (fRate);
	Defaults (*p);
	const unsigned nFrames = 5 * (unsigned) fRate / Block * Block;
	std::vector<double> Energy;
	double fAll = 0, fHigh = 0;
	float fLow = 0;
	CHalfBand Down[2];
	const float k = 1.0f - expf (-2.0f * (float) M_PI * 3000.0f / (fRate / (1 << nHalvings)));
	for (unsigned n = 0; n < nFrames; n += Block)
	{
		float in[Block], outL[Block], outR[Block];
		for (unsigned i = 0; i < Block; i++)
		{
			const double t = (n + i) / (double) fRate;
			in[i] = 0;
			for (unsigned h = 1; t < 0.1 && h < 60; h++) in[i] += 0.01 * sin (2 * M_PI * 200.0 * h * t + h * h);
		}
		p->Process (in, in, outL, outR, Block);
		for (unsigned h = 0; h < nHalvings; h++) Down[h].Process (outL, outL, Block >> (h + 1));
		double fSum = 0;
		for (unsigned i = 0; i < Block >> nHalvings; i++)
		{
			fSum += outL[i] * outL[i];
			fLow += k * (outL[i] - fLow);
			fHigh += (outL[i] - fLow) * (outL[i] - fLow);
		}
		fAll += fSum;
		Energy.push_back (fSum);
	}
	delete p;
	double fSum = 0;
	unsigned nLast = Energy.size ();
	while (nLast > 0 && fSum < 1e-6 * fAll) fSum += Energy[--nLast];
	return { nLast * Block / (double) fRate, fAll / fRate * (1 << nHalvings), fHigh / fAll };
}

static int Rates (void)
{
	for (float fRate : { 22050.0f, 24000.0f, 88200.0f, 96000.0f, 176400.0f, 192000.0f })
	{
		// (both measured at the same rate: below 44.1 kHz at the lower one's)
		const bool bLow = fRate < 44100.0f;
		const TTail t = Tail (fRate, CPlateReverb::Halvings (fRate)), At48 = Tail (fmodf (fRate, 24000.0f) == 0 ? 48000.0f : 44100.0f, bLow);
		printf ("the plate at %.0f Hz: %.2f s to -60 dB, energy %.2f dB, %.3f of it high\n", fRate, t.fSeconds,
			10 * log10 (t.fEnergy / At48.fEnergy), t.fHigh);
		Check (fabs (t.fSeconds / At48.fSeconds - 1) < 0.02 && fabs (10 * log10 (t.fEnergy / At48.fEnergy)) < 0.1
		       && fabs (t.fHigh / At48.fHigh - 1) < 0.02, "the plate is as long, as loud and as bright as at 44.1 or 48 kHz");
	}

	// Its size moved, or its predelay: no click (the largest second difference between samples)
	R r (48000);
	Defaults (r);
	float fMost[2] = { 0, 0 }, a = 0, b = 0;
	for (unsigned n = 0; n < 1500; n++)
	{
		float in[Block], outL[Block], outR[Block];
		for (unsigned i = 0; i < Block; i++) in[i] = 0.3f * sinf (2.0f * (float) M_PI * 110.0f * (n * Block + i) / 48000.0f);
		if (n >= 700 && n % 25 == 0)
		{
			r.SetParameter (R::ParameterSize, n % 50 ? 1.0f : 1.05f);
			r.SetParameter (R::ParameterPreDelay, n % 100 ? 20.0f : 0.0f);
			r.SetParameter (R::ParameterModulation, n % 75 ? 1.0f : 3.0f);
			r.SetParameter (R::ParameterTankModulation, n % 125 ? 0.0f : 3.0f);
		}
		r.Process (in, in, outL, outR, Block);
		for (unsigned i = 0; i < Block; i++)
		{
			if (n >= 500) fMost[n >= 700] = fmaxf (fMost[n >= 700], fabsf (outL[i] - 2 * a + b));
			b = a, a = outL[i];
		}
	}
	printf ("dattorro: largest second difference %.5f steady, %.5f as its size is moved\n", fMost[0], fMost[1]);
	Check (fMost[1] < 0.002f, "dattorro's size, predelay and modulations do not click");
	return s_nFailed != 0;
}

int main (int argc, char **argv)
{
	if (argc >= 2 && strcmp (argv[1], "rates") == 0) return Rates ();
	if (argc >= 2 && strcmp (argv[1], "ir") == 0) return IR (argc, argv);
	if (argc >= 2 && strcmp (argv[1], "props") == 0) return Props ();
	if (argc >= 2 && strcmp (argv[1], "level") == 0) return Level ();
	if (argc >= 2 && strcmp (argv[1], "bench") == 0) return Bench ();
	fprintf (stderr, "usage: reverb-test ir|props|rates|level|bench\n");
	return 2;
}
