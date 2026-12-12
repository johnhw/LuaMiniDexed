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
	m_fReverbLevelApplied (0.0f),
	m_UI (this, pGPIOManager, pI2CMaster, pSPIMaster, pConfig),
	m_PCKeyboard (this, pConfig),
	m_SerialMIDI (this, pInterrupt, pConfig),
	m_bUseSerial (false),
	m_bQuadDAC8Chan (false),
	m_pSoundDevice (0),
	m_bChannelsSwapped (pConfig->GetChannelsSwapped ()),
	m_nChunkMaxMicros (0),
	m_Network (this, pConfig),
	m_bReverbEnable (false),
	m_nReverbLevel (99),
	m_fMasterVolumeSetting (1.0f),
	m_bMute (false),
	m_fFadeTarget (1.0f),
	m_fFadeStep (1.0f),
	m_fFade (1.0f),
	m_Curves (ApplyCurveStub, this)
{
	assert (m_pConfig);

	m_nToneGenerators = m_pConfig->GetToneGenerators();
	m_nPolyphony = m_pConfig->GetPolyphony();
	LOGNOTE("Tone Generators=%d, Polyphony=%d", m_nToneGenerators, m_nPolyphony);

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

			m_pTG[i] = new CDexedAdapter (m_nPolyphony, pConfig->GetSampleRate ());
			assert (m_pTG[i]);

			m_pTG[i]->setEngineType(pConfig->GetEngineTypeId ());
			m_pTG[i]->activate ();
		}
	}

	unsigned nUSBGadgetPin = pConfig->GetUSBGadgetPin();
	bool bUSBGadget = pConfig->GetUSBGadget();
	bool bUSBGadgetMode = pConfig->GetUSBGadgetMode();
		
	if (bUSBGadgetMode)
	{
#if RASPPI==5
		LOGNOTE ("USB Gadget (Device) Mode NOT supported on RPI 5");
#else
		if (nUSBGadgetPin == 0)
		{
			LOGNOTE ("USB In Gadget (Device) Mode");
		}
		else
		{
			LOGNOTE ("USB In Gadget (Device) Mode [USBGadgetPin %d = LOW]", nUSBGadgetPin);
		}
#endif
	}
	else
	{
		if (bUSBGadget)
		{
			if (nUSBGadgetPin == 0)
			{
				// This shouldn't be possible...
				LOGNOTE ("USB State Unknown");
			}
			else
			{
				LOGNOTE ("USB In Host Mode [USBGadgetPin %d = HIGH]", nUSBGadgetPin);
			}
		}
		else
		{
			LOGNOTE ("USB In Host Mode");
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

	// BEGIN setup reverb
	reverb_send_mixer = new AudioStereoMixer<CConfig::AllToneGenerators>(pConfig->GetChunkSize()/2);
	reverb = new AudioEffectPlateReverb(pConfig->GetSampleRate());
	m_pDattorro = new CDattorroReverb (pConfig->GetSampleRate ());
	m_nReverbType = ReverbTypePlate;
	// END setup reverb
	m_pDelay = new CFeedbackDelay (pConfig->GetSampleRate ());
	m_pChorus = new CChorus (pConfig->GetSampleRate ());
	m_pEQ = new CEqualizer (pConfig->GetSampleRate ());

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
	TRACE (TraceSynth, "%s tg=%u v=%d", Info.pName, nTG, nValue);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	nValue = constrain (nValue, Info.nMin, Info.nMax);
	m_nTGParam[nTG][nParam] = nValue;
	ApplyTGParam (nParam, nTG, (float) nValue);
}

int CMiniDexed::GetTGParam (unsigned nParam, unsigned nTG) const
{
	assert (nParam < TGParamCount);
	assert (nTG < CConfig::AllToneGenerators);
	return m_nTGParam[nTG][nParam];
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
		reverb_send_mixer->pan (nTG, fValue / 127.0f);
		return;
	case TGParamReverbSend:	reverb_send_mixer->gain (nTG, fValue / 99.0f);	return;
	case TGParamDelay:		// hundredths of a ms, to the nearest sample
		m_nTGDelay[nTG] = (unsigned) lrintf (nValue * (float) m_pConfig->GetSampleRate ()
						     / 100000.0f);
		return;
	case TGParamMasterTune:	pTG->setMasterTune ((int8_t) nValue);		return;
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
	case TGParamMWTarget:	pTG->setModWheelTarget (nValue);		break;
	case TGParamFCTarget:	pTG->setFootControllerTarget (nValue);		break;
	case TGParamBCTarget:	pTG->setBreathControllerTarget (nValue);	break;
	case TGParamATTarget:	pTG->setAftertouchTarget (nValue);		break;
	default:
		return;
	}
	pTG->ControllersRefresh ();	// the controllers: after each change
}

void CMiniDexed::SetMIDIChannel (uint8_t uchChannel, unsigned nTG)
{
	TRACE (TraceSynth, "midi_channel tg=%u ch=%u", nTG, (unsigned) uchChannel);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	assert (uchChannel < CMIDIDevice::ChannelUnknown);

	for (unsigned i = 0; i < CConfig::MaxUSBMIDIDevices; i++)
	{
		assert (m_pMIDIKeyboard[i]);
		m_pMIDIKeyboard[i]->SetChannel (uchChannel, nTG);
	}

	m_PCKeyboard.SetChannel (uchChannel, nTG);

	// Also when serial MIDI is not in use: its device can still get
	// messages (injected by tests)
	m_SerialMIDI.SetChannel (uchChannel, nTG);
	m_Network.SetChannel (uchChannel, nTG);
}

void CMiniDexed::KeyUp (int16_t pitch, unsigned nTG)
{
	TRACE (TraceSynth, "keyup tg=%u note=%d", nTG, (int) pitch);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	assert (m_pTG[nTG]);

	pitch = ApplyNoteLimits (pitch, nTG);
	if (pitch >= 0)
	{
		m_pTG[nTG]->keyup (pitch);
	}
}

void CMiniDexed::KeyDown (int16_t pitch, uint8_t velocity, unsigned nTG)
{
	TRACE (TraceSynth, "keydown tg=%u note=%d vel=%u", nTG, (int) pitch, (unsigned) velocity);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	assert (m_pTG[nTG]);

	pitch = ApplyNoteLimits (pitch, nTG);
	if (pitch >= 0)
	{
		m_pTG[nTG]->keydown (pitch, velocity);
	}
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
	{"panic", false}, {"notes_off", false}, {"modwheel", false},
	{"breath", false}, {"foot", false}, {"aftertouch", false},
	{"controllers_refresh", false},
};

void CMiniDexed::SetTGControl (unsigned nTG, unsigned nControl, unsigned nValue)
{
	if (nControl >= TGControlUnknown)
	{
		return;
	}

	if (nControl == TGControlRefresh)
		TRACE (TraceSynth, "%s tg=%u", TGControls[nControl].pName, nTG);
	else if (TGControls[nControl].bSwitch)
		TRACE (TraceSynth, "%s tg=%u on=%d", TGControls[nControl].pName, nTG, nValue ? 1 : 0);
	else
		TRACE (TraceSynth, "%s tg=%u v=%u", TGControls[nControl].pName, nTG, nValue);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	CDexedAdapter *pTG = m_pTG[nTG];
	assert (pTG);
	uint8_t uchValue = (uint8_t) nValue;
	switch (nControl)
	{
	case TGControlSustain:		pTG->setSustain (nValue != 0);		break;
	case TGControlSostenuto:	pTG->setSostenuto (nValue != 0);	break;
	case TGControlHold:		pTG->setHold (nValue != 0);		break;
	case TGControlPanic:		if (nValue == 0) pTG->panic ();		break;
	case TGControlNotesOff:		if (nValue == 0) pTG->notesOff ();	break;
	case TGControlModWheel:		pTG->setModWheel (uchValue);		break;
	case TGControlBreath:		pTG->setBreathController (uchValue);	break;
	case TGControlFoot:		pTG->setFootController (uchValue);	break;
	case TGControlAftertouch:	pTG->setAftertouch (uchValue);		break;
	case TGControlRefresh:		pTG->ControllersRefresh ();		break;
	}
}

void CMiniDexed::SetParameter (TParameter Parameter, int nValue)
{
	TRACE (TraceSynth, "global_set p=%d v=%d", (int) Parameter, nValue);

	assert (reverb);

	assert (Parameter < ParameterUnknown);

	switch (Parameter)
	{
	case ParameterCompressorEnable:
		for (unsigned nTG = 0; nTG < m_nToneGenerators; nTG++)
		{
			assert (m_pTG[nTG]);
			m_pTG[nTG]->setCompressor (!!nValue);
		}
		break;

	case ParameterReverbEnable:
		m_bReverbEnable = nValue != 0;		// the audio mixes the reverb in
		nValue=constrain((int)nValue,0,1);
		m_ReverbSpinLock.Acquire ();
		reverb->set_bypass (!nValue);
		m_ReverbSpinLock.Release ();
		break;

	case ParameterReverbSize:
		nValue=constrain((int)nValue,0,99);
		m_ReverbSpinLock.Acquire ();
		reverb->size (nValue / 99.0f);
		m_pDattorro->SetSize (nValue / 99.0f);
		m_ReverbSpinLock.Release ();
		break;

	case ParameterReverbHighDamp:
		nValue=constrain((int)nValue,0,99);
		m_ReverbSpinLock.Acquire ();
		reverb->hidamp (nValue / 99.0f);
		m_pDattorro->SetHighDamp (nValue / 99.0f);
		m_ReverbSpinLock.Release ();
		break;

	case ParameterReverbLowDamp:
		nValue=constrain((int)nValue,0,99);
		m_ReverbSpinLock.Acquire ();
		reverb->lodamp (nValue / 99.0f);
		m_ReverbSpinLock.Release ();
		break;

	case ParameterReverbLowPass:
		nValue=constrain((int)nValue,0,99);
		m_ReverbSpinLock.Acquire ();
		reverb->lowpass (nValue / 99.0f);
		m_pDattorro->SetLowPass (nValue / 99.0f);
		m_ReverbSpinLock.Release ();
		break;

	case ParameterReverbDiffusion:
		nValue=constrain((int)nValue,0,99);
		m_ReverbSpinLock.Acquire ();
		reverb->diffusion (nValue / 99.0f);
		m_pDattorro->SetDiffusion (nValue / 99.0f);
		m_ReverbSpinLock.Release ();
		break;

	case ParameterReverbLevel:
		nValue=constrain((int)nValue,0,99);
		m_nReverbLevel = nValue;
		m_ReverbSpinLock.Acquire ();
		reverb->level (nValue / 99.0f);
		m_ReverbSpinLock.Release ();
		break;

	default:
		assert (0);
		break;
	}
}




// The gain of sample i of a buffer whose gain goes from fFrom (the last
// buffer's) to fTo: a ramp over the buffer, so that a change does not click
static inline float32_t RampGain (float32_t fFrom, float32_t fTo, unsigned i, unsigned nFrames)
{
	return fFrom == fTo ? fTo : fFrom + (fTo - fFrom) * (i + 1) / nFrames;
}

static void ScaleRamp (float32_t *pBuffer, unsigned nFrames, float32_t fFrom, float32_t fTo)
{
	if (fFrom == fTo)
	{
		arm_scale_f32 (pBuffer, fTo, pBuffer, nFrames);
		return;
	}

	for (unsigned i = 0; i < nFrames; i++)
	{
		pBuffer[i] *= RampGain (fFrom, fTo, i, nFrames);
	}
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

		// Convert single float array (mono) to int16 array
		int32_t tmp_int[nFrames];
		arm_float_to_q23(SampleBuffer,tmp_int,nFrames);

		// Prevent PCM510x analog mute from kicking in
		if (tmp_int[nFrames - 1] == 0)
		{
			tmp_int[nFrames - 1]++;
		}

		if (m_pSoundDevice->Write (tmp_int, sizeof(tmp_int)) != (int) sizeof(tmp_int))
		{
			LOGERR ("Sound data dropped");
		}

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
			int32_t tmp_int[nFrames*Channels];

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
			arm_float_to_q23(tmp_float,tmp_int,nFrames*Channels);

			// Prevent PCM510x analog mute from kicking in
			for (uint8_t tg = 0; tg < Channels; tg++) 
			{
				if (tmp_int[(nFrames - 1) * Channels + tg] == 0)
				{
					tmp_int[(nFrames - 1) * Channels + tg]++;
				}
			}
			
			if (m_pSoundDevice->Write (tmp_int, sizeof(tmp_int)) != (int) sizeof(tmp_int))
			{
				LOGERR ("Sound data dropped");
			}
		}
		else
		{
			// Mix everything down to stereo		
			uint8_t indexL=0, indexR=1;

			// BEGIN TG mixing
			float32_t tmp_float[nFrames*2];
			int32_t tmp_int[nFrames*2];

			// get the mix buffer of all TGs
			float32_t *SampleBuffer[2];
			tg_mixer->getBuffers(SampleBuffer);

			tg_mixer->zeroFill();

			for (uint8_t i = 0; i < m_nToneGenerators; i++)
			{
				tg_mixer->doAddMix(i,m_OutputLevel[i]);
			}
			// END TG mixing

			// The chorus: an insert on the TGs' mix
			if (!m_pChorus->IsOff ())
			{
				m_ReverbSpinLock.Acquire ();
				m_pChorus->Process (SampleBuffer[indexL], SampleBuffer[indexR], nFrames);
				m_ReverbSpinLock.Release ();
			}

			// BEGIN adding the effects: the delay, then the reverb, both fed
			// from the reverb's send; the delay's echoes go on into the reverb
			// (by its reverb send)
			bool bDelay = !m_pDelay->IsOff ();
			if (m_bReverbEnable || bDelay)
			{
				float32_t *ReverbSendBuffer[2];
				reverb_send_mixer->getBuffers(ReverbSendBuffer);

				reverb_send_mixer->zeroFill();

				for (uint8_t i = 0; i < m_nToneGenerators; i++)
				{
					reverb_send_mixer->doAddMix(i,m_OutputLevel[i]);
				}

				m_ReverbSpinLock.Acquire ();

				if (bDelay)
				{
					float32_t DelayBuffer[2][nFrames];
					m_pDelay->Process (ReverbSendBuffer[indexL], ReverbSendBuffer[indexR],
							   DelayBuffer[indexL], DelayBuffer[indexR], nFrames);
					arm_add_f32(SampleBuffer[indexL], DelayBuffer[indexL], SampleBuffer[indexL], nFrames);
					arm_add_f32(SampleBuffer[indexR], DelayBuffer[indexR], SampleBuffer[indexR], nFrames);

					float32_t fSend = m_pDelay->GetParameter (CFeedbackDelay::ParameterReverbSend);
					if (m_bReverbEnable && fSend > 0.0f)
					{
						for (unsigned i = 0; i < nFrames; i++)
						{
							ReverbSendBuffer[indexL][i] += fSend * DelayBuffer[indexL][i];
							ReverbSendBuffer[indexR][i] += fSend * DelayBuffer[indexR][i];
						}
					}
				}

				if (m_bReverbEnable)
				{
					float32_t ReverbBuffer[2][nFrames];

					if (m_nReverbType == ReverbTypeDattorro)
					{
						m_pDattorro->Process (ReverbSendBuffer[indexL], ReverbSendBuffer[indexR],
								      ReverbBuffer[indexL], ReverbBuffer[indexR], nFrames);
					}
					else
					{
						reverb->doReverb(ReverbSendBuffer[indexL],ReverbSendBuffer[indexR],ReverbBuffer[indexL], ReverbBuffer[indexR],nFrames);
					}

					// scale down and add the reverb buffers by the reverb
					// level (a change ramps over the buffer)
					float32_t fLevel = reverb->get_level();
					ScaleRamp (ReverbBuffer[indexL], nFrames, m_fReverbLevelApplied, fLevel);
					arm_add_f32(SampleBuffer[indexL], ReverbBuffer[indexL], SampleBuffer[indexL], nFrames);
					ScaleRamp (ReverbBuffer[indexR], nFrames, m_fReverbLevelApplied, fLevel);
					arm_add_f32(SampleBuffer[indexR], ReverbBuffer[indexR], SampleBuffer[indexR], nFrames);
					m_fReverbLevelApplied = fLevel;
				}

				m_ReverbSpinLock.Release ();
			}
			// END adding the effects

			// The equalizer, on the whole mix
			if (!m_pEQ->IsOff ())
			{
				m_ReverbSpinLock.Acquire ();
				m_pEQ->Process (SampleBuffer[indexL], SampleBuffer[indexR], nFrames);
				m_ReverbSpinLock.Release ();
			}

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

			arm_float_to_q23(tmp_float,tmp_int,nFrames*2);

			// Prevent PCM510x analog mute from kicking in
			if (tmp_int[nFrames * 2 - 1] == 0)
			{
				tmp_int[nFrames * 2 - 1]++;
			}
			
			if (m_pSoundDevice->Write (tmp_int, sizeof(tmp_int)) != (int) sizeof(tmp_int))
			{
				LOGERR ("Sound data dropped");
			}
		} // End of Stereo mixing

		ChunkDone (nStartTicks);
	}
}

#endif

void CMiniDexed::SetOPMask (uint8_t uchOPMask, uint8_t nTG)
{
	TRACE (TraceSynth, "op_mask tg=%u mask=%u", (unsigned) nTG, (unsigned) uchOPMask);

	m_pTG[nTG]->setOPAll (uchOPMask);
}

unsigned CMiniDexed::SetReverbType (unsigned nType)
{
	unsigned nOld = m_nReverbType;
	if (nType >= ReverbTypeUnknown || nType == nOld)
	{
		return nOld;
	}

	TRACE (TraceSynth, "reverb_type v=%u", nType);

	m_ReverbSpinLock.Acquire ();
	if (nType == ReverbTypeDattorro)		// its tail from before is stale
	{
		m_pDattorro->Clear ();
	}
	else
	{
		reverb->clear ();
	}
	m_nReverbType = nType;
	m_ReverbSpinLock.Release ();

	return nOld;
}

void CMiniDexed::SetDattorroParameter (unsigned nParameter, float fValue)
{
	if (nParameter >= CDattorroReverb::ParameterUnknown)
	{
		return;
	}

	TRACE (TraceSynth, "dattorro p=%u v=%d", nParameter, (int) lrintf (fValue * 1000.0f));

	m_ReverbSpinLock.Acquire ();
	m_pDattorro->SetParameter ((CDattorroReverb::TParameter) nParameter, fValue);
	m_ReverbSpinLock.Release ();
}

float CMiniDexed::GetDattorroParameter (unsigned nParameter) const
{
	return m_pDattorro->GetParameter ((CDattorroReverb::TParameter) nParameter);
}

void CMiniDexed::SetDelayParameter (unsigned nParameter, float fValue)
{
	if (nParameter >= CFeedbackDelay::ParameterUnknown)
	{
		return;
	}

	TRACE (TraceSynth, "delay p=%u v=%d", nParameter, (int) lrintf (fValue * 1000.0f));

	m_ReverbSpinLock.Acquire ();
	m_pDelay->SetParameter ((CFeedbackDelay::TParameter) nParameter, fValue);
	m_ReverbSpinLock.Release ();
}

float CMiniDexed::GetDelayParameter (unsigned nParameter) const
{
	return m_pDelay->GetParameter ((CFeedbackDelay::TParameter) nParameter);
}

void CMiniDexed::SetChorusParameter (unsigned nParameter, float fValue)
{
	if (nParameter >= CChorus::ParameterUnknown)
	{
		return;
	}

	TRACE (TraceSynth, "chorus p=%u v=%d", nParameter, (int) lrintf (fValue * 1000.0f));

	m_ReverbSpinLock.Acquire ();
	m_pChorus->SetParameter ((CChorus::TParameter) nParameter, fValue);
	m_ReverbSpinLock.Release ();
}

float CMiniDexed::GetChorusParameter (unsigned nParameter) const
{
	return m_pChorus->GetParameter ((CChorus::TParameter) nParameter);
}

void CMiniDexed::SetEQParameter (unsigned nParameter, float fValue)
{
	if (nParameter >= CEqualizer::ParameterUnknown)
	{
		return;
	}

	TRACE (TraceSynth, "eq p=%u v=%d", nParameter, (int) lrintf (fValue * 1000.0f));

	m_ReverbSpinLock.Acquire ();
	m_pEQ->SetParameter ((CEqualizer::TParameter) nParameter, fValue);
	m_ReverbSpinLock.Release ();
}

float CMiniDexed::GetEQParameter (unsigned nParameter) const
{
	return m_pEQ->GetParameter ((CEqualizer::TParameter) nParameter);
}

void CMiniDexed::ClearEffects (void)
{
	TRACE (TraceSynth, "fx_clear");

	m_ReverbSpinLock.Acquire ();
	reverb->clear ();
	m_pDattorro->Clear ();
	m_pDelay->Clear ();
	m_pChorus->Clear ();
	m_pEQ->Clear ();
	m_ReverbSpinLock.Release ();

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
	TRACE (TraceSynth, "tuning tg=%u %s", nTG, pHz ? "table" : "equal");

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

void CMiniDexed::SetTGController (unsigned nTG, unsigned nKind, unsigned nRange,
				  unsigned nAssign, unsigned nMode)
{
	TRACE (TraceSynth, "tg_controller tg=%u kind=%u range=%u assign=%u mode=%u",
	       nTG, nKind, nRange, nAssign, nMode);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG
	assert (m_pTG[nTG]);

	switch (nKind)
	{
	case 0:	m_pTG[nTG]->setPBController (nRange, nAssign);		break;
	case 1:	m_pTG[nTG]->setMWController (nRange, nAssign, nMode);	break;
	case 2:	m_pTG[nTG]->setFCController (nRange, nAssign, nMode);	break;
	case 3:	m_pTG[nTG]->setBCController (nRange, nAssign, nMode);	break;
	case 4:	m_pTG[nTG]->setATController (nRange, nAssign, nMode);	break;
	default:							break;
	}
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
		float32_t Reverb[10];
		reverb->get_state (Reverb);
		unsigned n = snprintf (pBuffer, nSize, "master %d reverb",
				       Micro (nMasterVolume.load (std::memory_order_relaxed)));
		for (unsigned i = 0; i < 10 && n < nSize; i++)
		{
			n += snprintf (pBuffer + n, nSize - n, " %d", Micro (Reverb[i]));
		}
		if (m_nReverbType == ReverbTypeDattorro)
		{
			n += snprintf (pBuffer + n, nSize - n, " dattorro");	// in thousandths
			for (unsigned i = 0; i < CDattorroReverb::ParameterUnknown && n < nSize; i++)
			{
				n += snprintf (pBuffer + n, nSize - n, " %d",
					       (int) lrintf (GetDattorroParameter (i) * 1000.0f));
			}
		}
		if (GetDelayParameter (CFeedbackDelay::ParameterLevel) > 0.0f)
		{
			n += snprintf (pBuffer + n, nSize - n, " delay");	// in thousandths
			for (unsigned i = 0; i < CFeedbackDelay::ParameterUnknown && n < nSize; i++)
			{
				n += snprintf (pBuffer + n, nSize - n, " %d",
					       (int) lrintf (GetDelayParameter (i) * 1000.0f));
			}
		}
		if (GetChorusParameter (CChorus::ParameterLevel) > 0.0f)
		{
			n += snprintf (pBuffer + n, nSize - n, " chorus");	// in thousandths
			for (unsigned i = 0; i < CChorus::ParameterUnknown && n < nSize; i++)
			{
				n += snprintf (pBuffer + n, nSize - n, " %d",
					       (int) lrintf (GetChorusParameter (i) * 1000.0f));
			}
		}
		if (!m_pEQ->IsOff ())
		{
			n += snprintf (pBuffer + n, nSize - n, " eq");	// in thousandths
			for (unsigned i = 0; i < CEqualizer::ParameterUnknown && n < nSize; i++)
			{
				n += snprintf (pBuffer + n, nSize - n, " %d",
					       (int) lrintf (GetEQParameter (i) * 1000.0f));
			}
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
		  Micro (reverb_send_mixer->getMultiplier (nTG)),
		  Micro (reverb_send_mixer->getPanorama (nTG, 0)),
		  Micro (reverb_send_mixer->getPanorama (nTG, 1)));
}

void CMiniDexed::SetNoteLimits (unsigned nLow, unsigned nHigh, int nShift, unsigned nTG)
{
	assert (nTG < CConfig::AllToneGenerators);
	m_nNoteLimitLow[nTG] = nLow;
	m_nNoteLimitHigh[nTG] = nHigh;
	m_nNoteShift[nTG] = nShift;
}

// As LoadPerformanceParameters loads a performance's voice data (no trace).
// Inactive TGs have no Dexed: C++ dereferenced its unset pointer there.
void CMiniDexed::LoadVoice (const uint8_t *pVoice, unsigned nTG)
{
	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;
	assert (m_pTG[nTG]);

	uint8_t Voice[NUM_VOICE_PARAMETERS];
	memcpy (Voice, pVoice, sizeof Voice);
	m_pTG[nTG]->loadVoiceParameters (Voice);
	SetOPMask (0b111111, nTG);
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
		m_pTG[nTG]->setVoiceDataElement (nOffset + i, pData[i]);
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
	case CCurves::TargetReverbLevel:
		m_ReverbSpinLock.Acquire ();
		reverb->level (Clamp (fValue, 0.0f, 1.0f));
		m_ReverbSpinLock.Release ();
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
	case CCurves::TargetReverbLevel:
		SetParameter (ParameterReverbLevel, m_nReverbLevel);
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
	case CCurves::TargetReverbLevel:
		return bApplied ? reverb->get_level () : m_nReverbLevel / 99.0f;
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
		return powf (reverb_send_mixer->getMultiplier (nTG), 0.25f);
	default:		// not read back
		return NAN;
	}
}
