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

	void keyup (int16_t pitch, unsigned nTG);
	void keydown (int16_t pitch, uint8_t velocity, unsigned nTG);

	void setSustain (bool sustain, unsigned nTG);
	void setSostenuto (bool sostenuto, unsigned nTG);
	void setHoldMode(bool holdmode, unsigned nTG);
	void panic (uint8_t value, unsigned nTG);
	void notesOff (uint8_t value, unsigned nTG);
	void setModWheel (uint8_t value, unsigned nTG);
	void ControllersRefresh (unsigned nTG);

	void setFootController (uint8_t value, unsigned nTG);
	void setBreathController (uint8_t value, unsigned nTG);
	void setAftertouch (uint8_t value, unsigned nTG);

	void setOPMask(uint8_t uchOPMask, uint8_t nTG);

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

	// Must match lua/synth.lua (GlobalCount) and lua/perf.lua (global_settings)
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
		ParameterPerformanceSelectChannel,
		ParameterPerformanceBank,
		ParameterUnknown
	};

	void SetParameter (TParameter Parameter, int nValue);

	// Curves (curves.h, lua/curves.lua). ApplyCurve sets a target (audio
	// core), not its setting; RestoreCurveTarget applies the setting again.
	// GetCurveTarget: the setting, or what is applied now (NAN if it cannot
	// be read), in the curve's range.
	CCurves *GetCurves (void)	{ return &m_Curves; }
	void ApplyCurve (unsigned nTarget, unsigned nTG, float fValue);
	void RestoreCurveTarget (unsigned nTarget, unsigned nTG);
	float GetCurveTarget (unsigned nTarget, unsigned nTG, bool bApplied);

	void setMasterVolume (float32_t vol);
	void ChangeMasterVolume (int nDelta);
	void SetMute (bool bMute);		// a full reset unmutes
	bool IsMuted (void) const	{ return m_bMute; }
	int GetMasterVolume127() const { float32_t fVolume = nMasterVolume.load (std::memory_order_relaxed); return (int)(fVolume >= 1.0f ? 127 : (fVolume <= 0.0f ? 0 : sqrtf (fVolume) * 127.0f)); }

	CNetwork *GetNetwork (void) { return &m_Network; }

private:
	int16_t ApplyNoteLimits (int16_t pitch, unsigned nTG);	// returns < 0 to ignore note
	void ProcessSound (void);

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
#endif

	void ChunkDone (unsigned nStartTicks);
	volatile unsigned m_nChunkMaxMicros;

	AudioEffectPlateReverb* reverb;
	AudioStereoMixer<CConfig::AllToneGenerators>* tg_mixer;
	AudioStereoMixer<CConfig::AllToneGenerators>* reverb_send_mixer;

	CSpinLock m_ReverbSpinLock;

	CNetwork m_Network;

	bool m_bReverbEnable;		// ParameterReverbEnable (not 0)
	int m_nReverbLevel;		// ParameterReverbLevel
	float32_t m_fMasterVolumeSetting;	// nMasterVolume without a curve
	volatile bool m_bMute;

	CCurves m_Curves;
	static void ApplyCurveStub (unsigned nTarget, unsigned nTG, float fValue, void *pParam);
};

#endif
