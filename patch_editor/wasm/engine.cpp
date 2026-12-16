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
#include <emscripten/emscripten.h>
#include <string.h>

static const unsigned Chunk = 128;	// frames (an AudioWorklet's quantum)

static CSynthEngine *s_pEngine;
static float32_t s_Out[2 * Chunk];	// interleaved L R

extern "C" {

// The engine: nTGs TGs of nPolyphony notes each (0: the default) at
// nRate; nEngine 0 msfa, 1 mki, 2 opl. Once only: 1 if made.
EMSCRIPTEN_KEEPALIVE
int ed_init (unsigned nRate, unsigned nTGs, unsigned nPolyphony, unsigned nEngine)
{
	if (s_pEngine != 0 || nTGs == 0 || nTGs > CConfig::AllToneGenerators) return 0;
	s_pEngine = new CSynthEngine (nTGs, nPolyphony, nRate, Chunk, nEngine);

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
	unsigned nDown;
	return s_pEngine->GetVoiceCount (nTG, nDown);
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
	s_pEngine->LoadVoice (pVoice, nTG);
}

// One byte while notes may play (as a SysEx parameter change)
EMSCRIPTEN_KEEPALIVE
void ed_write_voice (unsigned nTG, unsigned nOffset, unsigned nValue)
{
	uint8_t uchValue = (uint8_t) (nValue > 255 ? 255 : nValue);
	s_pEngine->WriteVoice (nOffset, &uchValue, 1, nTG);
}

EMSCRIPTEN_KEEPALIVE
unsigned ed_voice_byte_max (unsigned nOffset)
{
	return CSynthEngine::VoiceByteMax (nOffset);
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
// (IN_BUS_ONE, OUT_BUS_ADD ...), and FB_IN, FB_OUT. 0 for none.
struct TAlgorithmTable : FmCore
{
	static unsigned Flags (unsigned a, unsigned o) { return a < 32 && o < 6 ? algorithms[a].ops[o] : 0; }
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
	s_pEngine->SetOPMask ((uint8_t) (nMask & 0x3F), (uint8_t) nTG);
}

// An operator's extension (nOp 0..5 is OP1..OP6), ed_ext_size bytes
EMSCRIPTEN_KEEPALIVE unsigned ed_ext_size (void) { return OP_EXT_SIZE; }

EMSCRIPTEN_KEEPALIVE
void ed_op_ext (unsigned nTG, unsigned nOp, const uint8_t *pExt)
{
	s_pEngine->SetOpExt (nTG, nOp, pExt);
}

// Harmonic tables: the slot an operator plays (-1 none), and one built
EMSCRIPTEN_KEEPALIVE
void ed_op_table (unsigned nTG, unsigned nOp, int nSlot)
{
	s_pEngine->SetOpTable (nTG, nOp, nSlot);
}

EMSCRIPTEN_KEEPALIVE unsigned ed_table_slots (void) { return FmOpKernel::TableSlots; }
EMSCRIPTEN_KEEPALIVE unsigned ed_max_harmonics (void) { return FmOpKernel::MaxHarmonics; }

EMSCRIPTEN_KEEPALIVE
int ed_wave_table (int nSlot, const float *pAmps, const float *pPhases, unsigned nCount)
{
	return s_pEngine->BuildWaveTable (nSlot, pAmps, pPhases, nCount);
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
