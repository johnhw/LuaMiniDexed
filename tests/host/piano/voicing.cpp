// Makes voicing.h (tests/host/piano/voicing.sh): for each key a soundboard's noise whose partials come out evenly, and the level that makes the keys as loud as their neighbours
#include "tonegenerator.h"
#include <math.h>
#include <stdio.h>
#include <string.h>
#include <vector>
#include <thread>
namespace piano
{
struct TVoicing { uint32_t nSeed; float fLevel; };
extern thread_local TVoicing Voicing[88];
thread_local TVoicing Voicing[88];
}
using namespace piano;
#include "cores/everycore.h"	// (tests/host/)

static const unsigned Rate = 48000, Seeds = 200;
typedef std::vector<float> Sound;

static Sound Key (CToneGenerator &rTG, int nKey, unsigned nFrames)
{
	Sound X (nFrames);
	rTG.ClearSound ();
	rTG.keydown (nKey, 100);
	for (unsigned n = 0; n < nFrames; n += 256) rTG.Render (&X[n], 256);
	return X;
}
static double Level (const Sound &X, double fHz, unsigned nFrom)
{
	double re = 0, im = 0, c = 1, s = 0;
	const double w = 2 * M_PI * fHz / Rate, cw = cos (w), sw = sin (w);
	for (unsigned n = nFrom; n < X.size (); n++)
	{
		const double h = 0.5 - 0.5 * cos (2 * M_PI * (n - nFrom) / (X.size () - nFrom));
		re += X[n] * h * c, im += X[n] * h * s;
		const double t = c * cw - s * sw;
		s = s * cw + c * sw, c = t;
	}
	return 10 * log10 (re * re + im * im + 1e-20);
}
static double Loud (const Sound &X)
{
	double f = 0;
	for (unsigned n = 2400; n < 24000; n++) f += X[n] * X[n];
	return 10 * log10 (f / 21600 + 1e-20);
}

int main (void)
{
	TVoicing Best[88];
	std::vector<std::thread> Threads;
	for (int t = 0; t < 4; t++) Threads.emplace_back ([&, t]
	{
		CToneGenerator &rTG = *new CToneGenerator ({ 32, Rate });
		TPlaying ().Apply (&rTG);
		rTG.SetGain (1);
		for (int i = t; i < 88; i += 4)
		{
			const int nKey = 21 + i;
			const double fHz = 440 * exp2 ((nKey - 69) / 12.0);
			double fLeast = 1e9;
			for (unsigned k = 1; k <= Seeds; k++)
			{
				Voicing[i] = { k * 2654435761u, 0 };
				const Sound X = Key (rTG, nKey, 30720);
				double L[14] = { 0 }, fUneven = 0;
				int nPartials = 0;
				for (int p = 1; p <= 12 && p * fHz < 7000; p++)
				{
					L[p] = -999;		// (the high ones are sharp by what the strings' stiffness makes them)
					for (int c = 0; c <= (p < 3 ? 0 : p * 2); c += 2) L[p] = fmax (L[p], Level (X, p * fHz * exp2 (c / 1200.0), 2400));
					nPartials = p;
				}
				for (int p = 2; p < nPartials; p++) fUneven += pow (L[p] - (L[p - 1] + L[p + 1]) / 2, 2) / p;
				if (nPartials > 1) fUneven += pow (fmax (0, L[2] - L[1] - (nKey < 45 ? 6 : 0)), 2);	// (the fundamental is not the softer)
				if (nPartials < 3) fUneven -= L[1];	// (the top keys: the strongest)
				if (fUneven >= fLeast) continue;
				fLeast = fUneven;
				Best[i] = { Voicing[i].nSeed, (float) (-24 - (nKey > 60 ? (nKey - 60) * 0.08 : 0) - Loud (X)) };
			}
		}
	});
	for (std::thread &r : Threads) r.join ();
	printf ("//\n// voicing.h (the core piano): made by tests/host/piano/voicing.sh, for the sound at 48 kHz. For each key from A0 up, the soundboard's noise that gives its\n"
		"// strings the most even partials, and the level in dB that makes the keys as loud as each other\n//\n"
		"#ifndef _piano_voicing_h\n#define _piano_voicing_h\n\nnamespace piano\n{\n\nstatic const struct { uint32_t nSeed; float fLevel; } Voicing[88] =\n{");
	for (int i = 0; i < 88; i++) printf ("%s{ 0x%08X, %.1ff },", i % 4 == 0 ? "\n\t" : " ", Best[i].nSeed, Best[i].fLevel);
	printf ("\n};\n\n}\n\n#endif\n");
}
