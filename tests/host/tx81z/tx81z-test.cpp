// Host test of the TX81Z's operator features in Synth_Dexed's Dx7Note
// (the operator extension's frequency system and EG shift; see
// notes/waveforms-plan.md). Run by tx81z-test.sh. Exit status 0 if all hold.
//
// - the 64 coarse ratios against the TX81Z manual's list (which shows them
//   truncated to two places), FINE's steps (0.5's only 0..7), the largest
//   ratio 27.57, and the DX7's detune still applying;
// - fixed frequencies: 8..255 Hz from the multiple and fine, then the
//   range's octaves, to 32640 Hz;
// - EG shift: the envelope kept within the top 48, 24, 12 dB of its peak
//   while the key is down; at key-up the release goes on, without a jump,
//   to silence; an operator without EG shift (or the extension at 0)
//   renders sample for sample as before.
// - a blend's amount: from velocity by the sensitivity, plus the TG's
//   offset, held to 0..99 (notes whose amounts come out the same render
//   the same); amount 0 renders as the sine.
// - a table wave plays its table (FmOpKernel::build_table), and the sine
//   without one.

#include "synth.h"
#include "sin.h"
#include "exp2.h"
#include "freqlut.h"
#include "env.h"
#include "pitchenv.h"
#include "porta.h"
#include "dx7note.h"
#include "EngineMsfa.h"
#include <math.h>
#include <stdio.h>
#include <string.h>

static int s_nFailed = 0;

static void Check (bool bOK, const char *pWhat)
{
	printf ("%s: %s\n", bOK ? "ok" : "FAILED", pWhat);
	if (!bOK) s_nFailed++;
}

// The TX81Z manual's coarse ratios (fine 0), coarse 0..63
static const double Manual[64] = {
	0.50, 0.71, 0.78, 0.87, 1.00, 1.41, 1.57, 1.73, 2.00, 2.82, 3.00, 3.14, 3.46, 4.00, 4.24, 4.71,
	5.00, 5.19, 5.65, 6.00, 6.28, 6.92, 7.00, 7.07, 7.85, 8.00, 8.48, 8.65, 9.00, 9.42, 9.89, 10.00,
	10.38, 10.99, 11.00, 11.30, 12.00, 12.11, 12.56, 12.72, 13.00, 13.84, 14.00, 14.10, 14.13, 15.00, 15.55, 15.57,
	15.70, 16.96, 17.27, 17.30, 18.37, 18.84, 19.03, 19.78, 20.41, 20.76, 21.20, 21.98, 22.49, 23.55, 24.22, 25.95
};

static const uint8_t InitVoice[156] = {
	99, 99, 99, 99, 99, 99, 99, 0, 33, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0,		// OP6
	99, 99, 99, 99, 99, 99, 99, 0, 33, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0,
	99, 99, 99, 99, 99, 99, 99, 0, 33, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0,
	99, 99, 99, 99, 99, 99, 99, 0, 33, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0,
	99, 99, 99, 99, 99, 99, 99, 0, 33, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0,
	99, 99, 99, 99, 99, 99, 99, 0, 33, 0, 0, 0, 0, 0, 0, 0, 99, 0, 1, 0, 0,		// OP1
	99, 99, 99, 99, 50, 50, 50, 50, 1, 0, 1, 35, 0, 0, 0, 1, 0, 3, 48,
	73, 78, 73, 84, 32, 86, 79, 73, 67, 69, 63
};

static Controllers s_Ctrls;
static EngineMsfa s_Engine;

// An operator extension's frequency as a ratio (or, fixed, in Hz)
static double Freq (unsigned nSystem, unsigned nCoarse, unsigned nFine, unsigned nRange = 0,
		    int nDetune = 7, int *pMode = 0)
{
	uint8_t ext[OP_EXT_SIZE] = { 0 };
	ext[OP_EXT_FREQ_SYSTEM] = nSystem;
	ext[OP_EXT_TX_COARSE] = nCoarse;
	ext[OP_EXT_TX_FINE] = nFine;
	ext[OP_EXT_TX_RANGE] = nRange;
	int mode;
	int32_t logfreq = tx81z_freq (60, ext, nDetune, &s_Ctrls, &mode);
	if (pMode) *pMode = mode;
	if (nSystem == 1)
	{
		logfreq -= tx81z_freq (60, (const uint8_t []) { 0, 0, 0, 0, 1, 4, 0, 0, 0 }, 7, &s_Ctrls, &mode);
	}
	return pow (2.0, logfreq / (double) (1 << 24));
}

// Renders blocks of a note (OP1 alone, a carrier) with OP1's extension;
// returns OP1's level (Q24 log) after each, in levels
static void Render (Dx7Note &note, unsigned nBlocks, int32_t *pLevels)
{
	int32_t buf[_N_];
	for (unsigned b = 0; b < nBlocks; b++)
	{
		memset (buf, 0, sizeof buf);
		note.compute (buf, 1 << 23, 0, &s_Ctrls);
		pLevels[b] = note.loudness (1 << 5);
	}
}

int main (void)
{
	const double SampleRate = 48000;
	Sin::init ();
	Exp2::init ();
	Freqlut::init (SampleRate);
	Env::init_sr (SampleRate);
	PitchEnv::init (SampleRate);
	Porta::init_sr (SampleRate);
	s_Ctrls.masterTune = 0;
	s_Ctrls.amp_mod = s_Ctrls.pitch_mod = 0;
	for (int i = 0; i < 4; i++) s_Ctrls.values_[i] = 0;
	s_Ctrls.core = &s_Engine;
	s_Ctrls.tuning = NULL;
	s_Ctrls.opSwitch = 0x3F;
	s_Ctrls.eg_mod = 127;
	char what[120];

	// the coarse ratios: in the manual's order, within its truncation
	bool bAll = true;
	double fWorst = 0;
	for (unsigned c = 0; c < 64; c++)
	{
		int mode;
		double r = Freq (1, c, 0, 0, 7, &mode);
		double d = r - Manual[c];
		fWorst = fmax (fWorst, fabs (d));
		if (mode != 0 || d < -0.005 || d > 0.035) bAll = false;
	}
	snprintf (what, sizeof what, "the 64 coarse ratios: the manual's, truncated (largest difference %.3f)", fWorst);
	Check (bAll, what);

	// fine: sixteenths of the multiple, before detune 2; 0.5: 0..7 only
	bAll = true;
	for (unsigned f = 0; f < 16; f++)
	{
		double r0 = Freq (1, 0, f), want0 = 0.5 + (f < 8 ? f : 7) / 16.0;
		double r14 = Freq (1, 14, f), want14 = (3 + f / 16.0) * pow (2.0, 600 / 1200.0);
		if (fabs (r0 - want0) > 1e-4 || fabs (r14 - want14) > 1e-3) bAll = false;
	}
	Check (bAll, "fine: sixteenths of the multiple (0.50: up to 0.94; 4.24: up to 5.57)");
	// (the manual shows 27.57, 15.9375 x 1.73: its display rounds detune 2's
	// factors, as its 25.95 for 15 x 1.73; the YM2151's +950 cents is 1.7311)
	snprintf (what, sizeof what, "the largest ratio: %.3f (the manual: 27.57)", Freq (1, 63, 15));
	Check (fabs (Freq (1, 63, 15) - 27.57) < 0.035, what);
	Check (Freq (1, 4, 0, 0, 14) > 1.001 && Freq (1, 4, 0, 0, 0) < 0.999,
	       "the DX7's detune applies to a TX81Z ratio");

	// fixed: (multiple * 16 + fine) Hz, multiple 0: 8 + fine (0..7), << range
	bAll = true;
	int mode;
	for (unsigned c : { 0u, 4u, 8u, 63u })
	{
		for (unsigned f : { 0u, 7u, 15u })
		{
			for (unsigned r = 0; r < 8; r++)
			{
				static const unsigned Mul[] = { 0, 1, 2, 15 };
				unsigned m = Mul[c == 0 ? 0 : (c == 4 ? 1 : (c == 8 ? 2 : 3))];
				double want = (m == 0 ? 8 + (f < 8 ? f : 7) : m * 16 + f) * (double) (1 << r);
				double hz = Freq (2, c, f, r, 7, &mode);
				if (mode != 1 || fabs (hz / want - 1) > 1e-5) bAll = false;
			}
		}
	}
	Check (bAll, "fixed: 8..255 Hz from the multiple and fine, then the range's octaves");
	Check (fabs (Freq (2, 0, 0, 0) - 8) < 1e-4 && fabs (Freq (2, 63, 15, 7) - 32640) < 0.5,
	       "fixed: 8 Hz to 32640 Hz");

	// EG shift: OP1 alone; key down for Held blocks, then released
	const unsigned Held = 1500, Blocks = 3000;	// 64 samples each: 2 s, then 2 s
	OpExt ext[6];
	int8_t offsets[6] = { 0 }, tables[6] = { -1, -1, -1, -1, -1, -1 };
	static int32_t plain[Blocks], shifted[Blocks];
	memset (ext, 0, sizeof ext);
	Dx7Note ref;
	ref.setOpExt (ext, offsets, tables);
	uint8_t voice[156];
	memcpy (voice, InitVoice, sizeof voice);
	voice[5 * 21 + 4 + 1] = 0;		// OP1: levels 99, 0, 0, 0: it falls to silence
	voice[5 * 21 + 4 + 2] = 0;
	voice[5 * 21 + 1] = 75;			// rate 2: within the second
	voice[5 * 21 + 3] = 50;			// rate 4: a slow release
	ref.init (voice, 60, 100, 60, -1, &s_Ctrls);
	Render (ref, Held, plain);
	ref.keyup ();
	Render (ref, Blocks - Held, plain + Held);
	double fPlainRange = (plain[0] - plain[Held - 1]) / (double) (1 << 24) * 6.02;
	snprintf (what, sizeof what, "no EG shift: the envelope falls %.0f dB", fPlainRange);
	Check (fPlainRange > 80, what);

	for (unsigned s = 1; s <= 3; s++)
	{
		Dx7Note note;
		ext[0][OP_EXT_EG_SHIFT] = s;
		note.setOpExt (ext, offsets, tables);
		note.init (voice, 60, 100, 60, -1, &s_Ctrls);
		Render (note, Held, shifted);
		int32_t peak = shifted[0], low = shifted[0];
		for (unsigned b = 0; b < Held; b++)
		{
			peak = shifted[b] > peak ? shifted[b] : peak;
			low = shifted[b] < low ? shifted[b] : low;
		}
		double fRange = (peak - low) / (double) (1 << 24) * 6.02;
		double fWant = 96.0 / (1 << s);
		snprintf (what, sizeof what, "EG shift %d: the key down, a %.1f dB range (the top %.0f dB)",
			  s, fRange, fWant);
		Check (fRange < fWant && fRange > fWant * 0.8, what);
		note.keyup ();
		Render (note, Blocks - Held, shifted + Held);
		double fJump = fabs ((double) shifted[Held] - shifted[Held - 1]) / (1 << 24) * 6.02;
		VoiceStatus status;
		note.peekVoiceStatus (status);
		snprintf (what, sizeof what, "EG shift %d: released, no jump (%.2f dB), then silent", s, fJump);
		Check (fJump < 1 && status.ampStep[5] == 4 && status.amp[5] <= VOICE_SILENCE_LEVEL, what);
	}

	// an extension at 0: sample for sample as no extension
	{
		Dx7Note a, b;
		memset (ext, 0, sizeof ext);
		b.setOpExt (ext, offsets, tables);
		uint8_t v[156];
		memcpy (v, InitVoice, sizeof v);
		v[0 * 21 + 16] = 80;			// OP6 modulates OP5... (algorithm 2: OP2 into OP1)
		v[4 * 21 + 16] = 90;			// OP2 at 90, into OP1
		v[135] = 5;				// feedback
		a.init (v, 64, 90, 64, -1, &s_Ctrls);
		b.init (v, 64, 90, 64, -1, &s_Ctrls);
		bool bSame = true;
		for (unsigned n = 0; n < 50; n++)
		{
			int32_t x[_N_] = { 0 }, y[_N_] = { 0 };
			a.compute (x, 1 << 23, 0, &s_Ctrls);
			b.compute (y, 1 << 23, 0, &s_Ctrls);
			if (memcmp (x, y, sizeof x) != 0) bSame = false;
			if (n == 30) { a.keyup (); b.keyup (); }
		}
		Check (bSame, "the extension at 0: sample for sample as none");
	}

	// a blend's amount (OP1 and OP2, OP2 with feedback, into OP1): the
	// note's from velocity (p1 less by the sensitivity), plus the offset,
	// held to 0..99. Two notes whose amounts come out the same render the
	// same, sample for sample.
	{
		struct TBlend { uint8_t wave, p1, sens; int8_t offset; int velocity; };
		int8_t slot = -1;			// the operators' table
		auto render = [&slot] (const TBlend &B, int32_t *pOut)
		{
			uint8_t ext[6][OP_EXT_SIZE] = { { 0 } };
			int8_t offsets[6] = { 0 }, tables[6] = { slot, slot, -1, -1, -1, -1 };
			for (int op = 0; op < 2; op++)	// OP1, OP2
			{
				ext[op][OP_EXT_WAVE] = B.wave;
				ext[op][OP_EXT_P1] = B.p1;
				ext[op][OP_EXT_AMOUNT_VEL] = B.sens;
				offsets[op] = B.offset;
			}
			uint8_t v[156];
			memcpy (v, InitVoice, sizeof v);
			v[4 * 21 + 16] = 90;		// OP2 at 90, into OP1 (algorithm 2)
			v[135] = 5;			// OP2's feedback
			Dx7Note note;
			note.setOpExt (ext, offsets, tables);
			note.init (v, 64, B.velocity, 64, -1, &s_Ctrls);
			for (unsigned n = 0; n < 20; n++)
			{
				memset (pOut + n * _N_, 0, _N_ * sizeof (int32_t));
				note.compute (pOut + n * _N_, 1 << 23, 0, &s_Ctrls);
			}
		};
		auto same = [&] (const TBlend &A, const TBlend &B)
		{
			static int32_t x[20 * _N_], y[20 * _N_];
			render (A, x);
			render (B, y);
			return memcmp (x, y, sizeof x) == 0;
		};
		const uint8_t Even = 8, Rich = 10;
		Check (!same ({ Even, 50, 0, 0, 64 }, { 0, 0, 0, 0, 64 }), "a blend sounds unlike the sine");
		Check (same ({ Even, 0, 0, 0, 64 }, { 0, 0, 0, 0, 64 }), "a blend at amount 0: the sine");
		Check (same ({ Even, 99, 7, 0, 64 }, { Even, 50, 0, 0, 64 }),
		       "sensitivity 7, velocity 64: amount 99 plays as 50");
		Check (same ({ Rich, 99, 7, 0, 127 }, { Rich, 99, 0, 0, 127 }),
		       "velocity 127: the whole amount");
		Check (same ({ Rich, 60, 3, 0, 1 }, { Rich, 34, 0, 0, 1 }),
		       "sensitivity 3, velocity 1: amount 60 plays as 34");
		Check (!same ({ Even, 99, 7, 0, 30 }, { Even, 99, 7, 0, 120 }),
		       "with sensitivity, velocity changes the sound");
		Check (same ({ Even, 30, 0, 20, 64 }, { Even, 50, 0, 0, 64 }), "an offset adds to the amount");
		Check (same ({ Even, 90, 0, 50, 64 }, { Even, 99, 0, 0, 64 }) &&
		       same ({ Even, 20, 0, -50, 64 }, { 0, 0, 0, 0, 64 }), "the sum held to 0..99");

		// a table wave (16): the sine without a table, its table with one
		const uint8_t Table = 16;
		Check (same ({ Table, 0, 0, 0, 64 }, { 0, 0, 0, 0, 64 }), "a table wave without a table: the sine");
		float amps[3] = { 1, 0, 0.5f };
		FmOpKernel::build_table (5, amps, NULL, 3);
		slot = 5;
		Check (!same ({ Table, 0, 0, 0, 64 }, { 0, 0, 0, 0, 64 }), "a table wave with its table: unlike the sine");
		Check (same ({ 9, 0, 0, 0, 64 }, { 0, 0, 0, 0, 64 }), "a table set, but a wave that is not one: unaffected");
	}

	return s_nFailed == 0 ? 0 : 1;
}
