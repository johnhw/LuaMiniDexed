//
// minidexed.h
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
#ifndef _minidexed_h
#define _minidexed_h

#include "dexedadapter.h"
#include "config.h"
#include "curves.h"
#include "tgparam.h"
#include "userinterface.h"
#include "midikeyboard.h"
#include "pckeyboard.h"
#include "serialmididevice.h"
#include <circle/timer.h>
#include <fatfs/ff.h>
#include <stdint.h>
#include <string>
#include <atomic>
#include <circle/types.h>
#include <circle/interrupt.h>
#include <circle/gpiomanager.h>
#include <circle/i2cmaster.h>
#include <circle/spimaster.h>
#include <circle/multicore.h>
#include <circle/sound/soundbasedevice.h>
#include <circle/sched/scheduler.h>
#include <circle/spinlock.h>
#include "common.h"
#include "luaapi.h"
#include "effect_mixer.hpp"
#include "effect_platervbstereo.h"
#include "effect_dattorro.h"
#include "effect_delay.h"
#include "effect_chorus.h"
#include "effect_eq.h"
#include "net/network.h"
 
class CMiniDexed
#ifdef ARM_ALLOW_MULTI_CORE
:	public CMultiCoreSupport
#endif
{
public:
	CMiniDexed (CConfig *pConfig, CInterruptSystem *pInterrupt,
		    CGPIOManager *pGPIOManager, CI2CMaster *pI2CMaster, CSPIMaster *pSPIMaster, FATFS *pFileSystem);
	~CMiniDexed (void) {}

	bool Initialize (void);

	void Process (bool bPlugAndPlayUpdated);

#ifdef ARM_ALLOW_MULTI_CORE
	void Run (unsigned nCore);
#endif

	unsigned GetToneGenerators (void) const { return m_nToneGenerators; }
	CUserInterface *GetUserInterface (void) { return &m_UI; }

	// A TG parameter (tgparam.h): clamped, traced, stored and applied;
	// an inactive TG's is only traced
	void SetTGParam (unsigned nParam, int nValue, unsigned nTG);
	int GetTGParam (unsigned nParam, unsigned nTG) const;
	void SetMIDIChannel (uint8_t uchChannel, unsigned nTG);

	void KeyUp (int16_t pitch, unsigned nTG);
	void KeyDown (int16_t pitch, uint8_t velocity, unsigned nTG);

	// A TG's performance controls (luaapi.h md_tg_control). The switches
	// take 0 or 1; Panic and NotesOff act on 0 only; Refresh applies the
	// controller values to the voice.
	enum TTGControl
	{
		TGControlSustain,
		TGControlSostenuto,
		TGControlHold,
		TGControlPanic,
		TGControlNotesOff,
		TGControlModWheel,
		TGControlBreath,
		TGControlFoot,
		TGControlAftertouch,
		TGControlRefresh,
		TGControlUnknown
	};
	void SetTGControl (unsigned nTG, unsigned nControl, unsigned nValue);

	void SetOPMask (uint8_t uchOPMask, uint8_t nTG);

	// For lua/performance.lua, see synthapi.cpp
	void SetNoteLimits (unsigned nLow, unsigned nHigh, int nShift, unsigned nTG);
	// The voice (156 bytes): the rest is lua/synth.lua's
	void LoadVoice (const uint8_t *pVoice, unsigned nTG);	// all operators on
	void GetVoice (unsigned nTG, uint8_t *pVoice);
	void WriteVoice (unsigned nOffset, const uint8_t *pData, unsigned nSize, unsigned nTG);

	// The longest audio chunk so far, in microseconds; the time it may take
	// is ChunkSize / 2 frames
	unsigned GetChunkMax (bool bReset);

	// The curves stopped, every TG silent and in equal temperament (a full
	// reset, before Lua is started again: synth.boot() sets the defaults)
	void Silence (void);

	// Microtuning (lua/tuning.lua): the frequency (Hz) of each MIDI note
	// 0..127 of a TG (ascending), or NULL: equal temperament (A4 440 Hz).
	// New notes use it. The tune offset (cents) moves every TG.
	void SetTuning (unsigned nTG, const double *pHz);
	void SetTuneOffset (float fCents);
	int32_t GetNoteLogFreq (unsigned nTG, unsigned nNote) const;	// as applied

	// For synth.boot(): a TG's controller as the engine has it
	// (kind 0 pitch bend: range and step; 1 modulation wheel, 2 foot,
	// 3 breath, 4 aftertouch: range, assignment and mode), without the
	// stored parameters, as Initialize() set it
	void SetTGController (unsigned nTG, unsigned nKind, unsigned nRange,
			      unsigned nAssign, unsigned nMode);
	// Tests: the engine's own state of a TG, or (nTG < 0) of the effects
	// and the master volume, as text
	void DumpEngine (int nTG, char *pBuffer, unsigned nSize);

	// The engine's global parameters: must match lua/synth.lua (G, the first
	// EngineGlobals) and lua/perf.lua (global_schema). Lua keeps the rest.
	enum TParameter
	{
		ParameterCompressorEnable,
		ParameterReverbEnable,
		ParameterReverbSize,
		ParameterReverbHighDamp,
		ParameterReverbLowDamp,
		ParameterReverbLowPass,
		ParameterReverbDiffusion,
		ParameterReverbLevel,
		ParameterUnknown
	};

	void SetParameter (TParameter Parameter, int nValue);

	// The reverb: the plate (AudioEffectPlateReverb) or Dattorro's
	// (CDattorroReverb). Both take the performance's reverb parameters
	// above; a switch silences the new one's tail. Returns the type before.
	enum TReverbType
	{
		ReverbTypePlate,
		ReverbTypeDattorro,
		ReverbTypeUnknown
	};
	unsigned SetReverbType (unsigned nType);	// ReverbTypeUnknown: only reads
	// Dattorro's own parameters (CDattorroReverb::TParameter)
	void SetDattorroParameter (unsigned nParameter, float fValue);
	float GetDattorroParameter (unsigned nParameter) const;

	// The feedback delay (CFeedbackDelay::TParameter): fed from the reverb's
	// send, mixed into the output and (by its reverb send) the reverb
	void SetDelayParameter (unsigned nParameter, float fValue);
	float GetDelayParameter (unsigned nParameter) const;

	// The chorus (CChorus::TParameter): an insert on the TGs' mix, before
	// the delay and the reverb are added
	void SetChorusParameter (unsigned nParameter, float fValue);
	float GetChorusParameter (unsigned nParameter) const;

	// The equalizer (CEqualizer::TParameter): on the whole mix, after the
	// effects, before the master volume; out of the path while every gain
	// is 0 dB
	void SetEQParameter (unsigned nParameter, float fValue);
	float GetEQParameter (unsigned nParameter) const;

	// Silences every effect's tail (the reverbs, the delay, the chorus, the
	// EQ's filters)
	void ClearEffects (void);

	// Curves (curves.h, lua/curves.lua). ApplyCurve sets a target (audio
	// core), not its setting; RestoreCurveTarget applies the setting again.
	// GetCurveTarget: the setting, or what is applied now (NAN if it cannot
	// be read), in the curve's range.
	CCurves *GetCurves (void)	{ return &m_Curves; }
	void ApplyCurve (unsigned nTarget, unsigned nTG, float fValue);
	void RestoreCurveTarget (unsigned nTarget, unsigned nTG);
	float GetCurveTarget (unsigned nTarget, unsigned nTG, bool bApplied);

	// The master volume: 0..1, squared for loudness
	void SetMasterVolume (float32_t fVolume);
	void SetMute (bool bMute);		// a full reset unmutes
	bool IsMuted (void) const	{ return m_bMute; }

	// The output's fade: a gain (0..1, after the master volume) that moves
	// to fTarget over fMillis per whole step (0: in one buffer). A full
	// reset sets it to 1. GetFade: the gain the last buffer ended at.
	void SetFade (float fTarget, float fMillis);
	float GetFade (void) const	{ return m_fFade; }

	CNetwork *GetNetwork (void) { return &m_Network; }

private:
	int16_t ApplyNoteLimits (int16_t pitch, unsigned nTG);	// returns < 0 to ignore note
	void ProcessSound (void);
	float32_t OutputGain (unsigned nFrames);	// for this buffer

#ifdef ARM_ALLOW_MULTI_CORE
	enum TCoreStatus
	{
		CoreStatusInit,
		CoreStatusIdle,
		CoreStatusBusy,
		CoreStatusExit,
		CoreStatusUnknown
	};
#endif

private:
	CConfig *m_pConfig;

	unsigned m_nToneGenerators;
	unsigned m_nPolyphony;

	CDexedAdapter *m_pTG[CConfig::AllToneGenerators];

	int m_nTGParam[CConfig::AllToneGenerators][TGParamCount];

	// Tunings, as the engine's logfreq ((1 << 24) * log2 (Hz)): the TG's
	// own (m_bTuned) and what it plays (with the offset)
	int32_t m_TuningBase[CConfig::AllToneGenerators][128];
	int32_t m_Tuning[CConfig::AllToneGenerators][128];
	bool m_bTuned[CConfig::AllToneGenerators];
	int32_t m_nTuneOffset;		// logfreq
	void ApplyTuning (unsigned nTG);
	void ApplyTGParam (unsigned nParam, unsigned nTG, float fValue);

	unsigned m_nNoteLimitLow[CConfig::AllToneGenerators];
	unsigned m_nNoteLimitHigh[CConfig::AllToneGenerators];
	int m_nNoteShift[CConfig::AllToneGenerators];

  
	std::atomic<float32_t> nMasterVolume;
	float32_t m_fMasterVolumeApplied;	// the gains of the last audio buffer:
	float32_t m_fReverbLevelApplied;	// a change ramps over the next one

	CUserInterface m_UI;

	CMIDIKeyboard *m_pMIDIKeyboard[CConfig::MaxUSBMIDIDevices];
	CPCKeyboard m_PCKeyboard;
	CSerialMIDIDevice m_SerialMIDI;
	bool m_bUseSerial;
	bool m_bQuadDAC8Chan;

	CSoundBaseDevice *m_pSoundDevice;
	bool m_bChannelsSwapped;
	unsigned m_nQueueSizeFrames;

#ifdef ARM_ALLOW_MULTI_CORE
	volatile TCoreStatus m_CoreStatus[CORES];
	volatile unsigned m_nFramesToProcess;
	float32_t m_OutputLevel[CConfig::AllToneGenerators][CConfig::MaxChunkSize];

	// Each TG's output delay (TGParamDelay): a delay line on its samples,
	// on the core that makes them
	void DelayTG (unsigned nTG, float32_t *pSamples, unsigned nFrames);
	CDelayLine m_TGDelay[CConfig::AllToneGenerators];
	unsigned m_nTGDelay[CConfig::AllToneGenerators];	// samples
#endif

	void ChunkDone (unsigned nStartTicks);
	volatile unsigned m_nChunkMaxMicros;

	AudioEffectPlateReverb* reverb;
	CDattorroReverb *m_pDattorro;
	volatile unsigned m_nReverbType;	// TReverbType
	CFeedbackDelay *m_pDelay;
	CChorus *m_pChorus;
	CEqualizer *m_pEQ;
	AudioStereoMixer<CConfig::AllToneGenerators>* tg_mixer;
	AudioStereoMixer<CConfig::AllToneGenerators>* reverb_send_mixer;

	CSpinLock m_ReverbSpinLock;

	CNetwork m_Network;

	bool m_bReverbEnable;		// ParameterReverbEnable (not 0)
	int m_nReverbLevel;		// ParameterReverbLevel
	float32_t m_fMasterVolumeSetting;	// nMasterVolume without a curve
	volatile bool m_bMute;
	volatile float32_t m_fFadeTarget;
	volatile float32_t m_fFadeStep;		// per sample
	volatile float32_t m_fFade;		// the audio core's

	CCurves m_Curves;
	static void ApplyCurveStub (unsigned nTarget, unsigned nTG, float fValue, void *pParam);
};

#endif
