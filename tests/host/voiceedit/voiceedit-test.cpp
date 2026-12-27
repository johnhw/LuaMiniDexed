// Host test of a voice edited while its notes sound, by hand or by a route of
// the matrix (Synth_Dexed with MiniDexed's patches: synth-dexed-held.diff).
// One sine carrier with an envelope of each kind, two copies side by side:
//
//   an edit that changes nothing for the note (a letter of the name, another
//                operator's level), at every other block: the same samples,
//                held and after the key is up (each edit threw the envelopes
//                to their sustain: a note lost its attack or decay, or died)
//   its own level moved by a step and back: within a step of the untouched
//                note (or two), whatever the stage; also at rest between two stages
//   its own level lower: heard at once, and by as much; at 0 and back up on a
//                held note: as it was
//   a glide      goes on through an edit (the rate was never written: a jump),
//                and a frequency edited is heard at once with portamento on
//
// Run by voiceedit-test.sh. Exit status 0 if all hold.

#include "dexed.h"
#include <math.h>
#include <stdio.h>
#include <string.h>

static int s_nFailed = 0;

static void Check (bool bOK, const char *pWhat, const char *pOf = "", double f = 0)
{
	printf ("%s: %s%s%s (%.2f)\n", bOK ? "ok" : "FAILED", pOf, *pOf ? ": " : "", pWhat, f);
	if (!bOK) s_nFailed++;
}

static const unsigned Block = 64, Rate = 48000;
static const unsigned Op1 = 105, Op2 = 84, Level = 16, Coarse = 18, Name = 145;

struct TShape { const char *pName; uint8_t EG[8]; };
static const TShape Shapes[] =
{
	{ "a plain sustain",		{ 99, 99, 15, 60, 99, 99, 99, 0 } },
	{ "a slow attack",		{ 35, 99, 99, 60, 99, 90, 90, 0 } },
	{ "a delay, then an attack",	{ 40, 60, 99, 60, 0, 99, 90, 0 } },
	{ "a long decay to nothing",	{ 99, 30, 30, 60, 99, 0, 0, 0 } },
	{ "a rest, then nothing",	{ 99, 20, 50, 60, 99, 99, 0, 0 } },
	{ "level 4 that of level 3",	{ 99, 40, 40, 40, 99, 80, 70, 70 } },
};

class CNote : public Dexed
{
public:
	CNote (const TShape &rShape, unsigned nOver = 1) : Dexed (4, Rate, nOver)
	{
		setEngineType (MSFA);
		setPhaseMode (PhaseSync);
		activate ();
		loadInitVoice ();
		for (unsigned i = 0; i < 8; i++) setVoiceDataElement (Op1 + i, rShape.EG[i]);
		Run (4);
	}

	// Blocks into m_Buffer; before each nEvery'th, fnEdit; returns the level (dB)
	template <class TEdit> double Run (unsigned nBlocks, unsigned nEvery, TEdit fnEdit)
	{
		double fSum = 0;
		for (unsigned b = 0; b < nBlocks; b++)
		{
			if (nEvery != 0 && b % nEvery == 0) fnEdit (b / nEvery);
			getSamples (m_Buffer + b * Block, Block);
			for (unsigned i = 0; i < Block; i++) fSum += pow (m_Buffer[b * Block + i], 2);
		}
		return 10 * log10 (fSum / (nBlocks * Block) + 1e-12);
	}
	double Run (unsigned nBlocks)	{ return Run (nBlocks, 0, [] (unsigned) {}); }
	void Set (unsigned nByte, unsigned nValue)
	{
		setVoiceDataElement ((uint8_t) nByte, (uint8_t) nValue);
	}
	double Hz (unsigned nBlocks)
	{
		Run (nBlocks);
		double fFirst = -1, fLast = -1;
		unsigned n = 0;
		for (unsigned i = 1; i < nBlocks * Block; i++)
		{
			const float a = m_Buffer[i - 1], b = m_Buffer[i];
			if (!(a < 0 && b >= 0)) continue;
			fLast = i - 1 + a / (a - b);
			if (fFirst < 0) fFirst = fLast; else n++;
		}
		return n ? n * (double) Rate / (fLast - fFirst) : 0;
	}

	float m_Buffer[Rate];
};

static const unsigned Part = 225;	// (blocks: 0.3 s)

static void SameSamples (const TShape &rShape, unsigned nByte, unsigned nFrom, unsigned nOver, const char *pWhat)
{
	CNote A (rShape, nOver), B (rShape, nOver);
	A.keydown (60, 100); B.keydown (60, 100);
	unsigned nOff = 0;
	for (unsigned n = 0; n < 10; n++)
	{
		if (n == 7) { A.keyup (60); B.keyup (60); }
		A.Run (Part);
		B.Run (Part, 2, [&] (unsigned k) { B.Set (nByte, nFrom + k % 2); });
		if (memcmp (A.m_Buffer, B.m_Buffer, Part * Block * sizeof (float)) != 0) nOff++;
	}
	Check (nOff == 0, pWhat, rShape.pName, nOff);
}

// An operator's level: 0.75 dB a step
static void OwnLevel (const TShape &rShape)
{
	CNote A (rShape), B (rShape);
	A.keydown (60, 100); B.keydown (60, 100);
	double fMost = 0;
	for (unsigned n = 0; n < 7; n++)
	{
		double a = A.Run (Part), b = B.Run (Part, 19, [&] (unsigned k) { B.Set (Op1 + Level, 98 + k % 2); });
		if (a > -100 || b > -100) fMost = fmax (fMost, fabs (a - b));
	}
	Check (fMost < 1.5, "its level a step down and up, all the time: never further off", rShape.pName, fMost);
}

static void Lower (const TShape &rShape)
{
	CNote A (rShape), B (rShape);
	A.keydown (60, 100); B.keydown (60, 100);
	A.Run (Part); B.Run (Part);
	B.Set (Op1 + Level, 85);
	A.Run (1); B.Run (1);			// (a block's ramp)
	double f = A.Run (16) - B.Run (16);
	Check (fabs (f - 14 * 0.75) < 0.5, "its level from 99 to 85: 10.5 dB, at once", rShape.pName, f);
}

static void Glide (void)
{
	CNote A (Shapes[0]), B (Shapes[0]);
	for (CNote *p : { &A, &B })
	{
		p->setPortamentoMode (1);
		p->setPortamentoTime (60);
		p->keydown (48, 100);
		p->Run (Part);
		p->keyup (48);
		p->keydown (72, 100);
	}
	double fMost = 0;
	for (unsigned n = 0; n < 12; n++)
	{
		if (n > 1) B.Set (137, 35 + n);		// (the LFO's speed)
		double a = A.Hz (75), b = B.Hz (75);
		fMost = fmax (fMost, fabs (12 * log2 (a / b)));
	}
	Check (fMost < 0.01, "a glide goes on through edits (semitones off)", "", fMost);
	A.Run (700); B.Run (700);
	const double a = A.Hz (75);
	B.Set (Op1 + Coarse, 2);
	const double f = 12 * log2 (B.Hz (75) / a);
	Check (fabs (f - 12) < 0.02, "the coarse frequency 1 to 2 with portamento on: at once", "", f);
}

int main (void)
{
	for (const TShape &rShape : Shapes)
	{
		SameSamples (rShape, Name, 'A', 1, "the name edited: the same samples");
		SameSamples (rShape, Op2 + 4, 98, 1, "another operator edited: the same samples");
		OwnLevel (rShape);
	}
	SameSamples (Shapes[3], Name, 'A', 4, "the name edited, oversampled: the same samples");
	Lower (Shapes[0]);
	Lower (Shapes[3]);
	Lower (Shapes[4]);
	{
		CNote A (Shapes[0]);
		A.keydown (60, 100);
		double a = A.Run (Part);
		A.Run (100, 1, [&] (unsigned k) { A.Set (Op1 + Level, 99 - k); });
		const double fOff = A.Run (16);
		A.Run (100, 1, [&] (unsigned k) { A.Set (Op1 + Level, k); });
		const double fBack = A.Run (Part);
		Check (fOff < -80 && fabs (fBack - a) < 0.1, "its level down to 0 and up again: as it was", Shapes[0].pName, fBack - a);
	}
	Glide ();
	printf ("%s\n", s_nFailed ? "FAILED" : "all ok");
	return s_nFailed ? 1 : 0;
}
