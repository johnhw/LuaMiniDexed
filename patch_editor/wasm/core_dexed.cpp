// core_dexed.cpp: the part of the browser's C API (engine.cpp) that is the synth core
// dexed's (src/cores/dexed): the DX7's voice, its operators, wave tables, algorithms and
// envelopes. TGs and operators count from 0.

#include "engine.h"
#include "cores/dexed/tonegenerator.h"
#include "fm_op_kernel.h"
#include "fm_core.h"
#include "dx7note.h"
#include "env.h"
#include "pitchenv.h"
#include "dx7notes.h"
#include <emscripten/emscripten.h>

using dexed::CToneGenerator;
// (0: the TG plays another synth, or is not there)
static CToneGenerator *TG (unsigned nTG)	{ return static_cast<CToneGenerator *> (s_pEngine->GetTG (nTG, dexed::Info)); }

extern "C" {

// 156 bytes, the DX7's unpacked order; every operator on, no extension
EMSCRIPTEN_KEEPALIVE
void ed_load_voice (unsigned nTG, const uint8_t *pVoice)
{
	if (CToneGenerator *pTG = TG (nTG)) pTG->LoadVoice (pVoice);
}

// One byte while notes may play (as a SysEx parameter change)
EMSCRIPTEN_KEEPALIVE
void ed_write_voice (unsigned nTG, unsigned nOffset, unsigned nValue)
{
	uint8_t uchValue = (uint8_t) (nValue > 255 ? 255 : nValue);
	if (CToneGenerator *pTG = TG (nTG)) pTG->WriteVoice (nOffset, &uchValue, 1);
}

EMSCRIPTEN_KEEPALIVE
unsigned ed_voice_byte_max (unsigned nOffset)
{
	return CToneGenerator::VoiceByteMax (nOffset);
}

// The frequency an operator's extension (ed_ext_size bytes) gives on the
// TX81Z's frequencies (its ratio, or Hz if fixed), as md_tx81z_freq; 0
// if it has none: what a DX7 voice keeps of it is the nearest DX7
// frequency (tx81z.lua's dx7_of)
EMSCRIPTEN_KEEPALIVE
double ed_tx81z_freq (const uint8_t *pExt)
{
	return tx81z_freq_value (pExt);
}

// The algorithms, as the engine plays them (FmCore's table, fm_core.h):
// the flags of operator nOp (0: OP6 .. 5: OP1, the order they are worked
// out in) of algorithm nAlgorithm (0..31): the bus each reads and writes
// (IN_BUS_ONE, OUT_BUS_ADD ...), and FB_IN, FB_OUT. Past them (a
// script's, on the Pi): algorithm 1's, as it plays here.
struct TAlgorithmTable : FmCore
{
	static unsigned Flags (unsigned a, unsigned o) { return o < 6 ? algorithms[a < ClassicAlgorithms ? a : 0].ops[o] : 0; }
};

EMSCRIPTEN_KEEPALIVE
unsigned ed_algorithm_flags (unsigned nAlgorithm, unsigned nOp)
{
	return TAlgorithmTable::Flags (nAlgorithm, nOp);
}

// The operators that play: a bit each, 32 OP1 .. 1 OP6
EMSCRIPTEN_KEEPALIVE
void ed_op_mask (unsigned nTG, unsigned nMask)
{
	if (CToneGenerator *pTG = TG (nTG)) pTG->SetOPMask ((uint8_t) (nMask & 0x3F));
}

// TG nTG, if it is an active one and nOp an operator (0..5)
static CToneGenerator *OpTG (unsigned nTG, unsigned nOp)
{
	return nOp < 6 ? TG (nTG) : 0;
}

// An operator's extension (nOp 0..5 is OP1..OP6), ed_ext_size bytes
EMSCRIPTEN_KEEPALIVE unsigned ed_ext_size (void) { return OP_EXT_SIZE; }

EMSCRIPTEN_KEEPALIVE
void ed_op_ext (unsigned nTG, unsigned nOp, const uint8_t *pExt)
{
	if (CToneGenerator *pTG = OpTG (nTG, nOp)) pTG->setOpExt ((uint8_t) nOp, pExt);
}

// Harmonic tables: the nCount slots an operator plays (from 0; none: the sine;
// 2 to 8: a morph wave's, gone through by the operator's amount), and one
// built (refused while any operator plays the slot)
EMSCRIPTEN_KEEPALIVE
void ed_op_tables (unsigned nTG, unsigned nOp, const uint8_t *pSlots, unsigned nCount)
{
	CToneGenerator *pTG = OpTG (nTG, nOp);
	if (pTG != 0) pTG->setOpTables ((uint8_t) nOp, (const int8_t *) pSlots, (int) nCount);
}

EMSCRIPTEN_KEEPALIVE unsigned ed_op_tables_most (void) { return FmTableSeq::Most; }

EMSCRIPTEN_KEEPALIVE unsigned ed_table_slots (void) { return FmOpKernel::TableSlots; }
EMSCRIPTEN_KEEPALIVE unsigned ed_max_harmonics (void) { return FmOpKernel::MaxHarmonics; }

EMSCRIPTEN_KEEPALIVE
int ed_wave_table (int nSlot, const float *pAmps, const float *pPhases, unsigned nCount)
{
	return CToneGenerator::BuildWaveTable (s_pEngine, nSlot, pAmps, pPhases, nCount);
}

}

// The envelopes as the engine runs them (Synth_Dexed's Env and PitchEnv,
// a step a block of _N_ samples), for the editor to draw: the engine's own
// code, so the drawing cannot drift from the sound.

// An operator's envelope (at output level 99) and the pitch envelope, run
// alike: Start, Step (a block: the level), Stage (0-3; 4: done), Release;
// Level0, the level it starts from; Y, a level as the editor draws it
struct TRatesLevels		// (as a voice has them: four rates, four levels)
{
	uint8_t Bytes[8];
	TRatesLevels (const int32_t *pRates, const int32_t *pLevels)
	{
		for (unsigned i = 0; i < 4; i++)
		{
			Bytes[i] = (uint8_t) pRates[i];
			Bytes[4 + i] = (uint8_t) pLevels[i];
		}
	}
};

struct TOpEG
{
	EnvCold Cold;
	Env EG;
	static int32_t Outlevel (void) { return Env::scaleoutlevel (99) << 5; }
	void Start (const int32_t *pRates, const int32_t *pLevels)
	{
		EG.init (Cold, TRatesLevels (pRates, pLevels).Bytes, Outlevel (), 0);
	}
	int32_t Step (void) { return EG.getsample (Cold); }
	unsigned Stage (void) { char n; EG.getPosition (&n); return n; }
	void Release (void) { EG.keydown (Cold, false); }
	static int32_t Level0 (const int32_t *) { return 0; }
	// 0 (silent) to 1 (level 99's), in the log steps the levels 0-99 are
	static float Y (int32_t nLevel)
	{
		const float Top = (((Env::scaleoutlevel (99) >> 1) << 6) + Outlevel () - 4256) * 65536.0f;
		return nLevel >= Top ? 1.0f : nLevel / Top;
	}
};

struct TPitchEG
{
	PitchEnvCold Cold;
	PitchEnv EG;
	void Start (const int32_t *pRates, const int32_t *pLevels)
	{
		EG.set (Cold, TRatesLevels (pRates, pLevels).Bytes);
	}
	int32_t Step (void) { return EG.getsample (Cold); }
	unsigned Stage (void) { char n; EG.getPosition (&n); return n; }
	void Release (void) { EG.keydown (Cold, false); }
	static int32_t Level0 (const int32_t *pLevels) { return pitchenv_tab[pLevels[3]] << 19; }
	static float Y (int32_t nLevel) { return nLevel / (128.0f * (1 << 19)); }	// (-1..1: 4 octaves)
};

// An envelope that is a source of the routes, of another synth's voice (dx7notes.h): 0 to 1, as levels 0 to 99 are
struct TLineEG
{
	CDX7Notes Mod;
	CDX7Notes::TNote Note;
	TLineEG (void) : Mod (1, _N_, s_nRate) {}
	static unsigned Named (const char *pName) { unsigned n = 0; while (strcmp (CDX7Notes::Name (n), pName)) n++; return n; }
	void Start (const int32_t *pRates, const int32_t *pLevels)
	{
		const unsigned nEG = Named ("eg1.rate1");
		for (unsigned i = 0; i < 4; i++) Mod.Set (nEG + i, pRates[i]), Mod.Set (nEG + 4 + i, pLevels[i]);
		Mod.Set (Named ("route1.source"), CNoteMod::SourceEG);
		Mod.Set (Named ("route1.target"), 1);
		Mod.Start (Note, true, 60, 100);
	}
	int32_t Step (void)
	{
		const CDX7Notes::TPlayed Played = { false, 1, 60, { 0 } };
		float fParam = 0;
		Mod.Add (Note, Played, &fParam);
		return Note.Own[0].nLevel;
	}
	unsigned Stage (void) { return Note.Own[0].nStage; }
	void Release (void) { Mod.Release (Note); }
	static int32_t Level0 (const int32_t *) { return 0; }
	static float Y (int32_t nLevel) { return nLevel * (1.0f / (15 << 24)); }
};

static const unsigned EGStages = 4;
static const unsigned MaxEGBlocks = 1 << 22;	// (rate 0, level 99 to 0: about 250,000)

// Runs an envelope from the key going down to the end of its release,
// taking up to nPoints points of each stage: its start, evenly on (every
// block, then every other as it fills, and so on), its end. pOut, for each
// stage: its seconds (at least a block's), its points' count, nPoints
// [seconds, y]. Stage 3 is the release, from where stage 2 left it.
template <class TEG>
static void EGRun (const int32_t *pRates, const int32_t *pLevels, unsigned nPoints, float *pOut)
{
	const float fBlock = (float) _N_ / s_nRate;
	TEG EG;
	EG.Start (pRates, pLevels);
	int32_t nLevel = TEG::Level0 (pLevels);
	unsigned nStage = 0, n = 0, nStride = 1;
	float *pStage = pOut;
	auto Point = [&] (void)
	{
		float *p = pStage + 2 + 2 * (unsigned) pStage[1];
		p[0] = n * fBlock;
		p[1] = TEG::Y (nLevel);
		pStage[1] += 1;
	};
	auto Begin = [&] (unsigned nWhich)
	{
		nStage = nWhich;
		n = 0;
		nStride = 1;
		pStage = pOut + nWhich * (2 + 2 * nPoints);
		pStage[1] = 0;
		Point ();
	};
	auto Between = [&] (void)
	{
		if (n % nStride != 0) return;
		unsigned nCount = pStage[1];
		if (nCount == nPoints - 1)		// (full but the end's: every other kept)
		{
			float *p = pStage + 2;
			nCount = (nCount + 1) / 2;
			for (unsigned k = 1; k < nCount; k++) { p[2 * k] = p[4 * k]; p[2 * k + 1] = p[4 * k + 1]; }
			pStage[1] = nCount;
			nStride *= 2;
			if (n % nStride != 0) return;
		}
		Point ();
	};
	auto End = [&] (void)
	{
		pStage[0] = (n ? n : 1) * fBlock;
		if (n > 0) Point ();			// (its last block never comes to Between)
	};
	// the stages from nFirst while they are before nUntil
	auto Run = [&] (unsigned nFirst, unsigned nUntil)
	{
		Begin (nFirst);
		for (unsigned nTotal = 0; nTotal < MaxEGBlocks; nTotal++)
		{
			nLevel = EG.Step ();
			n++;
			const unsigned nNow = EG.Stage ();
			if (nNow == nStage) { Between (); continue; }
			End ();
			for (unsigned k = nStage + 1; k < nNow && k < nUntil; k++) { Begin (k); End (); }
			if (nNow >= nUntil) return;
			Begin (nNow);
		}
		End ();					// (too long: cut short)
		for (unsigned k = nStage + 1; k < nUntil; k++) { Begin (k); End (); }
	};
	Run (0, 3);					// the key down: it holds at stage 3
	EG.Release ();
	Run (3, EGStages);
}

extern "C" {

// An envelope as the engine runs it at its rate (nKind 0: an operator's,
// its y 0 to 1; 1: the pitch's, its y -1 to 1; 2: a route's, 0 to 1), pRates and pLevels 4 each
// (0-99): for each of its 4 stages, up to nPoints (3 or more) points;
// pOut: 4 x (2 + 2 nPoints) floats (EGRun). 1 if done.
EMSCRIPTEN_KEEPALIVE
int ed_eg_segments (unsigned nKind, const uint8_t *pRates, const uint8_t *pLevels, unsigned nPoints, float *pOut)
{
	if (s_pEngine == 0 || pRates == 0 || pLevels == 0 || pOut == 0 || nPoints < 3 || nKind > 2) return 0;
	int32_t Rates[EGStages], Levels[EGStages];
	for (unsigned i = 0; i < EGStages; i++)
	{
		Rates[i] = pRates[i] > 99 ? 99 : pRates[i];
		Levels[i] = pLevels[i] > 99 ? 99 : pLevels[i];
	}
	if (nKind == 0) EGRun<TOpEG> (Rates, Levels, nPoints, pOut);
	else if (nKind == 1) EGRun<TPitchEG> (Rates, Levels, nPoints, pOut);
	else EGRun<TLineEG> (Rates, Levels, nPoints, pOut);
	return 1;
}

// An operator's level at each of the 128 keys by its scaling, dB against level 99's: pScaling its output level, breakpoint,
// left and right depth, left and right curve; pOut 128 floats
EMSCRIPTEN_KEEPALIVE
void ed_key_scaling (const uint8_t *pScaling, float *pOut)
{
	const uint8_t *p = pScaling;
	for (int nKey = 0; nKey < 128; nKey++)
	{
		const int n = Env::scaleoutlevel (p[0] > 99 ? 99 : p[0]) + ScaleLevel (nKey, p[1], p[2], p[3], p[4], p[5]);
		pOut[nKey] = ((n > 127 ? 127 : n < 0 ? 0 : n) - 127) * (6.0206f / 8);
	}
}

}
