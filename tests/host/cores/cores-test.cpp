// The core square's sound (cores-test.sh): a note's pitch and envelope, tunings,
// pedals, mono, fewer voices and a panic
#include "tonegenerator.h"
using namespace square;
#include "tgparam.h"
#include "everycore.h"
#include <stdio.h>
#include <math.h>

static const unsigned Rate = 48000, Chunk = 128;
static int s_nFailed = 0;
static void Check (bool bOK, const char *pWhat, float fGot = 0)
{
	printf ("%s: %s (%g)\n", bOK ? "ok" : "FAILED", pWhat, fGot);
	if (!bOK) s_nFailed++;
}

// fMillis of sound: its peak, and the cycles a second (rising zeros)
static float s_fHz;
static float Play (CToneGenerator *p, float fMillis)
{
	const unsigned nFrames = (unsigned) (fMillis * Rate / 1000);
	float fPeak = 0, fLast = 0;
	unsigned nFirst = 0, nLast = 0, nCycles = 0;
	for (unsigned n = 0; n < nFrames; n += Chunk)
	{
		float B[Chunk];
		if (p->Render (B, Chunk)) p->FinishChunk (B, Chunk);
		for (unsigned i = 0; i < Chunk; i++)
		{
			if (!(fabsf (B[i]) < 100)) { Check (false, "a finite sample", B[i]); return NAN; }
			if (fabsf (B[i]) > fPeak) fPeak = fabsf (B[i]);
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

static unsigned Sounding (CToneGenerator *p)
{
	unsigned nDown, nPedals;
	return p->GetVoiceCount (nDown, nPedals);
}

// With an argument: its parameters' names only
int main (int nArgs, char **)
{
	typedef CToneGenerator G;
	if (nArgs > 1)
	{
		for (unsigned n = 0; n < G::VoiceParams; n++) puts (G::VoiceParamName[n]);
		return 0;
	}
	CToneGenerator *p = new CToneGenerator ({ 16, Rate });
	p->SetVoiceParam (ParamRelease, 20);
	Check (Play (p, 20) == 0, "silent at rest");
	p->keydown (69, 127);
	float f = Play (p, 500);
	Check (f > 0.05f && f < 0.5f, "a note's level", f);
	Check (fabsf (s_fHz - 440) < 0.5f, "A4 is 440 Hz", s_fHz);
	p->SetVoiceParam (ParamWidth, 10);
	Play (p, 500);
	Check (fabsf (s_fHz - 440) < 0.5f, "and at another width", s_fHz);
	p->MoveVoiceParam (ParamWidth, 80);
	Check (p->GetVoiceParam (ParamWidth) == 10 && p->GetVoiceParam (ParamWidth, true) == 80, "moved: what is set is kept apart");
	p->SetVoiceParam (ParamWidth, 20);
	Check (p->GetVoiceParam (ParamWidth, true) == 20, "set after a move: what is set is heard");
	p->MoveVoiceParam (ParamWidth, 80);
	Check (p->GetVoiceParam (ParamWidth) == 20 && p->GetVoiceParam (ParamWidth, true) == 80, "and moved again");
	p->MoveVoiceParam (ParamWidth, NAN);
	Check (p->GetVoiceParam (ParamWidth, true) == 20, "and back at what was set");
	p->SetVoiceParam (ParamWidth, NAN);
	p->MoveVoiceParam (ParamWidth, INFINITY);
	Check (p->GetVoiceParam (ParamWidth, true) == 20, "what is no number is not taken");
	const float Wild[ParamCount] = { -1e30f, 1e30f, 1e30f, 1e30f, -5 };
	p->LoadVoiceParams (Wild);
	p->SetVoiceParam (ParamCount, 1);
	Check (Play (p, 200) < 1, "values far out of range");
	const float Good[ParamCount] = { 5, 60, 70, 20, 10 };
	p->LoadVoiceParams (Good);
	Play (p, 500);
	p->SetNotePitch (69, 12);
	Play (p, 500);
	Check (fabsf (s_fHz - 880) < 1, "its own pitch offset: an octave", s_fHz);
	p->keyup (69);
	Play (p, 1000);
	Check (Sounding (p) == 0 && Play (p, 20) == 0, "it ends");

	int32_t Tuning[128];
	for (unsigned i = 0; i < 128; i++) Tuning[i] = (int32_t) (log2 (100.0) * (1 << 24));
	p->SetTuning (Tuning);
	p->SetVoiceParam (ParamWidth, 50);
	p->keydown (30, 100);
	Play (p, 500);
	Check (fabsf (s_fHz - 100) < 0.2f, "a tuning: 100 Hz", s_fHz);
	p->SetTuning (0);
	p->Control (G::ControlPanic, 0);
	Play (p, 2.6f);
	Check (Play (p, 20) == 0 && Sounding (p) == 0, "a panic is silence, a block on");

	p->Control (G::ControlSustain, 1);
	p->keydown (60, 100); p->keyup (60);
	Play (p, 1500);
	Check (Sounding (p) == 1, "the sustain pedal holds a note", Sounding (p));
	p->Control (G::ControlSustain, 0);
	Play (p, 1500);
	Check (Sounding (p) == 0, "and lets it go", Sounding (p));
	p->keydown (60, 100);
	Play (p, 5);
	p->Control (G::ControlSostenuto, 1);
	p->keydown (64, 100);
	p->keyup (60); p->keyup (64);
	Play (p, 1500);
	Check (Sounding (p) == 1, "sostenuto holds the note that was down", Sounding (p));
	p->Control (G::ControlSostenuto, 0);
	Play (p, 1500);
	Check (Sounding (p) == 0, "and lets it go", Sounding (p));

	for (uint8_t k = 40; k < 70; k++) p->keydown (k, 100);
	Play (p, 10);
	Check (Sounding (p) == 16, "no more notes than its voices", Sounding (p));
	p->SetVoices (4);
	Play (p, 10);
	Check (Sounding (p) == 4, "fewer voices", Sounding (p));
	p->Control (G::ControlPanic, 0);
	Play (p, 10);

	// a gain from the note's start (a soft layer's), and its own on top
	p->SetVoiceParam (ParamSustain, 99);		// (one level from the attack on)
	p->keydown (69, 100);
	const float fFull = Play (p, 500);
	p->Control (G::ControlPanic, 0); Play (p, 10);
	p->keydown (69, 100, 0, 0.25f);
	f = Play (p, 500);
	Check (fabsf (f / fFull - 0.25f) < 0.01f, "a soft layer's gain, from the first sample", f / fFull);
	p->SetNoteGain (69, 2); Play (p, 10);
	f = Play (p, 500);
	Check (fabsf (f / fFull - 0.5f) < 0.01f, "its own gain multiplies it", f / fFull);
	p->Control (G::ControlPanic, 0); Play (p, 10);

	float Params[TGParamCount] = { 0 };
	Params[TGParamMono] = 1;
	p->ApplyParam (TGParamMono, Params);
	p->keydown (69, 100); Play (p, 20);
	p->keydown (81, 100); Play (p, 300);
	Check (Sounding (p) == 1 && fabsf (s_fHz - 880) < 20, "mono: the last key", s_fHz);
	p->keyup (81); Play (p, 300);
	Check (fabsf (s_fHz - 440) < 10, "and back to the one held", s_fHz);
	p->keyup (69); Play (p, 1500);
	Check (Sounding (p) == 0, "and none", Sounding (p));
	p->keydown (60, 100, 0, 0.5f); const float fHalf = Play (p, 300);
	p->keydown (62, 100); Play (p, 20); f = Play (p, 300);
	Check (fabsf (f / fHalf - 2) < 0.05f, "mono: each key at its own gain", f / fHalf);
	p->keyup (62); Play (p, 20); f = Play (p, 300);
	Check (fabsf (f / fHalf - 1) < 0.05f, "and back", f / fHalf);

	auto MakeTG = []
	{
		CToneGenerator *p = new CToneGenerator ({ G::MaxVoices, Rate });
		const float Voice[ParamCount] = { 5, 60, 99, 5, 50 };
		p->LoadVoiceParams (Voice);
		return p;
	};
	GivenUp (MakeTG, false, Check);
	Obeys (MakeTG, Check);
	Keys (MakeTG, Check);
	return s_nFailed != 0;
}
