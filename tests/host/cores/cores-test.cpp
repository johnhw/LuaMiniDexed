// The core square's sound (cores-test.sh): a note's pitch and envelope, tunings,
// pedals, mono, fewer voices and a panic
#include "tonegenerator.h"
#include "tgparam.h"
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

int main (void)
{
	CToneGenerator *p = new CToneGenerator (16, Rate);
	typedef CToneGenerator G;
	p->SetVoice (G::VoiceRelease, 20);
	Check (Play (p, 20) == 0, "silent at rest");
	p->keydown (69, 127);
	float f = Play (p, 500);
	Check (f > 0.05f && f < 0.5f, "a note's level", f);
	Check (fabsf (s_fHz - 440) < 0.5f, "A4 is 440 Hz", s_fHz);
	p->SetVoice (G::VoiceWidth, 10);
	Play (p, 500);
	Check (fabsf (s_fHz - 440) < 0.5f, "and at another width", s_fHz);
	p->SetNotePitch (69, 12);
	Play (p, 500);
	Check (fabsf (s_fHz - 880) < 1, "its own pitch offset: an octave", s_fHz);
	p->keyup (69);
	Play (p, 1000);
	Check (Sounding (p) == 0 && Play (p, 20) == 0, "it ends");

	int32_t Tuning[128];
	for (unsigned i = 0; i < 128; i++) Tuning[i] = (int32_t) (log2 (100.0) * (1 << 24));
	p->SetTuning (Tuning);
	p->SetVoice (G::VoiceWidth, 50);
	p->keydown (30, 100);
	Play (p, 500);
	Check (fabsf (s_fHz - 100) < 0.2f, "a tuning: 100 Hz", s_fHz);
	p->SetTuning (0);
	p->Control (G::ControlPanic, 0);
	Check (Play (p, 20) == 0 && Sounding (p) == 0, "a panic is silence at once");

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
	return s_nFailed != 0;
}
