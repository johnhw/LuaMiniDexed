// engine.cpp: MiniDexed's sound for the browser (the patch editor): a C API
// for JavaScript over CSynthEngine (src/core/synthengine.h), the code the
// Pi runs. Everything here only passes values through; what they mean is
// the engine's (and the Lua API's, src/lua_support/luaapi.h, which these
// follow).
//
// TGs, operators and effects count from 0 here (JavaScript's arrays), not
// from 1 as in Lua. One thread: the AudioWorklet calls ed_render and takes
// the page's messages between chunks.

#include "synthengine.h"
#include "fm_op_kernel.h"
#include "fm_core.h"
#include "dx7note.h"
#include "curves.h"
#include "env.h"
#include "pitchenv.h"
#include <emscripten/emscripten.h>
#include <string.h>

static const unsigned Chunk = 128;	// frames (an AudioWorklet's quantum)

static CSynthEngine *s_pEngine;
static unsigned s_nRate;		// (the engine's: its envelopes' block times)
static float32_t s_Out[2 * Chunk];	// interleaved L R

extern "C" {

// The engine: nTGs TGs of nPolyphony notes each (0: the default) at
// nRate; nEngine 0 msfa, 1 mki, 2 opl. Once only: 1 if made.
EMSCRIPTEN_KEEPALIVE
int ed_init (unsigned nRate, unsigned nTGs, unsigned nPolyphony, unsigned nEngine)
{
	if (s_pEngine != 0 || nTGs == 0 || nTGs > CConfig::AllToneGenerators) return 0;
	s_pEngine = new CSynthEngine (nTGs, nPolyphony, nRate, Chunk, nEngine);
	s_nRate = nRate;

	// The defaults, as synth.boot applies them on the Pi
	for (unsigned nTG = 0; nTG < nTGs; nTG++)
	{
		for (unsigned p = 0; p < TGParamCount; p++)
		{
			s_pEngine->SetTGParam (p, TGParamInfo[p].nDefault, nTG);
		}
	}
	s_pEngine->GetEffects ()->SetDefaultRoute ();
	return 1;
}

EMSCRIPTEN_KEEPALIVE unsigned ed_chunk_frames (void) { return Chunk; }
EMSCRIPTEN_KEEPALIVE unsigned ed_tg_count (void) { return s_pEngine->GetToneGenerators (); }

// One chunk (ed_chunk_frames), interleaved L R: returns where it is
EMSCRIPTEN_KEEPALIVE
float32_t *ed_render (void)
{
	s_pEngine->BeginChunk (Chunk);
	for (unsigned nTG = 0; nTG < s_pEngine->GetToneGenerators (); nTG++)
	{
		s_pEngine->RenderTG (nTG, Chunk);
	}
	s_pEngine->MixStereo (s_Out, Chunk, false);
	return s_Out;
}

// Notes and controls

EMSCRIPTEN_KEEPALIVE
void ed_keydown (unsigned nTG, unsigned nNote, unsigned nVelocity)
{
	s_pEngine->KeyDown ((int16_t) nNote, (uint8_t) nVelocity, nTG);
}

EMSCRIPTEN_KEEPALIVE
void ed_keyup (unsigned nTG, unsigned nNote)
{
	s_pEngine->KeyUp ((int16_t) nNote, nTG);
}

// A performance control (CSynthEngine::TTGControl: sustain, mod wheel, ...)
EMSCRIPTEN_KEEPALIVE
void ed_control (unsigned nTG, unsigned nControl, unsigned nValue)
{
	s_pEngine->SetTGControl (nTG, nControl, nValue);
}

EMSCRIPTEN_KEEPALIVE
const char *ed_control_name (unsigned nControl)
{
	return CSynthEngine::GetTGControlName (nControl);
}

// Every TG silent, its controllers at rest
EMSCRIPTEN_KEEPALIVE
void ed_panic (void)
{
	for (unsigned nTG = 0; nTG < s_pEngine->GetToneGenerators (); nTG++)
	{
		s_pEngine->ResetControllers (nTG);
		s_pEngine->SetTGControl (nTG, CSynthEngine::TGControlPanic, 0);
	}
}

// The notes a TG has sounding
EMSCRIPTEN_KEEPALIVE
unsigned ed_voice_count (unsigned nTG)
{
	unsigned nDown, nPedals;
	return s_pEngine->GetVoiceCount (nTG, nDown, nPedals);
}

// TG parameters (core/tgparam.h): their table, and setting one

EMSCRIPTEN_KEEPALIVE unsigned ed_tg_param_count (void) { return TGParamCount; }

EMSCRIPTEN_KEEPALIVE
const char *ed_tg_param_name (unsigned nParam)
{
	return nParam < TGParamCount ? TGParamInfo[nParam].pName : 0;
}

EMSCRIPTEN_KEEPALIVE int ed_tg_param_min (unsigned nParam) { return TGParamInfo[nParam].nMin; }
EMSCRIPTEN_KEEPALIVE int ed_tg_param_max (unsigned nParam) { return TGParamInfo[nParam].nMax; }
EMSCRIPTEN_KEEPALIVE int ed_tg_param_default (unsigned nParam) { return TGParamInfo[nParam].nDefault; }

EMSCRIPTEN_KEEPALIVE
void ed_tg_param (unsigned nTG, unsigned nParam, int nValue)
{
	if (nParam < TGParamCount) s_pEngine->SetTGParam (nParam, nValue, nTG);
}

EMSCRIPTEN_KEEPALIVE
void ed_note_limits (unsigned nTG, unsigned nLow, unsigned nHigh, int nShift)
{
	if (nTG < s_pEngine->GetToneGenerators ()) s_pEngine->SetNoteLimits (nLow, nHigh, nShift, nTG);
}

// A controller's response: 128 values, or 0 for none
EMSCRIPTEN_KEEPALIVE
void ed_response (unsigned nTG, unsigned nSource, const uint8_t *pTable)
{
	s_pEngine->SetResponse (nTG, nSource, pTable);
}

// The voice

// 156 bytes, the DX7's unpacked order; every operator on, no extension
EMSCRIPTEN_KEEPALIVE
void ed_load_voice (unsigned nTG, const uint8_t *pVoice)
{
	if (CToneGenerator *pTG = s_pEngine->GetTG (nTG)) pTG->LoadVoice (pVoice);
}

// One byte while notes may play (as a SysEx parameter change)
EMSCRIPTEN_KEEPALIVE
void ed_write_voice (unsigned nTG, unsigned nOffset, unsigned nValue)
{
	uint8_t uchValue = (uint8_t) (nValue > 255 ? 255 : nValue);
	if (CToneGenerator *pTG = s_pEngine->GetTG (nTG)) pTG->WriteVoice (nOffset, &uchValue, 1);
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
	if (CToneGenerator *pTG = s_pEngine->GetTG (nTG)) pTG->SetOPMask ((uint8_t) (nMask & 0x3F));
}

// TG nTG, if it is an active one and nOp an operator (0..5)
static CToneGenerator *OpTG (unsigned nTG, unsigned nOp)
{
	return nOp < 6 ? s_pEngine->GetTG (nTG) : 0;
}

// An operator's extension (nOp 0..5 is OP1..OP6), ed_ext_size bytes
EMSCRIPTEN_KEEPALIVE unsigned ed_ext_size (void) { return OP_EXT_SIZE; }

EMSCRIPTEN_KEEPALIVE
void ed_op_ext (unsigned nTG, unsigned nOp, const uint8_t *pExt)
{
	if (CToneGenerator *pTG = OpTG (nTG, nOp)) pTG->setOpExt ((uint8_t) nOp, pExt);
}

// Harmonic tables: the slot an operator plays (-1 none), and one built
// (refused while any operator plays the slot)
EMSCRIPTEN_KEEPALIVE
void ed_op_table (unsigned nTG, unsigned nOp, int nSlot)
{
	if (CToneGenerator *pTG = OpTG (nTG, nOp)) pTG->setOpTable ((uint8_t) nOp, nSlot);
}

// A morph wave's second table (-1 none): the two played mixed by the
// operator's amount
EMSCRIPTEN_KEEPALIVE
void ed_op_table2 (unsigned nTG, unsigned nOp, int nSlot)
{
	if (CToneGenerator *pTG = OpTG (nTG, nOp)) pTG->setOpTable2 ((uint8_t) nOp, nSlot);
}

EMSCRIPTEN_KEEPALIVE unsigned ed_table_slots (void) { return FmOpKernel::TableSlots; }
EMSCRIPTEN_KEEPALIVE unsigned ed_max_harmonics (void) { return FmOpKernel::MaxHarmonics; }

EMSCRIPTEN_KEEPALIVE
int ed_wave_table (int nSlot, const float *pAmps, const float *pPhases, unsigned nCount)
{
	return CToneGenerator::BuildWaveTable (s_pEngine, nSlot, pAmps, pPhases, nCount);
}

// The master volume, 0..1 (squared for loudness, as on the Pi)
EMSCRIPTEN_KEEPALIVE
void ed_master_volume (float fVolume)
{
	s_pEngine->SetMasterVolume (fVolume);
}

// A curve's value at fTime (curves.cpp, as md_curve_eval: what
// curves.eval and response.lua's tables use on the Pi): nPoints (1 to
// CCurves::MaxPoints) times and values, nInterp 0 step, 1 linear, 2 cubic
EMSCRIPTEN_KEEPALIVE
float ed_curve_eval (unsigned nInterp, unsigned nPoints, const float *pTimes,
		     const float *pValues, float fTime)
{
	if (nPoints < 1 || nPoints > CCurves::MaxPoints || nInterp >= CCurves::InterpUnknown) return 0.0f;
	return CCurves::Evaluate (nInterp, false, nPoints, pTimes, pValues, fTime);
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
// its y 0 to 1; 1: the pitch's, its y -1 to 1), pRates and pLevels 4 each
// (0-99): for each of its 4 stages, up to nPoints (3 or more) points;
// pOut: 4 x (2 + 2 nPoints) floats (EGRun). 1 if done.
EMSCRIPTEN_KEEPALIVE
int ed_eg_segments (unsigned nKind, const uint8_t *pRates, const uint8_t *pLevels, unsigned nPoints, float *pOut)
{
	if (s_pEngine == 0 || pRates == 0 || pLevels == 0 || pOut == 0 || nPoints < 3 || nKind > 1) return 0;
	int32_t Rates[EGStages], Levels[EGStages];
	for (unsigned i = 0; i < EGStages; i++)
	{
		Rates[i] = pRates[i] > 99 ? 99 : pRates[i];
		Levels[i] = pLevels[i] > 99 ? 99 : pLevels[i];
	}
	if (nKind == 0) EGRun<TOpEG> (Rates, Levels, nPoints, pOut);
	else EGRun<TPitchEG> (Rates, Levels, nPoints, pOut);
	return 1;
}

}

extern "C" {

// The effects (src/core/effects.h): their table, their values, the route

EMSCRIPTEN_KEEPALIVE unsigned ed_fx_count (void) { return CEffects::EffectUnknown; }
EMSCRIPTEN_KEEPALIVE const char *ed_fx_name (unsigned nEffect) { return CEffects::GetName (nEffect); }
EMSCRIPTEN_KEEPALIVE const char *ed_fx_section (unsigned nEffect) { return CEffects::GetSection (nEffect); }
EMSCRIPTEN_KEEPALIVE unsigned ed_bus_count (void) { return CEffects::BusUnknown; }
EMSCRIPTEN_KEEPALIVE const char *ed_bus_name (unsigned nBus) { return CEffects::GetBusName (nBus); }

EMSCRIPTEN_KEEPALIVE
unsigned ed_fx_param_count (unsigned nEffect)
{
	return s_pEngine->GetEffects ()->GetParameterCount (nEffect);
}

static const TEffectParameter *Info (unsigned nEffect, unsigned nParam)
{
	return s_pEngine->GetEffects ()->GetParameterInfo (nEffect, nParam);
}

EMSCRIPTEN_KEEPALIVE const char *ed_fx_param_name (unsigned e, unsigned p) { return Info (e, p) ? Info (e, p)->pName : 0; }
EMSCRIPTEN_KEEPALIVE float ed_fx_param_min (unsigned e, unsigned p) { return Info (e, p)->fMin; }
EMSCRIPTEN_KEEPALIVE float ed_fx_param_max (unsigned e, unsigned p) { return Info (e, p)->fMax; }
EMSCRIPTEN_KEEPALIVE float ed_fx_param_default (unsigned e, unsigned p) { return Info (e, p)->fDefault; }
EMSCRIPTEN_KEEPALIVE float ed_fx_param_step (unsigned e, unsigned p) { return Info (e, p)->fStep; }
EMSCRIPTEN_KEEPALIVE const char *ed_fx_param_unit (unsigned e, unsigned p) { return Info (e, p)->pUnit; }
EMSCRIPTEN_KEEPALIVE const char *ed_fx_param_choices (unsigned e, unsigned p) { return Info (e, p)->pChoices; }
EMSCRIPTEN_KEEPALIVE unsigned ed_fx_param_flags (unsigned e, unsigned p) { return Info (e, p)->nFlags; }

EMSCRIPTEN_KEEPALIVE
void ed_fx_set (unsigned nEffect, unsigned nParam, float fValue)
{
	s_pEngine->GetEffects ()->SetParameter (nEffect, nParam, fValue);
}

EMSCRIPTEN_KEEPALIVE
float ed_fx_get (unsigned nEffect, unsigned nParam)
{
	return s_pEngine->GetEffects ()->GetParameter (nEffect, nParam);
}

// The route: nSteps of 3 bytes (effect, from bus, to bus); 1 if taken
EMSCRIPTEN_KEEPALIVE
int ed_fx_route (const uint8_t *pSteps, unsigned nSteps)
{
	if (nSteps > CEffects::MaxSteps) return 0;
	CEffects::TStep Steps[CEffects::MaxSteps];
	for (unsigned i = 0; i < nSteps; i++)
	{
		Steps[i].nEffect = pSteps[3 * i];
		Steps[i].nFrom = pSteps[3 * i + 1];
		Steps[i].nTo = pSteps[3 * i + 2];
	}
	return s_pEngine->GetEffects ()->SetRoute (Steps, nSteps);
}

// Silences the effects' tails and the TGs' delays
EMSCRIPTEN_KEEPALIVE
void ed_fx_clear (void)
{
	s_pEngine->ClearEffects ();
}

}

// The trace (src/support/trace.h): off in the browser
volatile unsigned g_nTraceMask = 0;
void TraceWrite (unsigned, const char *, ...) {}
