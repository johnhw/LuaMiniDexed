// For the synths' own tests: a voice from its parameters' names, a while of playing, and what of it is checked. To be had after the
// synth's tonegenerator.h, `using namespace` and its Info.
#ifndef _play_h
#define _play_h
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <algorithm>
#include <string>
#include <vector>

typedef CToneGenerator G;
typedef std::vector<float> Sound;
struct Stereo { Sound L, R; };
static const unsigned Rate = 48000;

static int s_nFailed = 0;
static inline void Check (bool bOK, const std::string &rWhat, double fGot = 0)
{
	printf ("%s: %s (%g)\n", bOK ? "ok" : "FAILED", rWhat.c_str (), fGot);
	if (!bOK) s_nFailed++;
}

// "tone=90 level=-3" into V, which has the rest
static inline void SetNamed (float *V, const std::string &rVoice)
{
	for (size_t n = 0; n < rVoice.size ();)
	{
		const size_t nEnd = std::min (rVoice.find (' ', n), rVoice.size ()), nIs = std::min (rVoice.find ('=', n), nEnd);
		unsigned i = 0;
		while (i < G::VoiceParams && rVoice.substr (n, nIs - n) != Info.GetParamName (i)) i++;
		if (i < G::VoiceParams) V[i] = atof (rVoice.c_str () + nIs + 1);
		else if (nEnd > n) Check (false, "no such parameter: " + rVoice.substr (n, nIs - n));
		n = nEnd + 1;
	}
}
// A TG with these values (every note that it can have)
static inline G *MakeWith (const float *V, unsigned nRate = Rate, unsigned nTimes = 1)
{
	G *p = new G ({ G::MaxVoices, nRate, nTimes });
	p->LoadVoiceParams (V);
	p->SetVoices (G::MaxVoices);
	return p;
}

// At least nFrames, in chunks of nChunk; one that is mono: R is empty. No sample is to be fMost or more
static inline Stereo PlayBoth (G *p, unsigned nFrames, unsigned nChunk, float fMost = 2000)
{
	Stereo X;
	std::vector<float> B (2 * nChunk);
	while (X.L.size () < nFrames)
	{
		std::fill (B.begin (), B.end (), 0.0f);
		if (p->Render (B.data (), nChunk)) p->FinishChunk (B.data (), nChunk);
		X.L.insert (X.L.end (), B.begin (), B.begin () + nChunk);
		if (G::Channels == 2) X.R.insert (X.R.end (), B.begin () + nChunk, B.end ());
	}
	for (const Sound *pX : { &X.L, &X.R }) for (float f : *pX) if (!(fabsf (f) < fMost)) { Check (false, "a finite sample", f); break; }
	return X;
}
static inline unsigned Notes (G *p)	{ unsigned a, b; return p->GetVoiceCount (a, b); }
static inline float Peak (const Sound &rX)	{ float f = 0; for (float x : rX) f = fmaxf (f, fabsf (x)); return f; }

#endif
