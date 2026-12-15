//
// minidexed.cpp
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
#include "minidexed.h"
#include "trace.h"
#include <circle/logger.h>
#include <circle/memory.h>
#include <circle/sound/pwmsoundbasedevice.h>
#include <circle/sound/i2ssoundbasedevice.h>
#include <circle/sound/hdmisoundbasedevice.h>
#include "nullsoundbasedevice.h"
#include <circle/gpiopin.h>
#include <string.h>
#include <stdio.h>
#include <assert.h>
#include <math.h>
#include "arm_float_to_q23.h"
#include "arm_scale_zip_f32.h"
#include "ramp.h"
#include "bootmark.h"


LOGMODULE ("minidexed");

CMiniDexed::CMiniDexed (CConfig *pConfig, CInterruptSystem *pInterrupt,
			CGPIOManager *pGPIOManager, CI2CMaster *pI2CMaster, CSPIMaster *pSPIMaster, FATFS *pFileSystem)
:
#ifdef ARM_ALLOW_MULTI_CORE
	CMultiCoreSupport (CMemorySystem::Get ()),
#endif
	m_pConfig (pConfig),
	nMasterVolume (1.0f),
	m_fMasterVolumeApplied (1.0f),
	m_UI (this, pGPIOManager, pI2CMaster, pSPIMaster, pConfig),
	m_PCKeyboard (this, pConfig),
	m_SerialMIDI (this, pInterrupt, pConfig),
	m_bUseSerial (false),
	m_bQuadDAC8Chan (false),
	m_pSoundDevice (0),
	m_bChannelsSwapped (pConfig->GetChannelsSwapped ()),
	m_nChunkMaxMicros (0),
	m_Effects (pConfig->GetSampleRate (), pConfig->GetChunkSize () / 2),
	m_Network (this, pConfig),
	m_fMasterVolumeSetting (1.0f),
	m_bMute (false),
	m_bIgnoreAllNotesOff (false),
	m_fFadeTarget (1.0f),
	m_fFadeStep (1.0f),
	m_fFade (1.0f),
	m_Curves (ApplyCurveStub, this)
{
	assert (m_pConfig);

	m_nToneGenerators = m_pConfig->GetToneGenerators();
	// Each TG has voices for the most notes (CConfig::MaxNotes; a voice
	// that does not play costs no time) and plays engine.polyphony of them,
	// or its own polyphony setting (TGParamPolyphony)
	static_assert (CConfig::MaxNotes == CDexedAdapter::MaxVoices, "a TG's voices");
	static_assert (CConfig::MaxNotes == 64, "tgparam.h's polyphony range");
	m_nPolyphony = m_pConfig->GetPolyphony();
	if (m_nPolyphony < 1 || m_nPolyphony > CConfig::MaxNotes)
	{
		m_nPolyphony = CConfig::DefaultNotes;
	}
	m_nVoices = CConfig::MaxNotes;
	LOGNOTE("Tone Generators=%d, Polyphony=%d", m_nToneGenerators, m_nPolyphony);

	for (unsigned i = 0; i < CConfig::AllToneGenerators; i++)
	{
		m_uchMIDIChannel[i] = CMIDIDevice::Disabled;
	}

	for (unsigned i = 0; i < CConfig::AllToneGenerators; i++)
	{
		for (unsigned p = 0; p < TGParamCount; p++)
		{
			m_nTGParam[i][p] = TGParamInfo[p].nDefault;
		}
		m_bTuned[i] = false;
		m_nTuneOffset = 0;
		m_nNoteLimitLow[i] = 0;
		m_nNoteLimitHigh[i] = 127;
		m_nNoteShift[i] = 0;

		// Active the required number of active TGs
		if (i<m_nToneGenerators)
		{

			m_pTG[i] = new CDexedAdapter (CConfig::MaxNotes, pConfig->GetSampleRate ());
			assert (m_pTG[i]);
			m_pTG[i]->SetVoices ((uint8_t) m_nPolyphony);

			m_pTG[i]->setEngineType(pConfig->GetEngineTypeId ());
			m_pTG[i]->activate ();
		}
	}


	for (unsigned i = 0; i < CConfig::MaxUSBMIDIDevices; i++)
	{
		m_pMIDIKeyboard[i] = new CMIDIKeyboard (this, pConfig, i);
		assert (m_pMIDIKeyboard[i]);
	}

	// select the sound device
	const char *pDeviceName = pConfig->GetSoundDevice ();
	if (strcmp (pDeviceName, "i2s") == 0)
	{
		LOGNOTE ("I2S mode");
#if RASPPI==5
		// Quad DAC 8-channel mono only an option for RPI 5
		m_bQuadDAC8Chan = pConfig->GetQuadDAC8Chan ();
#endif
		if (m_bQuadDAC8Chan && (m_nToneGenerators != 8))
		{
			LOGNOTE("ERROR: Quad DAC Mode is only valid when number of TGs = 8.  Defaulting to non-Quad DAC mode,");
			m_bQuadDAC8Chan = false;
		}
		if (m_bQuadDAC8Chan) {
			LOGNOTE ("Configured for Quad DAC 8-channel Mono audio");
			LOGWARN ("The 8-channel output has no effects: each TG goes out as it is");
			m_pSoundDevice = new CI2SSoundBaseDevice (pInterrupt, pConfig->GetSampleRate (),
								  pConfig->GetChunkSize (), false,
								  pI2CMaster, pConfig->GetDACI2CAddress (),
								  CI2SSoundBaseDevice::DeviceModeTXOnly,
								  8);  // 8 channels - L+R x4 across 4 I2S lanes
		}
		else
		{
			m_pSoundDevice = new CI2SSoundBaseDevice (pInterrupt, pConfig->GetSampleRate (),
								  pConfig->GetChunkSize (), false,
								  pI2CMaster, pConfig->GetDACI2CAddress (),
								  CI2SSoundBaseDevice::DeviceModeTXOnly,
								  2);  // 2 channels - L+R
		}
	}
	else if (strcmp (pDeviceName, "hdmi") == 0)
	{
#if RASPPI==5
		LOGNOTE ("HDMI mode NOT supported on RPI 5.");
#else
		LOGNOTE ("HDMI mode");

		m_pSoundDevice = new CHDMISoundBaseDevice (pInterrupt, pConfig->GetSampleRate (),
							   pConfig->GetChunkSize ());

		// The channels are swapped by default in the HDMI sound driver.
		// TODO: Remove this line, when this has been fixed in the driver.
		m_bChannelsSwapped = !m_bChannelsSwapped;
#endif
	}
	else if (strcmp (pDeviceName, "null") == 0)
	{
		LOGNOTE ("Null sound device (no audio output)");

		m_pSoundDevice = new CNullSoundBaseDevice (pConfig->GetSampleRate (),
							   pConfig->GetChunkSize ());
	}
	else
	{
		LOGNOTE ("PWM mode");

		m_pSoundDevice = new CPWMSoundBaseDevice (pInterrupt, pConfig->GetSampleRate (),
							  pConfig->GetChunkSize ());
	}

#ifdef ARM_ALLOW_MULTI_CORE
	for (unsigned nCore = 0; nCore < CORES; nCore++)
	{
		m_CoreStatus[nCore] = CoreStatusInit;
	}
#endif

	// BEGIN setup tg_mixer
	tg_mixer = new AudioStereoMixer<CConfig::AllToneGenerators>(pConfig->GetChunkSize()/2);
	// END setup tgmixer

	// The TGs' output delays, for the longest delay a TG may have
	unsigned nMaxDelay = (unsigned) ceilf (TGParamInfo[TGParamDelay].nMax
					       * (float) pConfig->GetSampleRate () / 100000.0f);
	for (unsigned nTG = 0; nTG < CConfig::AllToneGenerators; nTG++)
	{
		m_TGDelay[nTG].Allocate (nMaxDelay);
		m_nTGDelay[nTG] = 0;
	}

	// main.lua sets the defaults (synth.boot)
};

bool CMiniDexed::Initialize (void)
{
	LOGNOTE("CMiniDexed::Initialize called");
	assert (m_pConfig);
	assert (m_pSoundDevice);

	if (!m_UI.Initialize ())
	{
		return false;
	}


	if (m_SerialMIDI.Initialize ())
	{
		LOGNOTE ("Serial MIDI interface enabled");

		m_bUseSerial = true;
	}
	
	
	// setup and start the sound device
	int Channels = 1;	// 16-bit Mono
#ifdef ARM_ALLOW_MULTI_CORE
	if (m_bQuadDAC8Chan)
	{
		Channels = 8;	// 16-bit 8-channel mono
	}
	else
	{
		Channels = 2;	// 16-bit Stereo
	}
#endif
	// Need 2 x ChunkSize / Channel queue frames as the audio driver uses
	// two DMA channels each of ChunkSize and one single single frame
	// contains a sample for each of all the channels.
	//
	// See discussion here: https://github.com/rsta2/circle/discussions/453
	if (!m_pSoundDevice->AllocateQueueFrames (2 * m_pConfig->GetChunkSize () / Channels))
	{
		LOGERR ("Cannot allocate sound queue");

		return false;
	}

	m_pSoundDevice->SetWriteFormat (SoundFormatSigned24_32, Channels);

	m_nQueueSizeFrames = m_pSoundDevice->GetQueueSizeFrames ();

	m_pSoundDevice->Start ();
	BootMark ("sound start");

#ifdef ARM_ALLOW_MULTI_CORE
	// start secondary cores
	if (!CMultiCoreSupport::Initialize ())
	{
		return false;
	}
#endif

	return true;
}

void CMiniDexed::Process (bool bPlugAndPlayUpdated)
{
	CScheduler* const pScheduler = CScheduler::Get();
#ifndef ARM_ALLOW_MULTI_CORE
	ProcessSound ();
	pScheduler->Yield();
#endif

	for (unsigned i = 0; i < CConfig::MaxUSBMIDIDevices; i++)
	{
		assert (m_pMIDIKeyboard[i]);
		m_pMIDIKeyboard[i]->Process (bPlugAndPlayUpdated);
		pScheduler->Yield();
	}

	m_PCKeyboard.Process (bPlugAndPlayUpdated);

	if (m_bUseSerial)
	{
		m_SerialMIDI.Process ();
		pScheduler->Yield();
	}

	m_UI.Process ();

	// Allow other tasks to run
	pScheduler->Yield();
}

#ifdef ARM_ALLOW_MULTI_CORE

void CMiniDexed::Run (unsigned nCore)
{
	assert (1 <= nCore && nCore < CORES);

	if (nCore == 1)
	{
		m_CoreStatus[nCore] = CoreStatusIdle;			// core 1 ready

		// wait for cores 2 and 3 to be ready
		for (unsigned nCore = 2; nCore < CORES; nCore++)
		{
			while (m_CoreStatus[nCore] != CoreStatusIdle)
			{
				// just wait
			}
		}

		while (m_CoreStatus[nCore] != CoreStatusExit)
		{
			ProcessSound ();
		}
	}
	else								// core 2 and 3
	{
		while (1)
		{
			m_CoreStatus[nCore] = CoreStatusIdle;		// ready to be kicked
			while (m_CoreStatus[nCore] == CoreStatusIdle)
			{
				// just wait
			}

			// now kicked from core 1

			if (m_CoreStatus[nCore] == CoreStatusExit)
			{
				m_CoreStatus[nCore] = CoreStatusUnknown;

				break;
			}

			assert (m_CoreStatus[nCore] == CoreStatusBusy);

			// process the TGs, assigned to this core (2 or 3)

			assert (m_nFramesToProcess <= m_pConfig->MaxChunkSize);
			unsigned nTG = m_pConfig->GetTGsCore1() + (nCore-2)*m_pConfig->GetTGsCore23();
			for (unsigned i = 0; i < m_pConfig->GetTGsCore23(); i++, nTG++)
			{
				assert (nTG < CConfig::AllToneGenerators);
				if (nTG < m_pConfig->GetToneGenerators())
				{
					assert (m_pTG[nTG]);
					m_pTG[nTG]->getSamples (m_OutputLevel[nTG],m_nFramesToProcess);
					DelayTG (nTG, m_OutputLevel[nTG], m_nFramesToProcess);
				}
			}
		}
	}
}

#endif

// The TG parameters (tgparam.h)
const TTGParamInfo TGParamInfo[TGParamCount] =
{
#define TG_PARAM_INFO(id, name, min, max, def, setting, curve, scale)	\
	{name, min, max, def, setting, CCurves::curve, scale},
	TG_PARAMETERS (TG_PARAM_INFO)
#undef TG_PARAM_INFO
};

void CMiniDexed::SetTGParam (unsigned nParam, int nValue, unsigned nTG)
{
	assert (nParam < TGParamCount);
	const TTGParamInfo &Info = TGParamInfo[nParam];
	TRACE (TraceSynth, "%s tg=%u v=%d", Info.pName, nTG + 1, nValue);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	nValue = constrain (nValue, Info.nMin, Info.nMax);
	m_nTGParam[nTG][nParam] = nValue;
	ApplyTGParam (nParam, nTG, (float) nValue);
}

// A modulation source's target as the engine has it (bit 0 pitch, 1
// amplitude, 2 EG bias), from its three switches (from nPitch on)
unsigned CMiniDexed::TargetBits (unsigned nTG, unsigned nPitch) const
{
	return   (m_nTGParam[nTG][nPitch] ? 1 : 0)
	       | (m_nTGParam[nTG][nPitch + 1] ? 2 : 0)
	       | (m_nTGParam[nTG][nPitch + 2] ? 4 : 0);
}

// A value to the engine, in the parameter's range (from a curve: between
// its steps)
void CMiniDexed::ApplyTGParam (unsigned nParam, unsigned nTG, float fValue)
{
	CDexedAdapter *pTG = m_pTG[nTG];
	assert (pTG);
	int nValue = (int) lrintf (fValue);
	switch (nParam)
	{
	case TGParamVolume:
		pTG->setGain (fValue * m_nTGParam[nTG][TGParamExpression] / (127.0f * 127.0f));
		return;
	case TGParamExpression:
		pTG->setGain (m_nTGParam[nTG][TGParamVolume] * fValue / (127.0f * 127.0f));
		return;
	case TGParamPan:
		tg_mixer->pan (nTG, fValue / 127.0f);
		m_Effects.SetPan (nTG, fValue / 127.0f);
		return;
	case TGParamReverbSend:	m_Effects.SetSend (CEffects::BusReverb, nTG, fValue / 99.0f);	return;
	case TGParamDelaySend:	m_Effects.SetSend (CEffects::BusDelay, nTG, fValue / 99.0f);	return;
	case TGParamCompressor:	pTG->setCompressor (nValue != 0);				return;
	case TGParamPolyphony:	pTG->SetVoices ((uint8_t) TGVoices (nTG));			return;
	case TGParamDelay:		// hundredths of a ms, to the nearest sample
		m_nTGDelay[nTG] = (unsigned) lrintf (nValue * (float) m_pConfig->GetSampleRate ()
						     / 100000.0f);
		return;
	case TGParamDetune:	pTG->setMasterTune ((int8_t) nValue);		return;
	case TGParamCutoff:	pTG->setFilterCutoff (fValue / 99.0f);		return;
	case TGParamResonance:	pTG->setFilterResonance (fValue / 99.0f);	return;
	case TGParamPitchBend:	pTG->setPitchbend ((int16_t) nValue);		return;
	case TGParamMono:
		pTG->setMonoMode (nValue);
		pTG->doRefreshVoice ();
		return;
	case TGParamPitchBendRange:	pTG->setPitchbendRange (nValue);	break;
	case TGParamPitchBendStep:	pTG->setPitchbendStep (nValue);		break;
	case TGParamPortaMode:		pTG->setPortamentoMode (nValue);	break;
	case TGParamPortaGliss:		pTG->setPortamentoGlissando (nValue);	break;
	case TGParamPortaTime:		pTG->setPortamentoTime (nValue);	break;
	case TGParamMWRange:	pTG->setMWController (nValue, pTG->getModWheelTarget (), 0);	 break;
	case TGParamFCRange:	pTG->setFCController (nValue, pTG->getFootControllerTarget (), 0); break;
	case TGParamBCRange:	pTG->setBCController (nValue, pTG->getBreathControllerTarget (), 0); break;
	case TGParamATRange:	pTG->setATController (nValue, pTG->getAftertouchTarget (), 0);	 break;
	// a target's switches (pitch, amplitude, EG bias) as the engine's bits
	case TGParamMWPitch: case TGParamMWAmplitude: case TGParamMWEGBias:
		pTG->setModWheelTarget (TargetBits (nTG, TGParamMWPitch));		break;
	case TGParamFCPitch: case TGParamFCAmplitude: case TGParamFCEGBias:
		pTG->setFootControllerTarget (TargetBits (nTG, TGParamFCPitch));	break;
	case TGParamBCPitch: case TGParamBCAmplitude: case TGParamBCEGBias:
		pTG->setBreathControllerTarget (TargetBits (nTG, TGParamBCPitch));	break;
	case TGParamATPitch: case TGParamATAmplitude: case TGParamATEGBias:
		pTG->setAftertouchTarget (TargetBits (nTG, TGParamATPitch));		break;
	default:
		return;
	}
	pTG->ControllersRefreshNow ();	// the controllers: after each change
}

void CMiniDexed::SetMIDIChannel (uint8_t uchChannel, unsigned nTG)
{
	char ch[8];			// the channel as Lua has it: 1-16, omni or off
	snprintf (ch, sizeof ch, "%u", (unsigned) uchChannel + 1);
	TRACE (TraceSynth, "midi_channel tg=%u ch=%s", nTG + 1,
	       uchChannel == CMIDIDevice::OmniMode ? "omni"
	       : uchChannel == CMIDIDevice::Disabled ? "off" : ch);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	assert (uchChannel < CMIDIDevice::ChannelUnknown);

	m_uchMIDIChannel[nTG] = uchChannel;
}

void CMiniDexed::ResetControllers (unsigned nTG)
{
	static const unsigned Rest[] = {
		TGControlModWheel, TGControlFoot, TGControlBreath, TGControlAftertouch,
		TGControlSustain, TGControlSostenuto, TGControlHold
	};

	SetTGParam (TGParamPitchBend, 0, nTG);
	for (unsigned nControl : Rest)
	{
		SetTGControl (nTG, nControl, 0);
	}
	SetTGParam (TGParamExpression, 127, nTG);
	SetTGControl (nTG, TGControlRefresh, 0);
}

void CMiniDexed::Panic (const u8 *pMessage, size_t nLength)
{
	bool bReset = nLength == 1 && pMessage[0] == 0xFF;
	if (   !bReset
	    && (   nLength != 3 || (pMessage[0] & 0xF0) != 0xB0
		|| (pMessage[1] != 120 && pMessage[1] != 121 && pMessage[1] != 123)))
	{
		return;
	}

	u8 ucChannel = pMessage[0] & 0x0F;
	for (unsigned nTG = 0; nTG < m_nToneGenerators; nTG++)
	{
		if (bReset)
		{
			ResetControllers (nTG);
			SetTGControl (nTG, TGControlPanic, 0);
			continue;
		}

		// a TG whose channel is off (scripts play it) on any channel
		u8 ucTGChannel = m_uchMIDIChannel[nTG];
		if (   ucTGChannel != ucChannel && ucTGChannel != CMIDIDevice::OmniMode
		    && ucTGChannel != CMIDIDevice::Disabled)
		{
			continue;
		}

		switch (pMessage[1])
		{
		case 120:	// All Sound Off
			SetTGControl (nTG, TGControlPanic, pMessage[2]);
			break;

		case 121:	// Reset All Controllers
			ResetControllers (nTG);
			break;

		case 123:	// All Notes Off
			if (ucTGChannel != CMIDIDevice::OmniMode && !m_bIgnoreAllNotesOff)
			{
				SetTGControl (nTG, TGControlNotesOff, pMessage[2]);
			}
			break;
		}
	}
}

// A delay in us as frames
unsigned CMiniDexed::DelayFrames (unsigned nDelayUs) const
{
	return (unsigned) ((uint64_t) nDelayUs * m_pConfig->GetSampleRate () / 1000000);
}

void CMiniDexed::KeyUp (int16_t pitch, unsigned nTG, unsigned nDelayUs)
{
	if (nDelayUs != 0)
		TRACE (TraceSynth, "keyup tg=%u note=%d at=%u", nTG + 1, (int) pitch, nDelayUs);
	else
		TRACE (TraceSynth, "keyup tg=%u note=%d", nTG + 1, (int) pitch);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	assert (m_pTG[nTG]);

	pitch = ApplyNoteLimits (pitch, nTG);
	if (pitch >= 0)
	{
		m_pTG[nTG]->keyup (pitch, DelayFrames (nDelayUs));
	}
}

void CMiniDexed::KeyDown (int16_t pitch, uint8_t velocity, unsigned nTG, unsigned nDelayUs)
{
	if (nDelayUs != 0)
		TRACE (TraceSynth, "keydown tg=%u note=%d vel=%u at=%u", nTG + 1, (int) pitch,
		       (unsigned) velocity, nDelayUs);
	else
		TRACE (TraceSynth, "keydown tg=%u note=%d vel=%u", nTG + 1, (int) pitch, (unsigned) velocity);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	assert (m_pTG[nTG]);

	pitch = ApplyNoteLimits (pitch, nTG);
	if (pitch >= 0)
	{
		m_pTG[nTG]->keydown (pitch, velocity, DelayFrames (nDelayUs));
	}
}

// The peak of the TG's last chunk, as rendered (read while the next may
// be: a meter)
float CMiniDexed::GetTGPeak (unsigned nTG) const
{
	if (nTG >= m_nToneGenerators) return 0.0f;
	unsigned nFrames = m_nFramesToProcess;
	if (nFrames > CConfig::MaxChunkSize) nFrames = CConfig::MaxChunkSize;
	float fPeak = 0.0f;
	for (unsigned i = 0; i < nFrames; i++)
	{
		float f = fabsf (m_OutputLevel[nTG][i]);
		if (f > fPeak) fPeak = f;
	}
	return fPeak;
}

void CMiniDexed::SetResponse (unsigned nTG, unsigned nSource, const uint8_t *pTable)
{
	if (nTG >= m_nToneGenerators || nSource >= 4) return;
	if (pTable != 0)
	{
		for (unsigned i = 0; i < 128; i++)
		{
			m_Response[nTG][nSource][i] = pTable[i] > 127 ? 127 : pTable[i];
		}
	}
	m_pTG[nTG]->setControllerCurve ((uint8_t) nSource, pTable != 0 ? m_Response[nTG][nSource] : 0);
	m_pTG[nTG]->ControllersRefreshNow ();
}

void CMiniDexed::SetNoteGain (int16_t pitch, unsigned nTG, float fGain)
{
	if (nTG >= m_nToneGenerators) return;
	pitch = ApplyNoteLimits (pitch, nTG);
	if (pitch < 0) return;
	if (!(fGain >= 0.0f)) fGain = 0.0f;		// also NaN
	if (fGain > 8.0f) fGain = 8.0f;			// +18 dB
	m_pTG[nTG]->setNoteGain ((uint8_t) pitch, fGain);
}

// Semitones to logfreq (1 << 24 an octave), within 4 octaves
void CMiniDexed::SetNotePitch (int16_t pitch, unsigned nTG, float fSemitones)
{
	if (nTG >= m_nToneGenerators) return;
	pitch = ApplyNoteLimits (pitch, nTG);
	if (pitch < 0) return;
	if (!(fSemitones >= -48.0f)) fSemitones = -48.0f;
	if (fSemitones > 48.0f) fSemitones = 48.0f;
	m_pTG[nTG]->setNotePitch ((uint8_t) pitch, (int32_t) lrintf (fSemitones * (16777216.0f / 12.0f)));
}

int16_t CMiniDexed::ApplyNoteLimits (int16_t pitch, unsigned nTG)
{
	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return -1;  // Not an active TG

	if (   pitch < (int16_t) m_nNoteLimitLow[nTG]
	    || pitch > (int16_t) m_nNoteLimitHigh[nTG])
	{
		return -1;
	}

	pitch += m_nNoteShift[nTG];

	if (   pitch < 0
	    || pitch > 127)
	{
		return -1;
	}

	return pitch;
}

// The trace name of each TTGControl, and whether it is a switch
static const struct
{
	const char *pName;
	bool bSwitch;
}
TGControls[CMiniDexed::TGControlUnknown] =
{
	{"sustain", true}, {"sostenuto", true}, {"hold", true},
	{"panic", false}, {"notes_off", false}, {"mod_wheel", false},
	{"breath_control", false}, {"foot_control", false}, {"aftertouch", false},
	{"refresh", false},
};

const char *CMiniDexed::GetTGControlName (unsigned nControl)
{
	return nControl < TGControlUnknown ? TGControls[nControl].pName : 0;
}

void CMiniDexed::SetTGControl (unsigned nTG, unsigned nControl, unsigned nValue,
				unsigned nDelayUs)
{
	if (nControl >= TGControlUnknown)
	{
		return;
	}

	if (nControl == TGControlRefresh)
		TRACE (TraceSynth, "%s tg=%u", TGControls[nControl].pName, nTG + 1);
	else if (TGControls[nControl].bSwitch)
		TRACE (TraceSynth, "%s tg=%u on=%d", TGControls[nControl].pName, nTG + 1, nValue ? 1 : 0);
	else
		TRACE (TraceSynth, "%s tg=%u v=%u", TGControls[nControl].pName, nTG + 1, nValue);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	assert (m_pTG[nTG]);
	m_pTG[nTG]->Control (nControl, nValue > 255 ? 255 : (uint8_t) nValue,
			     DelayFrames (nDelayUs));
}

#ifndef ARM_ALLOW_MULTI_CORE

void CMiniDexed::ProcessSound (void)
{
	assert (m_pSoundDevice);

	unsigned nFrames = m_nQueueSizeFrames - m_pSoundDevice->GetQueueFramesAvail ();
	if (nFrames >= m_nQueueSizeFrames/2)
	{
		unsigned nStartTicks = CTimer::GetClockTicks ();

		m_Curves.Process (nFrames, m_pConfig->GetSampleRate ());

		float32_t SampleBuffer[nFrames];
		m_pTG[0]->getSamples (SampleBuffer, nFrames);
		DelayTG (0, SampleBuffer, nFrames);

		float32_t fMasterVolume = OutputGain (nFrames);
		ScaleRamp (SampleBuffer, nFrames, m_fMasterVolumeApplied, fMasterVolume);
		m_fMasterVolumeApplied = fMasterVolume;

		WriteOutput (SampleBuffer, 1, nFrames);	// mono

		ChunkDone (nStartTicks);
	}
}

#else	// #ifdef ARM_ALLOW_MULTI_CORE

void CMiniDexed::ProcessSound (void)
{
	assert (m_pSoundDevice);
	assert (m_pConfig);

	unsigned nFrames = m_nQueueSizeFrames - m_pSoundDevice->GetQueueFramesAvail ();
	if (nFrames >= m_nQueueSizeFrames/2)
	{
		// only process the minimum number of frames (== chunksize / 2)
		// as the tg_mixer cannot process more
		nFrames = m_nQueueSizeFrames / 2;

		unsigned nStartTicks = CTimer::GetClockTicks ();

		m_nFramesToProcess = nFrames;

		m_Curves.Process (nFrames, m_pConfig->GetSampleRate ());

		// kick secondary cores
		for (unsigned nCore = 2; nCore < CORES; nCore++)
		{
			assert (m_CoreStatus[nCore] == CoreStatusIdle);
			m_CoreStatus[nCore] = CoreStatusBusy;
		}

		// process the TGs assigned to core 1
		assert (nFrames <= CConfig::MaxChunkSize);
		for (unsigned i = 0; i < m_pConfig->GetTGsCore1(); i++)
		{
			assert (m_pTG[i]);
			m_pTG[i]->getSamples (m_OutputLevel[i], nFrames);
			DelayTG (i, m_OutputLevel[i], nFrames);
		}

		// wait for cores 2 and 3 to complete their work
		for (unsigned nCore = 2; nCore < CORES; nCore++)
		{
			while (m_CoreStatus[nCore] != CoreStatusIdle)
			{
				// just wait
			}
		}

		//
		// Audio signal path after tone generators starts here
		//

		float32_t fMasterVolume = OutputGain (nFrames);

		if (m_bQuadDAC8Chan) {
			// This is only supported when there are 8 TGs
			assert (m_nToneGenerators == 8);

			// No mixing is performed by MiniDexed, sound is output in 8 channels.
			// Note: one TG per audio channel; output=mono; no processing.
			const int Channels = 8;  // One TG per channel
			float32_t tmp_float[nFrames*Channels];

			// Convert dual float array (8 chan) to single int16 array (8 chan)
			for(uint16_t i=0; i<nFrames;i++)
			{
				// TGs will alternate on L/R channels for each output
				// reading directly from the TG OutputLevel buffer with
				// no additional processing.
				for (uint8_t tg = 0; tg < Channels; tg++)
				{
					tmp_float[(i*Channels)+tg]=m_OutputLevel[tg][i]
						* RampGain (m_fMasterVolumeApplied, fMasterVolume, i, nFrames);
				}
			}

			m_fMasterVolumeApplied = fMasterVolume;
			WriteOutput (tmp_float, Channels, nFrames);
		}
		else
		{
			// Mix everything down to stereo		
			uint8_t indexL=0, indexR=1;

			// BEGIN TG mixing
			float32_t tmp_float[nFrames*2];

			// get the mix buffer of all TGs
			float32_t *SampleBuffer[2];
			tg_mixer->getBuffers(SampleBuffer);

			tg_mixer->zeroFill();

			for (uint8_t i = 0; i < m_nToneGenerators; i++)
			{
				tg_mixer->doAddMix(i,m_OutputLevel[i]);
			}
			// END TG mixing

			// The effects, by their route (effects.h)
			m_Effects.Process (SampleBuffer[indexL], SampleBuffer[indexR],
					   m_OutputLevel, m_nToneGenerators, nFrames);

			// swap stereo channels if needed prior to writing back out
			if (m_bChannelsSwapped)
			{
				indexL=1;
				indexR=0;
			}

			// Convert dual float array (left, right) to single int16 array (left/right)
			if (fMasterVolume != m_fMasterVolumeApplied)
			{
				ScaleRamp (SampleBuffer[indexL], nFrames, m_fMasterVolumeApplied, fMasterVolume);
				ScaleRamp (SampleBuffer[indexR], nFrames, m_fMasterVolumeApplied, fMasterVolume);
				arm_scale_zip_f32(SampleBuffer[indexL], SampleBuffer[indexR], 1.0f, tmp_float, nFrames);
			}
			else
			{
				arm_scale_zip_f32(SampleBuffer[indexL], SampleBuffer[indexR], fMasterVolume, tmp_float, nFrames);
			}
			m_fMasterVolumeApplied = fMasterVolume;
			WriteOutput (tmp_float, 2, nFrames);
		} // End of Stereo mixing

		ChunkDone (nStartTicks);
	}
}

#endif

void CMiniDexed::WriteOutput (const float32_t *pSamples, unsigned nChannels, unsigned nFrames)
{
	unsigned nSamples = nChannels * nFrames;
	int32_t Out[nSamples];
	arm_float_to_q23 (pSamples, Out, nSamples);

	// Prevent PCM510x analog mute from kicking in
	for (unsigned c = 0; c < nChannels; c++)
	{
		if (Out[nSamples - nChannels + c] == 0)
		{
			Out[nSamples - nChannels + c]++;
		}
	}

	static bool bFirst = true;
	if (bFirst)
	{
		bFirst = false;
		BootMark ("first buffer");
	}
	if (m_pSoundDevice->Write (Out, sizeof Out) != (int) sizeof Out)
	{
		LOGERR ("Sound data dropped");
	}
}

void CMiniDexed::SetOPMask (uint8_t uchOPMask, uint8_t nTG)
{
	TRACE (TraceSynth, "op_mask tg=%u mask=%u", (unsigned) nTG + 1, (unsigned) uchOPMask);

	m_pTG[nTG]->setOPAll (uchOPMask);
}

void CMiniDexed::ClearEffects (void)
{
	TRACE (TraceSynth, "fx_clear");

	m_Effects.Clear ();

	// The TGs' delays: while the fade is down, so a race with the audio
	// cores is silent
	for (unsigned nTG = 0; nTG < CConfig::AllToneGenerators; nTG++)
	{
		m_TGDelay[nTG].Clear ();
	}
}

// A TG's samples, nFrames, m_nTGDelay[nTG] samples late. The line is written
// even at 0, so that a delay set later starts from the TG's recent sound. A
// change of delay while the TG sounds jumps (a click): it is a setting, not
// a control.
void CMiniDexed::DelayTG (unsigned nTG, float32_t *pSamples, unsigned nFrames)
{
	CDelayLine &Line = m_TGDelay[nTG];
	unsigned nDelay = m_nTGDelay[nTG];
	for (unsigned i = 0; i < nFrames; i++)
	{
		Line.Write (pSamples[i]);
		pSamples[i] = Line.Tap (nDelay);
		Line.Advance ();
	}
}

void CMiniDexed::SetFade (float fTarget, float fMillis)
{
	if (!(fTarget >= 0.0f))		// also NAN
	{
		fTarget = 0.0f;
	}
	if (fTarget > 1.0f)
	{
		fTarget = 1.0f;
	}
	float fSamples = fMillis * m_pConfig->GetSampleRate () / 1000.0f;

	TRACE (TraceSynth, "fade v=%d ms=%d", (int) lrintf (fTarget * 1000.0f), (int) lrintf (fMillis));

	m_fFadeStep = fSamples >= 1.0f ? 1.0f / fSamples : 1.0f;
	m_fFadeTarget = fTarget;
}

// The master volume (0 muted), times the fade, which moves towards its
// target by its step a sample (the caller ramps to the result over the
// buffer)
float32_t CMiniDexed::OutputGain (unsigned nFrames)
{
	float32_t fTarget = m_fFadeTarget;
	float32_t fStep = m_fFadeStep * nFrames;
	float32_t fFade = m_fFade;
	if (fFade < fTarget)
	{
		fFade = fFade + fStep < fTarget ? fFade + fStep : fTarget;
	}
	else if (fFade > fTarget)
	{
		fFade = fFade - fStep > fTarget ? fFade - fStep : fTarget;
	}
	m_fFade = fFade;

	return m_bMute ? 0.0f : fFade * nMasterVolume.load (std::memory_order_relaxed);
}

void CMiniDexed::SetMasterVolume (float32_t fVolume)
{
	TRACE (TraceSynth, "master_volume v=%d", (int) (fVolume * 1000000.0f + 0.5f));

	fVolume = constrain (fVolume, 0.0f, 1.0f);
	fVolume *= fVolume;		// to match perceived loudness

	m_fMasterVolumeSetting = fVolume;
	nMasterVolume.store (fVolume, std::memory_order_relaxed);
}

// Muted, the output ramps to silence; the master volume is kept (and may
// change meanwhile)
void CMiniDexed::SetMute (bool bMute)
{
	TRACE (TraceSynth, "mute v=%u", bMute ? 1 : 0);
	m_bMute = bMute;
}

void CMiniDexed::Silence (void)
{
	for (unsigned i = 0; i < CCurves::MaxCurves; i++)
	{
		m_Curves.Stop (i, 0, 0);	// synth.boot() sets the targets again
	}

	for (unsigned i = 0; i < m_nToneGenerators; i++)
	{
		SetTGControl (i, TGControlPanic, 0);
	}

	m_bMute = false;
	m_fFadeStep = 1.0f;
	m_fFadeTarget = 1.0f;

	m_nTuneOffset = 0;
	for (unsigned i = 0; i < CConfig::AllToneGenerators; i++)
	{
		m_bTuned[i] = false;
		if (i < m_nToneGenerators)
		{
			ApplyTuning (i);
		}
	}
}

// Microtuning. Synth_Dexed's equal temperament (midinote_to_logfreq)
static int32_t EqualLogFreq (unsigned nNote)
{
	return 50857777 + ((1 << 24) / 12) * (int32_t) nNote;
}

void CMiniDexed::SetTuning (unsigned nTG, const double *pHz)
{
	TRACE (TraceSynth, "tuning tg=%u %s", nTG + 1, pHz ? "table" : "equal");

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	m_bTuned[nTG] = pHz != 0;
	if (pHz != 0)
	{
		for (unsigned n = 0; n < 128; n++)
		{
			double fHz = pHz[n] > 1.0 ? pHz[n] : 1.0;
			m_TuningBase[nTG][n] = (int32_t) lrint (log2 (fHz) * (1 << 24));
		}
	}
	ApplyTuning (nTG);
}

void CMiniDexed::SetTuneOffset (float fCents)
{
	if (!(fCents >= -2400.0f && fCents <= 2400.0f))	// also NAN
	{
		fCents = 0.0f;
	}
	TRACE (TraceSynth, "tune_offset c100=%d", (int) lrintf (fCents * 100.0f));

	m_nTuneOffset = (int32_t) lrint (fCents / 1200.0 * (1 << 24));
	for (unsigned i = 0; i < m_nToneGenerators; i++)
	{
		ApplyTuning (i);
	}
}

// The table the engine plays: none (its own equal temperament) unless the
// TG has a tuning or there is an offset. Written in place: a note started
// meanwhile may get a part old, part new table.
void CMiniDexed::ApplyTuning (unsigned nTG)
{
	assert (m_pTG[nTG]);
	if (!m_bTuned[nTG] && m_nTuneOffset == 0)
	{
		m_pTG[nTG]->setTuning (0);
		return;
	}

	for (unsigned n = 0; n < 128; n++)
	{
		m_Tuning[nTG][n] = (m_bTuned[nTG] ? m_TuningBase[nTG][n] : EqualLogFreq (n))
				   + m_nTuneOffset;
	}
	m_pTG[nTG]->setTuning (m_Tuning[nTG]);
}

int32_t CMiniDexed::GetNoteLogFreq (unsigned nTG, unsigned nNote) const
{
	if (nTG >= m_nToneGenerators || nNote > 127)
	{
		return 0;
	}
	if (!m_bTuned[nTG] && m_nTuneOffset == 0)
	{
		return EqualLogFreq (nNote);
	}
	return m_Tuning[nTG][nNote];
}

static int Micro (float32_t fValue)
{
	return (int) (fValue * 1000000.0f + (fValue < 0 ? -0.5f : 0.5f));
}

void CMiniDexed::DumpEngine (int nTG, char *pBuffer, unsigned nSize)
{
	assert (pBuffer && nSize > 0);
	pBuffer[0] = '\0';

	if (nTG < 0)
	{
		unsigned n = snprintf (pBuffer, nSize, "master %d",
				       Micro (nMasterVolume.load (std::memory_order_relaxed)));
		if (n < nSize)
		{
			m_Effects.Dump (pBuffer + n, nSize - n);
		}
		return;
	}

	if ((unsigned) nTG >= m_nToneGenerators)
	{
		return;
	}

	CDexedAdapter *pTG = m_pTG[nTG];
	assert (pTG);
	snprintf (pBuffer, nSize,
		  "gain %d pb %u %u mw %u %u fc %u %u bc %u %u at %u %u tune %d porta %u %u %u"
		  " mono %d filter %d %d comp %d transpose %u mix %d %d %d send %d %d %d",
		  Micro (pTG->getGain ()), pTG->getPitchbendRange (), pTG->getPitchbendStep (),
		  pTG->getModWheelRange (), pTG->getModWheelTarget (),
		  pTG->getFootControllerRange (), pTG->getFootControllerTarget (),
		  pTG->getBreathControllerRange (), pTG->getBreathControllerTarget (),
		  pTG->getAftertouchRange (), pTG->getAftertouchTarget (),
		  pTG->getMasterTune (), pTG->getPortamentoMode (), pTG->getPortamentoGlissando (),
		  pTG->getPortamentoTime (), pTG->getMonoMode (),
		  Micro (pTG->getFilterCutoff ()), Micro (pTG->getFilterResonance ()),
		  pTG->getCompressor (), pTG->getVoiceDataElement (144),
		  Micro (tg_mixer->getMultiplier (nTG)), Micro (tg_mixer->getPanorama (nTG, 0)),
		  Micro (tg_mixer->getPanorama (nTG, 1)),
		  Micro (m_Effects.GetSendMultiplier (CEffects::BusReverb, nTG)),
		  Micro (m_Effects.GetSendPanorama (CEffects::BusReverb, nTG, 0)),
		  Micro (m_Effects.GetSendPanorama (CEffects::BusReverb, nTG, 1)));
}

void CMiniDexed::SetNoteLimits (unsigned nLow, unsigned nHigh, int nShift, unsigned nTG)
{
	assert (nTG < CConfig::AllToneGenerators);
	m_nNoteLimitLow[nTG] = nLow;
	m_nNoteLimitHigh[nTG] = nHigh;
	m_nNoteShift[nTG] = nShift;
}

// The largest value of each byte of a voice (the DX7's VCED order: OP6
// first, 21 bytes an operator). The engine checks none of them: an
// algorithm above 31 indexes past its table of algorithms (and its signal
// buffers), a feedback above 7 shifts by a negative count. Every voice
// byte comes in through LoadVoice or WriteVoice, which hold to these, and
// Lua reads them (md_voice_byte_max: lua/voices.lua's Max). 0 past the voice.
uint8_t CMiniDexed::VoiceByteMax (unsigned nOffset)
{
	static const uint8_t OpMax[21] =
	{
		99, 99, 99, 99,	99, 99, 99, 99,	// EG rates, levels
		99, 99, 99, 3, 3,		// breakpoint, depths, curves
		7, 3, 7, 99, 1, 31, 99, 14	// rate scaling, AMS, KVS, level,
						// mode, coarse, fine, detune
	};
	static const uint8_t VoiceMax[] =
	{
		99, 99, 99, 99, 99, 99, 99, 99,	// 126: pitch EG rates, levels
		31, 7, 1,			// 134: algorithm, feedback, osc sync
		99, 99, 99, 99, 1, 5, 7,	// 137: LFO speed .. wave, pitch mod sens
		48				// 144: transpose
	};

	if (nOffset < 126)
	{
		return OpMax[nOffset % 21];
	}
	if (nOffset < 145)
	{
		return VoiceMax[nOffset - 126];
	}
	if (nOffset < NUM_VOICE_PARAMETERS)
	{
		return 127;		// the name; 155, the operators on (unused)
	}
	return 0;
}

static uint8_t VoiceByte (unsigned nOffset, uint8_t uchValue)
{
	uint8_t uchMax = CMiniDexed::VoiceByteMax (nOffset);
	return uchValue < uchMax ? uchValue : uchMax;
}

// As LoadPerformanceParameters loads a performance's voice data (no trace).
// Inactive TGs have no Dexed: C++ dereferenced its unset pointer there.
void CMiniDexed::LoadVoice (const uint8_t *pVoice, unsigned nTG)
{
	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;
	assert (m_pTG[nTG]);

	uint8_t Voice[NUM_VOICE_PARAMETERS];
	for (unsigned i = 0; i < NUM_VOICE_PARAMETERS; i++)
	{
		Voice[i] = VoiceByte (i, pVoice[i]);
	}
	m_pTG[nTG]->loadVoiceParameters (Voice);
	m_pTG[nTG]->resetOpExt ();		// a DX7 voice: no extension
	SetOPMask (0b111111, nTG);
}

void CMiniDexed::SetOpExt (unsigned nTG, unsigned nOp, const uint8_t *pExt)
{
	if (nTG >= m_nToneGenerators || nOp >= 6) return;	// not an active TG
	m_pTG[nTG]->setOpExt ((uint8_t) nOp, pExt);
}

// Zeros for a TG that is not active
void CMiniDexed::GetOpExt (unsigned nTG, unsigned nOp, uint8_t *pExt)
{
	memset (pExt, 0, OP_EXT_SIZE);
	if (nTG >= m_nToneGenerators || nOp >= 6) return;
	m_pTG[nTG]->getOpExt ((uint8_t) nOp, pExt);
}

void CMiniDexed::SetOpTable (unsigned nTG, unsigned nOp, int nSlot)
{
	if (nTG >= m_nToneGenerators || nOp >= 6) return;
	m_pTG[nTG]->setOpTable ((uint8_t) nOp, nSlot);	// (-1 past the slots)
}

int CMiniDexed::GetOpTable (unsigned nTG, unsigned nOp)
{
	if (nTG >= m_nToneGenerators || nOp >= 6) return -1;
	return m_pTG[nTG]->getOpTable ((uint8_t) nOp);
}

bool CMiniDexed::BuildWaveTable (int nSlot, const float *pAmps, const float *pPhases, unsigned nCount)
{
	// (the active TGs: the others are never made, and never render)
	for (unsigned nTG = 0; nTG < m_nToneGenerators; nTG++)
	{
		for (unsigned nOp = 0; nOp < 6; nOp++)
		{
			if (m_pTG[nTG]->getOpTable ((uint8_t) nOp) == nSlot) return false;
		}
	}
	return nCount <= (unsigned) FmOpKernel::MaxHarmonics
	       && FmOpKernel::build_table (nSlot, pAmps, pPhases, (int) nCount);
}

void CMiniDexed::SetOpAmountOffset (unsigned nTG, unsigned nOp, int nOffset)
{
	if (nTG >= m_nToneGenerators || nOp >= 6) return;
	m_pTG[nTG]->setOpAmountOffset ((uint8_t) nOp, nOffset);	// (held to -99..99)
}

// A TG's voice (156 bytes), for saving a performance. Dexed loads only the
// first 155 and never sets the last, so it would be whatever the heap held.
void CMiniDexed::GetVoice (unsigned nTG, uint8_t *pVoice)
{
	assert (nTG < m_nToneGenerators);
	m_pTG[nTG]->getVoiceData (pVoice);
	pVoice[NUM_VOICE_PARAMETERS - 1] = 0;
}

void CMiniDexed::WriteVoice (unsigned nOffset, const uint8_t *pData, unsigned nSize, unsigned nTG)
{
	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG
	assert (m_pTG[nTG]);

	for (unsigned i = 0; i < nSize && nOffset + i < NUM_VOICE_PARAMETERS; i++)
	{
		m_pTG[nTG]->setVoiceDataElement (nOffset + i,
						 VoiceByte (nOffset + i, pData[i]));
	}
}

// The longest audio chunk (debug.profile, the console's stats)
void CMiniDexed::ChunkDone (unsigned nStartTicks)
{
	unsigned nMicros = (CTimer::GetClockTicks () - nStartTicks) / (CLOCKHZ / 1000000);
	if (nMicros > m_nChunkMaxMicros)
	{
		m_nChunkMaxMicros = nMicros;
	}
}

// The voices each TG may use (lua/cpuguard.lua lowers it while the CPU is
// slowed): 1 to the polyphony; notes on voices given up stop. 0: no change.
// The voices TG nTG plays: its polyphony (engine.polyphony if 0), no more
// than the cap (SetVoices)
unsigned CMiniDexed::TGVoices (unsigned nTG) const
{
	unsigned nVoices = m_nTGParam[nTG][TGParamPolyphony];
	if (nVoices == 0)
	{
		nVoices = m_nPolyphony;
	}

	return nVoices < m_nVoices ? nVoices : m_nVoices;
}

unsigned CMiniDexed::SetVoices (unsigned nVoices)
{
	if (nVoices != 0)
	{
		m_nVoices = nVoices < CConfig::MaxNotes ? nVoices : CConfig::MaxNotes;
		for (unsigned i = 0; i < m_nToneGenerators; i++)
		{
			assert (m_pTG[i]);
			m_pTG[i]->SetVoices ((uint8_t) TGVoices (i));
		}
	}

	return m_nVoices;
}

unsigned CMiniDexed::GetVoices (unsigned nTG) const
{
	return nTG < m_nToneGenerators ? TGVoices (nTG) : 0;
}

unsigned CMiniDexed::GetChunkMax (bool bReset)
{
	unsigned nMicros = m_nChunkMaxMicros;
	if (bReset)
	{
		m_nChunkMaxMicros = 0;
	}

	return nMicros;
}

// Curves (curves.h)

void CMiniDexed::ApplyCurveStub (unsigned nTarget, unsigned nTG, float fValue, void *pParam)
{
	static_cast<CMiniDexed *> (pParam)->ApplyCurve (nTarget, nTG, fValue);
}

static float Clamp (float fValue, float fMin, float fMax)
{
	return fValue < fMin ? fMin : (fValue > fMax ? fMax : fValue);
}

// The TG parameter a curve target drives (TGParamCount: none)
static unsigned CurveParam (unsigned nTarget)
{
	for (unsigned p = 0; p < TGParamCount; p++)
	{
		if (TGParamInfo[p].nCurve == nTarget)
		{
			return p;
		}
	}
	return TGParamCount;
}

// The curve targets' names (lua/curves.lua), as CCurves::TTarget
static const char *CurveTargetNames[CCurves::TargetUnknown] =
{
	"", "cutoff", "resonance", "volume", "pan", "reverb_send", "pitch_bend",
	"detune", "master_volume", "delay_send", "fx",
	"op1.amount", "op2.amount", "op3.amount", "op4.amount", "op5.amount", "op6.amount",
};

// An operator's amount offset target: its operator (0..5), else 6
static unsigned CurveOp (unsigned nTarget)
{
	return nTarget >= CCurves::TargetOp1Amount && nTarget <= CCurves::TargetOp6Amount
		? nTarget - CCurves::TargetOp1Amount : 6;
}

bool CMiniDexed::GetCurveTargetInfo (unsigned nTarget, const char **ppName,
				     float *pMin, float *pMax, bool *pPerTG)
{
	if (nTarget == CCurves::TargetNone || nTarget >= CCurves::TargetUnknown)
	{
		return false;
	}
	*ppName = CurveTargetNames[nTarget];
	unsigned nParam = CurveParam (nTarget);
	if (CurveOp (nTarget) < 6)
	{
		*pMin = -99.0f;
		*pMax = 99.0f;
		*pPerTG = true;
	}
	else if (nParam < TGParamCount)
	{
		// the parameter's ends, scaled (symmetric: pitch bend's -8192,
		// one past -8191, is not a curve's)
		const TTGParamInfo &Info = TGParamInfo[nParam];
		*pMax = Info.nMax / Info.fCurveScale;
		*pMin = Info.nMin / Info.fCurveScale;
		if (*pMin < -*pMax) *pMin = -*pMax;
		*pPerTG = true;
	}
	else		// master volume 0..1; an effect parameter's own
	{
		*pMin = 0.0f;
		*pMax = nTarget == CCurves::TargetFX ? NAN : 1.0f;
		*pPerTG = false;
	}
	return true;
}

// From the audio loop: the target only, not the setting (no trace, no
// menu redraw)
void CMiniDexed::ApplyCurve (unsigned nTarget, unsigned nTG, float fValue)
{
	switch (nTarget)
	{
	case CCurves::TargetMasterVolume: {
		float f01 = Clamp (fValue, 0.0f, 1.0f);
		nMasterVolume.store (f01 * f01, std::memory_order_relaxed);	// as SetMasterVolume
		} return;
	case CCurves::TargetFX:
		m_Effects.ApplyParameter (nTG >> 8, nTG & 0xFF, fValue);
		return;
	}
	if (CurveOp (nTarget) < 6)
	{
		SetOpAmountOffset (nTG, CurveOp (nTarget), (int) lrintf (Clamp (fValue, -99.0f, 99.0f)));
		return;
	}

	unsigned nParam = CurveParam (nTarget);
	if (nParam < TGParamCount && nTG < m_nToneGenerators)
	{
		const TTGParamInfo &Info = TGParamInfo[nParam];
		ApplyTGParam (nParam, nTG, Clamp (fValue * Info.fCurveScale,
						  (float) Info.nMin, (float) Info.nMax));
	}
}

void CMiniDexed::RestoreCurveTarget (unsigned nTarget, unsigned nTG)
{
	switch (nTarget)
	{
	case CCurves::TargetMasterVolume:
		nMasterVolume.store (m_fMasterVolumeSetting, std::memory_order_relaxed);
		return;
	case CCurves::TargetFX:
		m_Effects.RestoreParameter (nTG >> 8, nTG & 0xFF);
		return;
	}
	if (CurveOp (nTarget) < 6)
	{
		SetOpAmountOffset (nTG, CurveOp (nTarget), 0);
		return;
	}

	unsigned nParam = CurveParam (nTarget);
	if (nParam < TGParamCount && nTG < m_nToneGenerators)
	{
		SetTGParam (nParam, m_nTGParam[nTG][nParam], nTG);
	}
}

float CMiniDexed::GetCurveTarget (unsigned nTarget, unsigned nTG, bool bApplied)
{
	switch (nTarget)
	{
	case CCurves::TargetMasterVolume:
		return sqrtf (bApplied ? nMasterVolume.load (std::memory_order_relaxed)
				       : m_fMasterVolumeSetting);
	case CCurves::TargetFX:
		return bApplied ? m_Effects.GetApplied (nTG >> 8, nTG & 0xFF)
				: m_Effects.GetParameter (nTG >> 8, nTG & 0xFF);
	}
	if (CurveOp (nTarget) < 6)	// (the setting: none, 0)
	{
		if (nTG >= m_nToneGenerators) return NAN;
		return bApplied ? m_pTG[nTG]->getOpAmountOffset ((uint8_t) CurveOp (nTarget)) : 0.0f;
	}

	unsigned nParam = CurveParam (nTarget);
	if (nParam >= TGParamCount || nTG >= m_nToneGenerators)
	{
		return NAN;
	}
	if (!bApplied)
	{
		return m_nTGParam[nTG][nParam] / TGParamInfo[nParam].fCurveScale;
	}

	unsigned nExpression = m_nTGParam[nTG][TGParamExpression];
	switch (nParam)
	{
	case TGParamCutoff:	return m_pTG[nTG]->getFilterCutoff ();
	case TGParamResonance:	return m_pTG[nTG]->getFilterResonance ();
	case TGParamVolume:
		return nExpression > 0 ? m_pTG[nTG]->getGain () * 127.0f / nExpression : NAN;
	case TGParamPan:	// left = sin (pan * pi/2)
		return asinf (Clamp (tg_mixer->getPanorama (nTG, 0), 0.0f, 1.0f)) * 2.0f / (float) M_PI;
	case TGParamReverbSend:	// the multiplier is gain^4
		return powf (m_Effects.GetSendMultiplier (CEffects::BusReverb, nTG), 0.25f);
	case TGParamDelaySend:
		return powf (m_Effects.GetSendMultiplier (CEffects::BusDelay, nTG), 0.25f);
	default:		// not read back
		return NAN;
	}
}
