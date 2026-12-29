// engine.cpp: MiniDexed's sound for the browser (the patch editor): a C API
// for JavaScript over CSynthEngine (src/core/synthengine.h), the code the
// Pi runs. Everything here only passes values through; what they mean is
// the engine's (and the Lua API's, src/lua_support/luaapi.h, which these
// follow). What is the DX7's alone (its voice) is in core_dexed.cpp.
//
// TGs, operators and effects count from 0 here (JavaScript's arrays), not
// from 1 as in Lua. One thread: the AudioWorklet calls ed_render and takes
// the page's messages between chunks.

#include "engine.h"
#include "curves.h"
#include "luaapi.h"
#include <fatfs/ff.h>
#include "minidexed.h"
#include <emscripten/emscripten.h>
#include <string.h>

static const unsigned Chunk = 128;	// frames (an AudioWorklet's quantum)

CSynthEngine *s_pEngine;
static CMiniDexed s_MiniDexed;			// (what a synth core's natives ask for: shim/)
CMiniDexed *CLuaAPI::GetSynthesizer (void) { return &s_MiniDexed; }
unsigned s_nRate;
static float s_Out[2 * Chunk];	// interleaved L R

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
			s_pEngine->SetTGParam (p, CSynthEngine::GetTGDefault (p), nTG);
		}
	}
	s_pEngine->GetEffects ()->SetDefaultRoute ();
	return 1;
}

EMSCRIPTEN_KEEPALIVE unsigned ed_chunk_frames (void) { return Chunk; }
EMSCRIPTEN_KEEPALIVE unsigned ed_tg_count (void) { return s_pEngine->GetToneGenerators (); }

// One chunk (ed_chunk_frames), interleaved L R: returns where it is
EMSCRIPTEN_KEEPALIVE
float *ed_render (void)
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

// At a gain of its own from the start, 0..1 (a soft layer's)
EMSCRIPTEN_KEEPALIVE
void ed_keydown_soft (unsigned nTG, unsigned nNote, unsigned nVelocity, float fGain)
{
	s_pEngine->KeyDown ((int16_t) nNote, (uint8_t) nVelocity, nTG, 0, fGain);
}

EMSCRIPTEN_KEEPALIVE
void ed_keyup (unsigned nTG, unsigned nNote)
{
	s_pEngine->KeyUp ((int16_t) nNote, nTG);
}

// A performance control (CTG::TControl: sustain, mod wheel, ...)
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
		s_pEngine->SetTGControl (nTG, CTG::ControlPanic, 0);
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
EMSCRIPTEN_KEEPALIVE int ed_tg_param_default (unsigned nParam) { return CSynthEngine::GetTGDefault (nParam); }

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

// A file for the synth cores' natives, by its name (shim/cores/fatfs/ff.h), read where a card would be: its bytes stay
// where they are
EMSCRIPTEN_KEEPALIVE
void ed_file (const char *pName, const uint8_t *pBytes, unsigned nBytes) { GivenFiles ()[pName] = { pBytes, nBytes }; }

// The master volume, 0..1 (squared for loudness, as on the Pi)
EMSCRIPTEN_KEEPALIVE
void ed_master_volume (float fVolume)
{
	s_pEngine->SetMasterVolume (fVolume);
}

// The synth cores (cores/api.md): their names, in the engine's order (0 past the last), and which one a TG plays: 1 if
// it does now. A TG's voice is given again after a change

EMSCRIPTEN_KEEPALIVE
const char *ed_core_name (unsigned nCore)
{
	const TCoreInfo *pInfo = CSynthEngine::GetCoreInfo (nCore);
	return pInfo ? pInfo->pName : 0;
}

EMSCRIPTEN_KEEPALIVE int ed_tg_core (unsigned nTG, unsigned nCore) { return s_pEngine->SetCore (nTG, nCore); }

// A core's parameters by number (the voice's, and its own of a TG): their names, 0 past the last; and a TG's: all of
// them, as many as its core has, or one

EMSCRIPTEN_KEEPALIVE
const char *ed_core_param_name (unsigned nCore, unsigned nParam)
{
	const TCoreInfo *pInfo = CSynthEngine::GetCoreInfo (nCore);
	return pInfo ? pInfo->GetParamName (nParam) : 0;
}

EMSCRIPTEN_KEEPALIVE
int ed_voice_params (unsigned nTG, const float *pValues, unsigned nCount)
{
	CTG *pTG = s_pEngine->GetTG (nTG);
	if (pTG == 0 || pTG->GetInfo ()->nVoiceParams != nCount) return 0;
	pTG->LoadVoiceParams (pValues);
	return 1;
}

EMSCRIPTEN_KEEPALIVE
void ed_voice_param (unsigned nTG, unsigned nParam, float fValue)
{
	CTG *pTG = s_pEngine->GetTG (nTG);
	if (pTG && nParam < pTG->GetInfo ()->nVoiceParams) pTG->SetVoiceParam (nParam, fValue);
}

EMSCRIPTEN_KEEPALIVE
float ed_voice_param_get (unsigned nTG, unsigned nParam)
{
	CTG *pTG = s_pEngine->GetTG (nTG);
	return pTG && nParam < pTG->GetInfo ()->nVoiceParams ? pTG->GetVoiceParam (nParam) : 0.0f;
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
void ed_fx_tempo (float fBPM) { s_pEngine->GetEffects ()->SetTempo (fBPM); }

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
