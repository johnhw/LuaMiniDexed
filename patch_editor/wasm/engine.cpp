// engine.cpp: MiniDexed's sound for the browser (the patch editor). The
// Pi's own code: Synth_Dexed with MiniDexed's patches, the TG adapter
// (src/audio/dexedadapter.h) and the effects (src/core/effects.cpp); this
// file is only the chunk's mixing, as CMiniDexed::ProcessSound does it, and a
// C API for JavaScript.
//
// Feasibility stage: enough to play TGs through the effects and time it.

#include "dexedadapter.h"
#include "effects.h"
#include "delayline.h"
#include <emscripten/emscripten.h>
#include <stdlib.h>

static const unsigned Chunk = 128;	// frames (an AudioWorklet's quantum)

static unsigned s_nRate;
static unsigned s_nTGs;
static CDexedAdapter *s_pTG[CConfig::AllToneGenerators];
static float32_t s_TGOut[CConfig::AllToneGenerators][CConfig::MaxChunkSize];
static AudioStereoMixer<CConfig::AllToneGenerators> *s_pMixer;
static CEffects *s_pEffects;
static float32_t s_Out[2 * Chunk];	// interleaved L R

extern "C" {

EMSCRIPTEN_KEEPALIVE
int md_init (unsigned nRate, unsigned nTGs, unsigned nEngine)
{
	if (nTGs == 0 || nTGs > CConfig::AllToneGenerators) return 0;
	s_nRate = nRate;
	s_nTGs = nTGs;
	for (unsigned i = 0; i < nTGs; i++)
	{
		s_pTG[i] = new CDexedAdapter (CConfig::MaxNotes, nRate);
		s_pTG[i]->SetVoices (16);
		s_pTG[i]->setEngineType (nEngine);
		s_pTG[i]->activate ();
		s_pTG[i]->loadInitVoice ();
	}
	s_pMixer = new AudioStereoMixer<CConfig::AllToneGenerators> (Chunk);
	s_pEffects = new CEffects ((float32_t) nRate, Chunk);
	s_pEffects->SetDefaultRoute ();
	for (unsigned i = 0; i < nTGs; i++)
	{
		s_pMixer->gain (i, 1.0f);
		s_pMixer->pan (i, 0.5f);
	}
	return 1;
}

EMSCRIPTEN_KEEPALIVE
void md_voices (unsigned nTG, unsigned nVoices)
{
	if (nTG < s_nTGs) s_pTG[nTG]->SetVoices ((uint8_t) nVoices);
}

// 156 bytes: a DX7 voice unpacked, and the operators' enable
EMSCRIPTEN_KEEPALIVE
void md_load_voice (unsigned nTG, uint8_t *pData)
{
	if (nTG < s_nTGs) s_pTG[nTG]->loadVoiceParameters (pData);
}

EMSCRIPTEN_KEEPALIVE
void md_keydown (unsigned nTG, unsigned nNote, unsigned nVelocity)
{
	if (nTG < s_nTGs) s_pTG[nTG]->keydown ((int16_t) nNote, (uint8_t) nVelocity);
}

EMSCRIPTEN_KEEPALIVE
void md_keyup (unsigned nTG, unsigned nNote)
{
	if (nTG < s_nTGs) s_pTG[nTG]->keyup ((int16_t) nNote);
}

// An effect's parameter by name ("enabled", "size", ...): 1 if found
EMSCRIPTEN_KEEPALIVE
int md_fx_set (unsigned nEffect, const char *pName, float fValue)
{
	for (unsigned p = 0; p < s_pEffects->GetParameterCount (nEffect); p++)
	{
		const TEffectParameter *pInfo = s_pEffects->GetParameterInfo (nEffect, p);
		if (pInfo != 0 && strcmp (pInfo->pName, pName) == 0)
		{
			s_pEffects->SetParameter (nEffect, p, fValue);
			return 1;
		}
	}
	return 0;
}

EMSCRIPTEN_KEEPALIVE
void md_send (unsigned nBus, unsigned nTG, float fGain)
{
	s_pEffects->SetSend (nBus, nTG, fGain);
}

// One chunk (Chunk frames), interleaved: returns where it is
EMSCRIPTEN_KEEPALIVE
float32_t *md_render (void)
{
	for (unsigned i = 0; i < s_nTGs; i++)
	{
		s_pTG[i]->getSamples (s_TGOut[i], Chunk);
	}

	float32_t *pBuffer[2];
	s_pMixer->getBuffers (pBuffer);
	s_pMixer->zeroFill ();
	for (unsigned i = 0; i < s_nTGs; i++)
	{
		s_pMixer->doAddMix (i, s_TGOut[i]);
	}
	s_pEffects->Process (pBuffer[0], pBuffer[1], s_TGOut, s_nTGs, Chunk);

	for (unsigned i = 0; i < Chunk; i++)
	{
		s_Out[2 * i] = pBuffer[0][i];
		s_Out[2 * i + 1] = pBuffer[1][i];
	}
	return s_Out;
}

EMSCRIPTEN_KEEPALIVE
unsigned md_chunk_frames (void) { return Chunk; }

}

// The trace (src/support/trace.h): off in the browser
volatile unsigned g_nTraceMask = 0;
void TraceWrite (unsigned, const char *, ...) {}
