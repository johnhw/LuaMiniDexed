//
// synthengine.h
//
// MiniDexed - Dexed FM synthesizer for bare metal Raspberry Pi
// Copyright (C) 2022  The MiniDexed Team
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program.  If not, see <http://www.gnu.org/licenses/>.
//
#ifndef _synthengine_h
#define _synthengine_h

#include "config.h"
#include "dexedadapter.h"
#include "tgparam.h"
#include "effects.h"		// (and effect_mixer.hpp, after common.h)
#include "curves.h"
#include "delayline.h"
#include "eventlog.h"
#include <stdint.h>
#include <atomic>

// The synthesizer without the hardware: the TGs and their parameters,
// voices, tunings, note limits and responses, the curves, the effects,
// the TGs' delays, the mixing and the master gain. CMiniDexed runs it on
// the Pi (its sound device, cores, MIDI devices and UI); the patch editor
// compiles it for the browser (patch_editor/wasm). Nothing here may use
// Circle but its spin lock and barriers (dexedadapter.h, curves.h).
//
// A chunk, BeginChunk then either:
// - on the Pi's cores, RenderShare (the TGs shared out; one core mixes
//   them as they are ready: BeginMix, MixReady, FinishStereo), or Mix8
//   after it for the quad DAC;
// - in one place (the patch editor, a single-core Pi): RenderTG for each
//   TG, then MixStereo, or MixMono, which renders its one TG itself.
class CSynthEngine
{
public:
	// nToneGenerators 1..CConfig::AllToneGenerators; nPolyphony (notes per
	// TG) 1..CConfig::MaxNotes, else CConfig::DefaultNotes; nChunkFrames:
	// the most frames a chunk has; nOversampling: how many times
	// nSampleRate the TGs run at (1, 2, 4 ... 32: notes/oversampling.md)
	CSynthEngine (unsigned nToneGenerators, unsigned nPolyphony, unsigned nSampleRate,
		      unsigned nChunkFrames, unsigned nEngineType, unsigned nOversampling = 1);
	~CSynthEngine (void) {}

	unsigned GetToneGenerators (void) const { return m_nToneGenerators; }
	unsigned GetPolyphony (void) const { return m_nPolyphony; }
	unsigned GetSampleRate (void) const { return m_nSampleRate; }
	unsigned GetOversampling (void) const { return m_pTG[0]->getOver (); }

	// A TG parameter (tgparam.h): clamped, traced, stored and applied;
	// an inactive TG's is only traced
	void SetTGParam (unsigned nParam, int nValue, unsigned nTG);
	// The wheels, pedals and pressure to rest (RP-015)
	void ResetControllers (unsigned nTG);
	// Notes and controls are queued for the TG's core (CDexedAdapter):
	// nDelayUs after the start of the next chunk, to a 64-frame block
	void KeyUp (int16_t pitch, unsigned nTG, unsigned nDelayUs = 0);
	void KeyDown (int16_t pitch, uint8_t velocity, unsigned nTG, unsigned nDelayUs = 0);
	// Keys for several TGs that start together: nCount of { TG (from 1),
	// note, velocity (0: a key up) }, all at the start of the same chunk
	// (the next to begin; nDelayUs after it), so that TGs playing one note
	// stay in step (a unison in phase: TGParamPhase). One TG's key alone
	// is applied at once, as KeyDown's.
	void KeysTogether (const int16_t *pKeys, unsigned nCount, unsigned nDelayUs = 0);
	// A note's own gain and pitch offset (Dexed::setNoteGain, setNotePitch)
	void SetNoteGain (int16_t pitch, unsigned nTG, float fGain);
	void SetNotePitch (int16_t pitch, unsigned nTG, float fSemitones);
	// A controller's response (0 wheel, 1 foot, 2 breath, 3 aftertouch): a
	// table of 128 values 0..127, copied; NULL: none (Dexed::setControllerCurve)
	void SetResponse (unsigned nTG, unsigned nSource, const uint8_t *pTable);
	// A TG's performance controls (luaapi.h md_tg_control). The switches
	// take 0 or 1; Panic and NotesOff act on 0 only; Refresh applies the
	// controller values to the voice.
	enum TTGControl
	{
		TGControlSustain	= CDexedAdapter::ControlSustain,
		TGControlSostenuto	= CDexedAdapter::ControlSostenuto,
		TGControlHold		= CDexedAdapter::ControlHold,
		TGControlPanic		= CDexedAdapter::ControlPanic,
		TGControlNotesOff	= CDexedAdapter::ControlNotesOff,
		TGControlModWheel	= CDexedAdapter::ControlModWheel,
		TGControlBreath		= CDexedAdapter::ControlBreath,
		TGControlFoot		= CDexedAdapter::ControlFoot,
		TGControlAftertouch	= CDexedAdapter::ControlAftertouch,
		TGControlRefresh	= CDexedAdapter::ControlRefresh,
		TGControlUnknown	= CDexedAdapter::ControlUnknown
	};
	void SetTGControl (unsigned nTG, unsigned nControl, unsigned nValue);

	// What the TGs are given, as it is given (an active TG's key down or
	// up, control or parameter change): pHook (pParam, the kind (CEventLog's
	// Kind...), the TG from 0, a, b, the delay in us). From the main loop
	// and its interrupts (the panics). 0: none.
	typedef void TEventHook (void *pParam, unsigned nKind, unsigned nTG, unsigned nA, int nB,
				 unsigned nDelayUs);
	void SetEventHook (TEventHook *pHook, void *pParam)
	{
		m_pEventHook = 0;
		m_pEventParam = pParam;
		m_pEventHook = pHook;
	}
	static const char *GetTGControlName (unsigned nControl);	// 0 past the last
	void SetOPMask (uint8_t uchOPMask, uint8_t nTG);
	// For lua/performance.lua, see synthapi.cpp
	void SetNoteLimits (unsigned nLow, unsigned nHigh, int nShift, unsigned nTG);
	// The voice (156 bytes): the rest is lua/synth.lua's
	void LoadVoice (const uint8_t *pVoice, unsigned nTG);	// all operators on
	void GetVoice (unsigned nTG, uint8_t *pVoice);
	void WriteVoice (unsigned nOffset, const uint8_t *pData, unsigned nSize, unsigned nTG);
	// The largest value of each voice byte (0..155), which LoadVoice and
	// WriteVoice hold to; Lua's voice limits are these (md_voice_byte_max)
	static uint8_t VoiceByteMax (unsigned nOffset);
	// Each operator's extension past the DX7 voice (Dexed::setOpExt: nOp
	// 0..5 is OP1..OP6, OP_EXT_SIZE bytes). LoadVoice resets it: a DX7
	// voice has none.
	void SetOpExt (unsigned nTG, unsigned nOp, const uint8_t *pExt);
	void GetOpExt (unsigned nTG, unsigned nOp, uint8_t *pExt);
	void SetOpAmountOffset (unsigned nTG, unsigned nOp, int nOffset);
	void SetOpGain (unsigned nTG, unsigned nOp, int nGain);	// (curves: opN.gain)
	// The harmonic tables (FmOpKernel::build_table; notes/waves.md
	// §4.4): which an operator plays (-1: none; LoadVoice resets it), and
	// one built: true, or false if the kernel refuses, or an operator of
	// any TG plays the slot (it would hear it rewritten)
	void SetOpTable (unsigned nTG, unsigned nOp, int nSlot);
	int GetOpTable (unsigned nTG, unsigned nOp);
	void SetOpTable2 (unsigned nTG, unsigned nOp, int nSlot);
	int GetOpTable2 (unsigned nTG, unsigned nOp);
	bool BuildWaveTable (int nSlot, const float *pAmps, const float *pPhases, unsigned nCount);
	// The cap on every TG's voices (the CPU guard), 1 to CConfig::MaxNotes;
	// 0: reads it. GetVoices: the voices a TG plays (its polyphony, capped)
	unsigned SetVoices (unsigned nVoices);
	unsigned GetVoices (unsigned nTG) const;
	// A TG's voices (CDexedAdapter::GetVoiceCount, GetVoiceInfo); 0, false:
	// not an active TG
	unsigned GetVoiceCount (unsigned nTG, unsigned &rDown, unsigned &rPedals)
	{
		rDown = rPedals = 0;
		return nTG < m_nToneGenerators ? m_pTG[nTG]->GetVoiceCount (rDown, rPedals) : 0;
	}
	// Notes and controls the TGs' queues had no room for (lost), in all
	unsigned GetEventsDropped (void) const
	{
		unsigned n = 0;
		for (unsigned nTG = 0; nTG < m_nToneGenerators; nTG++)
		{
			n += m_pTG[nTG]->GetDropped ();
		}
		return n;
	}
	bool GetVoiceInfo (unsigned nTG, unsigned nVoice, int &rNote, bool &rDown,
			   bool &rSustained, bool &rSounding, float &rLevel, float &rGain,
			   float &rPitch)
	{
		return    nTG < m_nToneGenerators
		       && m_pTG[nTG]->GetVoiceInfo (nVoice, rNote, rDown, rSustained, rSounding,
						    rLevel, rGain, rPitch);
	}
	// A TG's notes (CDexedAdapter::GetNotes): false, nothing merged, if it
	// is not an active TG
	bool GetNotes (unsigned nTG, uint8_t *pState, uint8_t *pLevel)
	{
		if (nTG >= m_nToneGenerators)
		{
			return false;
		}
		m_pTG[nTG]->GetNotes (pState, pLevel);
		return true;
	}
	float GetTGPeak (unsigned nTG) const;
	// The curves stopped, every TG silent and in equal temperament (a full
	// reset, before Lua is started again: synth.boot() sets the defaults)
	void Silence (void);
	// Microtuning (lua/tuning.lua): the frequency (Hz) of each MIDI note
	// 0..127 of a TG (ascending), or NULL: equal temperament (A4 440 Hz).
	// New notes use it. The tune offset (cents) moves every TG.
	void SetTuning (unsigned nTG, const double *pHz);
	void SetTuneOffset (float fCents);
	int32_t GetNoteLogFreq (unsigned nTG, unsigned nNote) const;	// as applied
	// Tests: the engine's own state of a TG, or (nTG < 0) of the effects
	// and the master volume, as text
	void DumpEngine (int nTG, char *pBuffer, unsigned nSize);
	// For the tests: the modulation the TG's controllers give, and its last
	// events applied (CDexedAdapter::GetModulation, GetApplied)
	unsigned GetTGModulation (unsigned nTG) const
	{
		return nTG < m_nToneGenerators ? m_pTG[nTG]->GetModulation () : 0;
	}
	unsigned GetTGApplied (unsigned nTG, uint32_t *pOut, unsigned nMax) const
	{
		return nTG < m_nToneGenerators ? m_pTG[nTG]->GetApplied (pOut, nMax) : 0;
	}
	// The effects, their parameters and their route (effects.h)
	CEffects *GetEffects (void)	{ return &m_Effects; }
	// The chunks in which a TG's sound was not finite, and the TG's
	// filters and compressor were cleared for it
	unsigned GetNotFinite (void) const	{ return m_nNotFinite; }
	// Silences every effect's tail, and the TGs' delays
	void ClearEffects (void);
	// Curves (curves.h, lua/curves.lua). ApplyCurve sets a target (audio
	// core), not its setting; RestoreCurveTarget applies the setting again.
	// GetCurveTarget: the setting, or what is applied now (NAN if it cannot
	// be read), in the curve's range.
	CCurves *GetCurves (void)	{ return &m_Curves; }
	void ApplyCurve (unsigned nTarget, unsigned nTG, float fValue);
	void RestoreCurveTarget (unsigned nTarget, unsigned nTG);
	float GetCurveTarget (unsigned nTarget, unsigned nTG, bool bApplied);
	// A target's name, its range in the curve's units (an effect
	// parameter's: its own) and whether it is a TG's; false if no target
	static bool GetCurveTargetInfo (unsigned nTarget, const char **ppName,
					float *pMin, float *pMax, bool *pPerTG);
	// The master volume: 0..1, squared for loudness
	void SetMasterVolume (float32_t fVolume);
	void SetMute (bool bMute);		// a full reset unmutes
	bool IsMuted (void) const	{ return m_bMute; }
	// The output's fade: a gain (0..1, after the master volume) that moves
	// to fTarget over fMillis per whole step (0: in one buffer). A full
	// reset sets it to 1. GetFade: the gain the last buffer ended at.
	void SetFade (float fTarget, float fMillis);
	float GetFade (void) const	{ return m_fFade; }

	// A chunk of nFrames (at most the nChunkFrames given)
	void BeginChunk (unsigned nFrames);		// the curves
	void RenderTG (unsigned nTG, unsigned nFrames);	// a TG's samples, delayed
	// Or shared out (the cores, after BeginChunk): RenderShare on each
	// renders the next TG none has taken until none is left, so the cores
	// end together however the TGs' costs differ. The core that mixes
	// calls BeginMix first and RenderShare with bMix: between its TGs it
	// mixes those ready, in TG order (the same sums as MixStereo's); then
	// MixReady (true) (the rest, as they are ready) and FinishStereo.
	void RenderShare (unsigned nFrames, bool bMix);
	void BeginMix (unsigned nFrames);
	bool MixReady (bool bWait);			// true: every TG is mixed
	// pDry, if given: the TGs' mix before the effects, at the master
	// gain, interleaved as pOut (the recorder's dry source)
	void FinishStereo (float32_t *pOut, unsigned nFrames, bool bSwap, float32_t *pDry = 0);
	// The TGs mixed and through the effects, at the master gain (ramped
	// over the chunk), interleaved L R (bSwap: R L)
	void MixStereo (float32_t *pOut, unsigned nFrames, bool bSwap);
	// Each of 8 TGs on its own channel, interleaved, at the master gain:
	// no mixing, no effects (the Pi 5's quad DAC)
	void Mix8 (float32_t *pOut, unsigned nFrames);
	// TG 1 alone, rendered and at the master gain (one core: the Pi 1)
	void MixMono (float32_t *pOut, unsigned nFrames);

private:
	int16_t ApplyNoteLimits (int16_t pitch, unsigned nTG);	// returns < 0 to ignore note
	int16_t HeldPitch (int16_t pitch, unsigned nTG);	// a held key's note, else ApplyNoteLimits'
	unsigned DelayFrames (unsigned nDelayUs) const;
	void TGKeyUp (unsigned nTG, int16_t pitch, unsigned nDelayUs);
	void TGKeyDown (unsigned nTG, int16_t pitch, uint8_t velocity, unsigned nDelayUs);
	float32_t OutputGain (unsigned nFrames);	// for this buffer
	unsigned TGVoices (unsigned nTG) const;
	unsigned Voices (unsigned nPolyphony) const;
	void ApplyTuning (unsigned nTG);
	void ApplyTGParam (unsigned nParam, unsigned nTG, float fValue);
	unsigned TargetBits (unsigned nTG, unsigned nPitch) const;
	// Each TG's output delay (TGParamDelay): a delay line on its samples,
	// on the core that makes them
	void DelayTG (unsigned nTG, float32_t *pSamples, unsigned nFrames);
	// RenderShare's TGs rendered: compressed (bCompress: four at once if
	// there are four), delayed, then marked ready to mix
	void FinishTGs (const unsigned *pTG, unsigned nCount, unsigned nFrames, bool bCompress);
	static void ApplyCurveStub (unsigned nTarget, unsigned nTG, float fValue, void *pParam);

private:
	unsigned m_nToneGenerators;
	unsigned m_nPolyphony;
	unsigned m_nSampleRate;
	unsigned m_nVoices;		// the cap (SetVoices), up to CConfig::MaxNotes
	CDexedAdapter *m_pTG[CConfig::AllToneGenerators];
	int m_nTGParam[CConfig::AllToneGenerators][TGParamCount];
	float m_fTGApplied[CConfig::AllToneGenerators][TGParamCount];	// by ApplyTGParam
	// Tunings, as the engine's logfreq ((1 << 24) * log2 (Hz)): the TG's
	// own (m_bTuned) and what it plays (with the offset)
	int32_t m_TuningBase[CConfig::AllToneGenerators][128];
	int32_t m_Tuning[CConfig::AllToneGenerators][128];
	bool m_bTuned[CConfig::AllToneGenerators];
	int32_t m_nTuneOffset;		// logfreq
	unsigned m_nNoteLimitLow[CConfig::AllToneGenerators];
	unsigned m_nNoteLimitHigh[CConfig::AllToneGenerators];
	int m_nNoteShift[CConfig::AllToneGenerators];
	// The pitch each key went down as (-1: up): its key up goes there, if
	// the limits or the shift have changed since
	int8_t m_nKeyPitch[CConfig::AllToneGenerators][128];
	std::atomic<float32_t> nMasterVolume;
	float32_t m_fMasterVolumeApplied;	// the gain of the last audio buffer: a
						// change ramps over the next one
	volatile unsigned m_nFramesToProcess;	// the last chunk's (GetTGPeak)
	// KeysTogether against BeginChunk: the frame the next chunk to begin
	// starts at (the TGs' frames rendered then), and while KeysTogether
	// runs, the frame its keys are due
	CSpinLock m_KeysLock;

	TEventHook * volatile m_pEventHook = 0;
	void *m_pEventParam = 0;
	uint32_t m_nNextChunkFrame = 0;
	bool m_bKeysTogether = false;
	uint32_t m_nKeysFrame = 0;
	float32_t m_OutputLevel[CConfig::AllToneGenerators][CConfig::MaxChunkSize];
	// RenderShare's: the next TG to take, each TG's ready flag (set when
	// its samples are final), the next to mix (the mixing core's)
	unsigned m_nShareNext;
	volatile unsigned m_nNotFinite = 0;	// (any audio core adds to it)
	uint8_t m_bTGReady[CConfig::AllToneGenerators];
	unsigned m_nMixNext;
	uint8_t m_Response[CConfig::AllToneGenerators][4][128];	// SetResponse
	CDelayLine m_TGDelay[CConfig::AllToneGenerators];
	unsigned m_nTGDelay[CConfig::AllToneGenerators];	// samples
	// What the audio plays: a change crossfades from the old tap to the new
	// over TGDelayFade samples (m_nTGDelayFade left; 0: steady at To)
	unsigned m_nTGDelayFrom[CConfig::AllToneGenerators];
	unsigned m_nTGDelayTo[CConfig::AllToneGenerators];
	unsigned m_nTGDelayFade[CConfig::AllToneGenerators];
	static constexpr float MaxFadeMs = 60000.0f;		// SetFade's longest
	AudioStereoMixer<CConfig::AllToneGenerators>* tg_mixer;
	CEffects m_Effects;
	float32_t m_fMasterVolumeSetting;	// nMasterVolume without a curve
	volatile bool m_bMute;
	volatile float32_t m_fFadeTarget;
	volatile float32_t m_fFadeStep;		// per sample
	volatile float32_t m_fFade;		// the audio core's
	CCurves m_Curves;
};

#endif
