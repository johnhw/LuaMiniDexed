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
#include "tg.h"			// what a TG plays, one of the build's synth cores (cores/README.md)
#include "tgparam.h"
#include "effects.h"		// (and effect_mixer.hpp, after common.h)
#include "curves.h"
#include "delayline.h"
#include "shared.h"
#include "eventlog.h"
#include <stdint.h>
#include <atomic>

#define DECLARE_CORE(name)	namespace name { extern const TCoreInfo Info; }
SYNTH_CORES (DECLARE_CORE)
#undef DECLARE_CORE

// The synthesizer without the hardware: the TGs (each a CTG, one
// of the synth cores') and their parameters, tunings, note limits and responses, the curves, the effects,
// the TGs' delays, the mixing and the master gain. CMiniDexed runs it on
// the Pi (its sound device, cores, MIDI devices and UI); the patch editor
// compiles it for the browser (patch_editor/wasm). Nothing here may use
// Circle but its spin lock and barriers (tgevents.h, curves.h).
//
// A chunk, BeginChunk then either:
// - on the Pi's cores, RenderShare (the TGs shared out; one core mixes
//   them as they are ready: BeginMix, MixReady, FinishStereo), or MixEach
//   after it for an output of a channel for each TG;
// - in one place (the patch editor): RenderTG for each TG, then MixStereo.
class CSynthEngine
{
public:
	// nToneGenerators 1..CConfig::AllToneGenerators; nPolyphony (notes per
	// TG) 1..CConfig::MaxNotes, else DEFAULT_Polyphony (core/fromlua.h); nChunkFrames:
	// the most frames a chunk has; nOversampling: how many times
	// nSampleRate the TGs run at (1, 2, 4 ... 32: notes/oversampling.md)
	CSynthEngine (unsigned nToneGenerators, unsigned nPolyphony, unsigned nSampleRate,
		      unsigned nChunkFrames, unsigned nEngineType, unsigned nOversampling = 1);
	~CSynthEngine (void) {}

	unsigned GetToneGenerators (void) const { return m_nToneGenerators; }
	unsigned GetPolyphony (void) const { return m_nPolyphony; }
	unsigned GetSampleRate (void) const { return m_nSampleRate; }
	unsigned GetOversampling (void) const { return m_nOversampling; }	// of the cores that do

	// The synth cores there are, in the build's order; 0: past the last
	static const TCoreInfo *GetCoreInfo (unsigned nCore);
	// What a TG parameter is at first on a TG that plays core nCore
	static int GetTGDefault (unsigned nParam, unsigned nCore = 0);
	// Which of them a TG plays: at first, the first. Another is given what the TG has, its
	// parameters, tuning, responses and controllers; its voice is the caller's to give. The
	// notes of the one before end. False: no such TG or core, or no memory
	bool SetCore (unsigned nTG, unsigned nCore);
	// It has been made already: a change to it takes no memory
	bool HasSynth (unsigned nTG, unsigned nCore) const
	{
		return nTG < m_nToneGenerators && nCore < MaxCores && m_pSynth[nTG][nCore] != 0;
	}
	unsigned GetCore (unsigned nTG) const { return nTG < m_nToneGenerators ? m_nCore[nTG] : 0; }

	// A TG parameter (tgparam.h): clamped, traced, stored and applied;
	// an inactive TG's is only traced
	void SetTGParam (unsigned nParam, int nValue, unsigned nTG);
	void SetTGSilent (unsigned nTG, bool bSilent)	// not heard, its volume as it is; from the next chunk
	{
		if (nTG < m_nToneGenerators) m_bTGSilent[nTG] = bSilent;
	}
	// The wheels, pedals and pressure to rest (RP-015)
	void ResetControllers (unsigned nTG);
	// Notes and controls are queued for the TG's core (CTGEvents):
	// nDelayUs after the start of the next chunk, to a 64-frame block.
	// fGain: the note's from its start, 0..1, which its own (SetNoteGain)
	// multiplies: how loud a soft layer has it (lua/layers.lua)
	void KeyUp (int16_t pitch, unsigned nTG, unsigned nDelayUs = 0);
	void KeyDown (int16_t pitch, uint8_t velocity, unsigned nTG, unsigned nDelayUs = 0,
		      float fGain = 1.0f);
	// Keys for several TGs that start together: nCount of { TG (from 1),
	// note, velocity (0: a key up), gain (FullGain: 1) }, all at the start of the same chunk
	// (the next to begin; nDelayUs after it), so that TGs playing one note
	// stay in step (a unison in phase: TGParamPhase). One TG's key alone
	// is applied at once, as KeyDown's.
	static const unsigned KeyFields = 4;
	static const int FullGain = 32767;
	void KeysTogether (const int16_t *pKeys, unsigned nCount, unsigned nDelayUs = 0);
	// A note's own gain and pitch offset
	void SetNoteGain (int16_t pitch, unsigned nTG, float fGain);
	void SetNotePitch (int16_t pitch, unsigned nTG, float fSemitones);
	void SetNotePressure (int16_t pitch, unsigned nTG, uint8_t uchValue);
	// A controller's response (0 wheel, 1 foot, 2 breath, 3 aftertouch): a
	// table of 128 values 0..127, copied; NULL: none
	void SetResponse (unsigned nTG, unsigned nSource, const uint8_t *pTable);
	// A TG's performance controls, CTG::TControl (luaapi.h md_tg_control). The switches
	// take 0 or 1; Panic and NotesOff act on 0 only; Refresh applies the
	// controller values to the voice.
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
	// For lua/performance.lua, see synthapi.cpp
	void SetNoteLimits (unsigned nLow, unsigned nHigh, int nShift, unsigned nTG);
	// TG nTG's synth; 0: not an active TG. And if it is that core's (its natives, which then
	// know its class)
	CTG *GetTG (unsigned nTG)
	{
		return nTG < m_nToneGenerators ? m_pTG[nTG] : 0;
	}
	CTG *GetTG (unsigned nTG, const TCoreInfo &rCore)
	{
		return nTG < m_nToneGenerators && m_pTG[nTG]->GetInfo () == &rCore ? m_pTG[nTG] : 0;
	}
	// The cap on every TG's voices (the CPU guard), 1 to CConfig::MaxNotes;
	// 0: reads it. GetVoices: the voices a TG plays (its polyphony, capped)
	unsigned SetVoices (unsigned nVoices);
	unsigned GetVoices (unsigned nTG) const;
	// A TG's voices (CTG::GetVoiceCount, GetVoiceInfo); 0, false:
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
			for (const CTG *pTG : m_pSynth[nTG]) n += pTG != 0 ? pTG->GetDropped () : 0;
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
	// A TG's notes (CTG::GetNotes): false, nothing merged, if it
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
	// events applied (CTG::GetModulation, GetApplied)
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
	// Silences the reverb's and the delay's tails (CEffects::Clear). With a panic of the TGs, whose
	// own delays it ends too, nothing goes on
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
	void SetMasterVolume (float fVolume);
	void SetMute (bool bMute);		// a full reset unmutes
	bool IsMuted (void) const	{ return m_bMute; }
	// The output's fade: a gain (0..1, after the master volume) that moves
	// to fTarget over fMillis per whole step (0: in one buffer). A full
	// reset sets it to 1. GetFade: the gain the last buffer ended at.
	// There are two: of all there is to hear, and of the TGs alone, before the effects, whose tails ring on
	enum TFadeOf { FadeOutput, FadeNotes, FadeCount };
	void SetFade (float fTarget, float fMillis, TFadeOf Of = FadeOutput);
	float GetFade (TFadeOf Of = FadeOutput) const	{ return m_Fade[Of].fNow; }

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
	void FinishStereo (float *pOut, unsigned nFrames, bool bSwap, float *pDry = 0);
	// The TGs mixed and through the effects, at the master gain (ramped
	// over the chunk), interleaved L R (bSwap: R L)
	void MixStereo (float *pOut, unsigned nFrames, bool bSwap);
	// Each of the first nChannels TGs on its own channel, interleaved, at the
	// master gain: no mixing, no effects (the Pi 5's quad DAC: 8; the one TG of a Pi 1: 1)
	void MixEach (float *pOut, unsigned nChannels, unsigned nFrames);
	unsigned GetChunkFrames (void) const	{ return m_nFramesToProcess; }	// BeginChunk's

private:
	int16_t ApplyNoteLimits (int16_t pitch, unsigned nTG);	// returns < 0 to ignore note
	bool IsDroned (unsigned nTG, int nKey) const	{ return (m_nDroned[nTG][nKey / 32] >> nKey % 32 & 1) != 0; }
	void EndDrone (unsigned nTG, int nBut);
	bool IsKeyHeard (unsigned nTG, int nKey);
	int16_t HeldPitch (int16_t pitch, unsigned nTG);	// a held key's note, else ApplyNoteLimits'
	unsigned DelayFrames (unsigned nDelayUs) const;
	void TGKeyUp (unsigned nTG, int16_t pitch, unsigned nDelayUs);
	void TGKeyDown (unsigned nTG, int16_t pitch, uint8_t velocity, unsigned nDelayUs, float fGain);
	float OutputGain (unsigned nFrames);	// for this buffer
	void GiveFade (TFadeOf Of, float fTarget, float fStep);	// both at once, from the next chunk
	float FadeTo (TFadeOf Of, unsigned nFrames);	// this buffer's: where it ends
	unsigned TGVoices (unsigned nTG) const;
	unsigned Voices (unsigned nTG, unsigned nPolyphony) const;
	void ApplyTuning (unsigned nTG);
	void ApplyTGParam (unsigned nParam, unsigned nTG, float fValue);
	float TGGain (unsigned nTG) const	// its volume and expression, as applied; 0 if it is muted
	{
		if (m_bTGSilent[nTG]) return 0.0f;
		return ReadShared (m_fTGApplied[nTG][TGParamVolume]) * ReadShared (m_fTGApplied[nTG][TGParamExpression]) / (127.0f * 127.0f);
	}
	void ToMono (unsigned nTG, unsigned nFrames);
	CTG *GetSynth (unsigned nTG, unsigned nCore);
	unsigned GetChannels (unsigned nTG) const { return m_Played[nTG].pTG->GetInfo ()->nChannels; }
	// Each TG's output delay (TGParamDelay): a delay line on its samples,
	// on the core that makes them
	bool DelayTG (unsigned nTG, float *pSamples, unsigned nFrames);
	// RenderShare's TGs rendered: finished (bFinish, CTG::Render's: four at
	// once if there are four), delayed, then marked ready to mix
	void FinishTGs (const unsigned *pTG, unsigned nCount, unsigned nFrames, bool bFinish);
	static void ApplyCurveStub (unsigned nTarget, unsigned nTG, float fValue, void *pParam);

private:
	unsigned m_nToneGenerators;
	unsigned m_nPolyphony;
	unsigned m_nSampleRate;
	unsigned m_nVoices;		// the cap (SetVoices), up to CConfig::MaxNotes
	unsigned m_nEngineType, m_nOversampling;
	// Each TG's synths, one of a core once the TG has played it (kept then, for ever: the audio is
	// never without one); the one it has now, as core 0 gives it notes; and the one the audio
	// renders, which follows (BeginChunk): the other's notes have their last chunk first.
	//
	// SHARED: core 0 alone writes m_pSynth, m_pTG and m_pNext (SetCore), core 1 reads; guard: flag m_pTG + flag m_pNext
	// The audio's core
	// renders m_Played only, its own, taken from m_pNext as a chunk begins. It reads m_pTG in one
	// place, the curves (Process, before that): a TG's setting goes on moving through a change of
	// synth, on either of the two, which are both whole and stay; what is a core's own (a voice's
	// parameter) was stopped first (StopCores, under the curves' lock)
	static const unsigned MaxCores = 16;
	CTG *m_pSynth[CConfig::AllToneGenerators][MaxCores] = { { 0 } };
	CTG *m_pTG[CConfig::AllToneGenerators];
	unsigned m_nCore[CConfig::AllToneGenerators] = { 0 };
	CTG *m_pNext[CConfig::AllToneGenerators] = { 0 };	// (m_pTG, once it is ready)
	struct TPlayed { CTG *pTG; bool bLast; };	// (bLast: this chunk is its last)
	TPlayed m_Played[CConfig::AllToneGenerators];
	uint8_t m_uchControl[CConfig::AllToneGenerators][CTG::ControlUnknown] = { { 0 } };	// SetTGControl
	int m_nTGParam[CConfig::AllToneGenerators][TGParamCount];
	// SHARED: core 0 sets, and core 1 for a curve (ApplyTGParam); both read; guard: atomic
	// What
	// is made of several is made again each chunk (the gain: BeginChunk), or read under the synth's lock
	float m_fTGApplied[CConfig::AllToneGenerators][TGParamCount];
	// Tunings, as logfreq ((1 << 24) * log2 (Hz)): the TG's
	// own (m_bTuned) and what it plays (with the offset)
	int32_t m_TuningBase[CConfig::AllToneGenerators][128];
	// SHARED: core 0 writes in place (ApplyTuning), the rendering cores read: a note may be of the old one; guard: atomic
	int32_t m_Tuning[CConfig::AllToneGenerators][128];
	bool m_bTuned[CConfig::AllToneGenerators];
	int32_t m_nTuneOffset;		// logfreq
	unsigned m_nNoteLimitLow[CConfig::AllToneGenerators];
	unsigned m_nNoteLimitHigh[CConfig::AllToneGenerators];
	int m_nNoteShift[CConfig::AllToneGenerators];
	// The pitch each key went down as (-1: up): its key up goes there, if
	// the limits or the shift have changed since
	int8_t m_nKeyPitch[CConfig::AllToneGenerators][128];
	uint32_t m_nDroned[CConfig::AllToneGenerators][4];	// a bit a key: held by the TG's drone (TGParamDrone), till it is played again
	// SHARED: core 0 sets it, and core 1 for a curve, core 1 reads; guard: atomic
	std::atomic<float> nMasterVolume;
	float m_fMasterVolumeApplied;	// the gain of the last audio buffer: a
						// change ramps over the next one

	volatile unsigned m_nFramesToProcess;	// SHARED: core 1 sets it (BeginChunk), cores 2 and 3 read; guard: flag m_CoreStatus
	// SHARED: core 0's keys for several TGs (KeysTogether) and core 1 as a chunk begins; guard: lock m_KeysLock
	CSpinLock m_KeysLock;
	uint32_t m_nNextChunkFrame = 0;		// the frame the next chunk to begin starts at (the TGs' frames rendered then)
	bool m_bKeysTogether = false;		// KeysTogether runs, and
	uint32_t m_nKeysFrame = 0;		// ... the frame its keys are due

	// SHARED: core 0 sets it, core 0 and its interrupts call it; guard: atomic
	TEventHook * volatile m_pEventHook = 0;
	void *m_pEventParam = 0;

	// (its core's nChannels: 2, left then right)
	float m_OutputLevel[CConfig::AllToneGenerators][2 * CConfig::MaxChunkSize];
	volatile float m_fTGPeak[CConfig::AllToneGenerators] = { 0 };	// SHARED: the rendering cores set the last chunk's, core 0 reads; guard: atomic
	// RenderShare's: the next TG to take, each TG's ready flag, the next to mix (the mixing core's)
	// SHARED: every audio core takes the next; m_OutputLevel is core 1's to mix once its flag is set; guard: atomic + flag m_bTGReady
	unsigned m_nShareNext;
	uint8_t m_bTGReady[CConfig::AllToneGenerators];
	unsigned m_nMixNext;
	volatile unsigned m_nNotFinite = 0;	// (any audio core adds to it, core 0 reads)

	// SHARED: core 0 writes in place (SetResponse), the rendering cores read; guard: atomic
	uint8_t m_Response[CConfig::AllToneGenerators][4][128];
	bool m_bResponse[CConfig::AllToneGenerators][4] = { { false } };
	CDelayLine m_TGDelay[CConfig::AllToneGenerators][2];	// (the second for a stereo core's)
	unsigned m_nMaxTGDelay;

	CShared<bool> m_bTGSilent[CConfig::AllToneGenerators];	// SHARED: core 0 sets (SetTGSilent), the audio's cores read; guard: atomic
	CShared<unsigned> m_nTGDelay[CConfig::AllToneGenerators];	// SHARED: core 0 sets, and core 1 for a curve, the rendering core follows (samples); guard: atomic
	// What the audio plays: a change crossfades from the old tap to the new
	// over TGDelayFade samples (m_nTGDelayFade left; 0: steady at To)
	unsigned m_nTGDelayFrom[CConfig::AllToneGenerators];
	unsigned m_nTGDelayTo[CConfig::AllToneGenerators];
	unsigned m_nTGDelayFade[CConfig::AllToneGenerators];
	unsigned m_nTGDelaySince[CConfig::AllToneGenerators];	// samples in the line since a panic
	bool m_bTGDelayRest[CConfig::AllToneGenerators] = { false };	// a chunk of silence is still to come
	// SHARED: core 0 and its interrupts set it (a panic), the rendering core clears it; guard: flag m_bTGDelayEnds
	bool m_bTGDelayEnds[CConfig::AllToneGenerators] = { false };

	static constexpr float MaxFadeMs = 60000.0f;		// SetFade's longest
	AudioStereoMixer<CConfig::AllToneGenerators>* tg_mixer;
	CEffects m_Effects;
	float m_fMasterVolumeSetting;	// nMasterVolume without a curve

	volatile bool m_bMute;		// SHARED: core 0 sets it, core 1 reads; guard: atomic

	struct TFade
	{
		// SHARED: core 0 sets both (SetFade), core 1 takes them as a chunk begins; guard: lock m_KeysLock
		float fTargetSet = 1.0f, fStepSet = 1.0f;	// (the step: per sample)
		float fTarget = 1.0f, fStep = 1.0f;		// (as core 1 took them)
		volatile float fNow = 1.0f;	// SHARED: the gain core 1 is at, core 0 reads (GetFade); guard: atomic
	};
	TFade m_Fade[FadeCount];
	float m_fNotesFrom = 1.0f, m_fNotesTo = 1.0f;	// (FadeNotes, in this buffer)
	CCurves m_Curves;
};

#endif
