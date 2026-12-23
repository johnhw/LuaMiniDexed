// Host test of the phase a note's oscillators start at (Synth_Dexed with
// MiniDexed's patches: synth-dexed-phase.diff, Dexed::setPhaseMode). Two
// TGs (Dexed instances) with their own random generators (seedPhase), the
// same voice (every operator sounding, OP6 with feedback, oscillator key
// sync off), each with its own history of notes before the one compared:
//
//   sync         PhaseSync: the note's samples are the same in both TGs
//                (the phases at zero and no feedback kept from the voice's
//                last note), and the same again struck a second time
//   random       PhaseRandom: they differ, the first note of new TGs too
//                (the phases at zero then, before the patch: every TG
//                alike, a unison in phase until its voices were used once)
//   key sync     PhaseRandom with the voice's key sync on: as sync
//   restruck     PhaseRandom: a new note that takes a voice still sounding
//                its release goes on from its phase (no click at the join)
//
// each on the three engines (msfa, mki, opl), whose notes keep their gains
// in scales of their own.
//
// Run by phase-test.sh. Exit status 0 if all hold.

#include "dexed.h"
#include <math.h>
#include <stdio.h>
#include <string.h>

static const unsigned Rate = 48000;
static const unsigned Chunk = 256;
static const unsigned Chunks = 40;		// about 0.2 s
static int s_nFailed = 0;

static void Check (bool bOK, const char *pWhat)
{
	printf ("%s: %s\n", bOK ? "ok" : "FAILED", pWhat);
	if (!bOK) s_nFailed++;
}

// INIT VOICE with every operator sounding (algorithm 1: 6 > 5 > 4 > 3 and
// 2 > 1), OP6's feedback 7, the LFO still, oscillator key sync as given
static void Voice (uint8_t *pVoice, bool bKeySync)
{
	Dexed Init (1, Rate);
	Init.loadInitVoice ();
	Init.getVoiceData (pVoice);
	static const uint8_t Level[6] = { 75, 70, 70, 90, 75, 99 };	// OP6 .. OP1
	static const uint8_t Coarse[6] = { 1, 2, 1, 1, 3, 1 };
	for (unsigned op = 0; op < 6; op++)
	{
		pVoice[op * 21 + 16] = Level[op];
		pVoice[op * 21 + 18] = Coarse[op];
	}
	pVoice[134] = 0;		// algorithm 1
	pVoice[135] = 7;		// feedback
	pVoice[136] = bKeySync ? 1 : 0;
	pVoice[139] = pVoice[140] = 0;	// no LFO depth
}

// Dexed, its float output public (as render.cpp's)
class CDexed : public Dexed
{
public:
	CDexed (uint8_t nNotes, uint32_t nRate) : Dexed (nNotes, nRate) {}
	using Dexed::getSamples;
};

struct TTG
{
	CDexed *pDexed;

	TTG (uint32_t nSeed, uint8_t *pVoice, uint8_t uchMode, uint8_t uchEngine, uint8_t uchVoices = 8)
	{
		pDexed = new CDexed (uchVoices, Rate);
		pDexed->setEngineType (uchEngine);
		pDexed->seedPhase (nSeed);
		pDexed->activate ();
		pDexed->loadVoiceParameters (pVoice);
		pDexed->setPhaseMode (uchMode);
	}
	~TTG () { delete pDexed; }

	void Render (float *pOut, unsigned nChunks)
	{
		for (unsigned i = 0; i < nChunks; i++)
		{
			pDexed->getSamples (pOut ? pOut + i * Chunk : Scratch, Chunk);
		}
	}

	// A history: nNotes notes, each held a while, released and left to end
	void Play (unsigned nNotes, unsigned nFirst)
	{
		for (unsigned n = 0; n < nNotes; n++)
		{
			pDexed->keydown ((uint8_t) (nFirst + 7 * n % 24), 100);
			Render (0, 3 + n % 4);
			pDexed->keyup ((uint8_t) (nFirst + 7 * n % 24));
			Render (0, 20);
		}
	}

	float Scratch[Chunk];
};

// The note 60 struck in each TG (after their histories), its samples
static bool Same (TTG &rA, TTG &rB)
{
	static float A[Chunks * Chunk], B[Chunks * Chunk];
	rA.pDexed->keydown (60, 100);
	rB.pDexed->keydown (60, 100);
	rA.Render (A, Chunks);
	rB.Render (B, Chunks);
	rA.pDexed->keyup (60);
	rB.pDexed->keyup (60);
	rA.Render (0, 20);
	rB.Render (0, 20);
	float fPeak = 0;
	for (unsigned i = 0; i < Chunks * Chunk; i++)
	{
		if (A[i] > fPeak) fPeak = A[i];
	}
	if (fPeak < 0.01f)
	{
		printf ("(the note is silent: peak %g)\n", fPeak);
		return false;
	}
	float fDiff = 0;
	for (unsigned i = 0; i < Chunks * Chunk; i++)
	{
		float d = A[i] > B[i] ? A[i] - B[i] : B[i] - A[i];
		if (d > fDiff) fDiff = d;
	}
	printf ("(peak %g, largest difference %g)\n", fPeak, fDiff);
	return fDiff <= fPeak * 1e-4f;
}

// A voice of one still sounding its release, restruck: the largest step at
// the join, over that of the wave itself just before it (several tries, at
// other places in the wave)
static float Restruck (uint8_t *pVoice, uint8_t uchEngine)
{
	float fJoin = 0, fUsual = 0;
	for (unsigned s = 0; s < 24; s++)
	{
		TTG A (s * 7919 + 3, pVoice, Dexed::PhaseRandom, uchEngine, 1);
		A.pDexed->keydown (60, 100);
		A.Render (0, 20 + s);
		A.pDexed->keyup (60);
		A.Render (0, 2);
		float fLast = A.Scratch[Chunk - 1];
		for (unsigned i = 1; i < Chunk; i++) fUsual = fmaxf (fUsual, fabsf (A.Scratch[i] - A.Scratch[i - 1]));
		A.pDexed->keydown (60, 100);
		A.Render (0, 1);
		fJoin = fmaxf (fJoin, fabsf (A.Scratch[0] - fLast));
	}
	return fJoin / fUsual;
}

static void Test (uint8_t uchEngine)
{
	static const char *const Name[3] = { "msfa", "mki", "opl" };
	printf ("%s:\n", Name[uchEngine]);
	uint8_t Free[156], Synced[156];
	Voice (Free, false);
	Voice (Synced, true);

	{
		TTG A (1, Free, Dexed::PhaseSync, uchEngine), B (2, Free, Dexed::PhaseSync, uchEngine);
		A.Play (5, 40);
		B.Play (9, 47);
		Check (Same (A, B), "sync: the same samples, after different notes");
		B.Play (3, 50);
		Check (Same (A, B), "sync: and again");
	}
	{
		TTG A (1, Free, Dexed::PhaseRandom, uchEngine), B (2, Free, Dexed::PhaseRandom, uchEngine);
		Check (!Same (A, B), "random: the first note of new TGs differs");
		A.Play (5, 40);
		B.Play (9, 47);
		Check (!Same (A, B), "random: and after different notes");
	}
	{
		TTG A (1, Free, Dexed::PhaseRandom, uchEngine), B (1, Free, Dexed::PhaseRandom, uchEngine);
		Check (Same (A, B), "random: the same seed, the same phases");
	}
	{
		TTG A (1, Synced, Dexed::PhaseRandom, uchEngine), B (2, Synced, Dexed::PhaseRandom, uchEngine);
		A.Play (5, 40);
		B.Play (9, 47);
		Check (Same (A, B), "random, the voice's key sync on: in sync");
	}
	{
		uint8_t Init[156];		// INIT VOICE (a sine), a slow release
		Dexed D (1, Rate);
		D.loadInitVoice ();
		D.getVoiceData (Init);
		Init[136] = Init[139] = Init[140] = 0;
		Init[5 * 21 + 3] = 30;
		float f = Restruck (Init, uchEngine);
		printf ("(the step at the join %.2f times the wave's own)\n", f);
		Check (f < 1.5f, "random: a voice sounding its release, restruck: its phase goes on");
	}
}

int main (void)
{
	Test (MSFA);
	Test (MKI);
	Test (OPL);

	printf ("%s\n", s_nFailed ? "FAILED" : "all ok");
	return s_nFailed ? 1 : 0;
}
