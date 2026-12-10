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
#include <circle/net/syslogdaemon.h>
#include <circle/net/ipaddress.h>
#include <circle/gpiopin.h>
#include <string.h>
#include <stdio.h>
#include <assert.h>
#include "arm_float_to_q23.h"
#include "arm_scale_zip_f32.h"

const char WLANFirmwarePath[] = "SD:firmware/";
const char WLANConfigFile[]   = "SD:wpa_supplicant.conf";
#define FTPUSERNAME "admin"
#define FTPPASSWORD "admin"

LOGMODULE ("minidexed");

CMiniDexed::CMiniDexed (CConfig *pConfig, CInterruptSystem *pInterrupt,
			CGPIOManager *pGPIOManager, CI2CMaster *pI2CMaster, CSPIMaster *pSPIMaster, FATFS *pFileSystem)
:
#ifdef ARM_ALLOW_MULTI_CORE
	CMultiCoreSupport (CMemorySystem::Get ()),
#endif
	m_pConfig (pConfig),
	nMasterVolume (1.0f),
	m_UI (this, pGPIOManager, pI2CMaster, pSPIMaster, pConfig),
	m_PerformanceConfig (pFileSystem),
	m_PCKeyboard (this, pConfig, &m_UI),
	m_SerialMIDI (this, pInterrupt, pConfig, &m_UI),
	m_bUseSerial (false),
	m_bQuadDAC8Chan (false),
	m_pSoundDevice (0),
	m_bChannelsSwapped (pConfig->GetChannelsSwapped ()),
#ifdef ARM_ALLOW_MULTI_CORE
//	m_nActiveTGsLog2 (0),
#endif
	m_GetChunkTimer ("GetChunk",
			 1000000U * pConfig->GetChunkSize ()/2 / pConfig->GetSampleRate ()),
	m_bProfileEnabled (m_pConfig->GetProfileEnabled ()),
	m_pNet(nullptr),
	m_pNetDevice(nullptr),
	m_WLAN(nullptr),
	m_WPASupplicant(nullptr),
	m_bNetworkReady(false),
	m_bNetworkInit(false),
	m_UDPMIDI(nullptr),
	m_pFTPDaemon (nullptr),
	m_pmDNSPublisher (nullptr),
	m_bLuaNetwork (false),
	m_nNetTestLink (-1),
	m_bSavePerformance (false),
	m_bSavePerformanceNewFile (false),
	m_bSetNewPerformance (false),
	m_bSetNewPerformanceBank (false),
	m_bSetFirstPerformance (false),
	m_bDeletePerformance (false),
	m_bLoadPerformanceBusy(false),
	m_bLoadPerformanceBankBusy(false)
{
	assert (m_pConfig);

	m_nPerfDevice = CLuaAPI::RegisterDevice ("perf");
		
	m_nToneGenerators = m_pConfig->GetToneGenerators();
	m_nPolyphony = m_pConfig->GetPolyphony();
	LOGNOTE("Tone Generators=%d, Polyphony=%d", m_nToneGenerators, m_nPolyphony);

	for (unsigned i = 0; i < CConfig::AllToneGenerators; i++)
	{
		m_nVoiceBankID[i] = 0;
		m_nVoiceBankIDMSB[i] = 0;
		m_nProgram[i] = 0;
		m_nVolume[i] = 100;
		m_nExpression[i] = 127;
		m_nPan[i] = 64;
		m_nMasterTune[i] = 0;
		m_nCutoff[i] = 99;
		m_nResonance[i] = 0;
		m_nMIDIChannel[i] = CMIDIDevice::Disabled;
		CMIDIDevice::SetPreviousChannel (i, CMIDIDevice::Disabled);
		m_nPitchBendRange[i] = 2;
		m_nPitchBendStep[i] = 0;
		m_nPortamentoMode[i] = 0;
		m_nPortamentoGlissando[i] = 0;
		m_nPortamentoTime[i] = 0;
		m_bMonoMode[i]=0; 
		m_nNoteLimitLow[i] = 0;
		m_nNoteLimitHigh[i] = 127;
		m_nNoteShift[i] = 0;
		
		m_nModulationWheelRange[i]=99;
		m_nModulationWheelTarget[i]=7;
		m_nFootControlRange[i]=99;
		m_nFootControlTarget[i]=0;	
		m_nBreathControlRange[i]=99;	
		m_nBreathControlTarget[i]=0;	
		m_nAftertouchRange[i]=99;	
		m_nAftertouchTarget[i]=0;
		
		m_nReverbSend[i] = 0;

		// Active the required number of active TGs
		if (i<m_nToneGenerators)
		{
			m_uchOPMask[i] = 0b111111;	// All operators on

			m_pTG[i] = new CDexedAdapter (m_nPolyphony, pConfig->GetSampleRate ());
			assert (m_pTG[i]);

			m_pTG[i]->setEngineType(pConfig->GetEngineType ());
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
		m_pMIDIKeyboard[i] = new CMIDIKeyboard (this, pConfig, &m_UI, i);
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
	// END setup reverb

	for (unsigned i = 0; i < ParameterUnknown; i++)
	{
		m_nParameter[i] = 0;
	}

	// With LuaSynth, main.lua sets the defaults (synth.boot)
	if (!pConfig->GetLuaSynth ())
	{
		ApplyGlobalDefaults ();
	}

	SetParameter (ParameterPerformanceBank, 0);
};

// The start-up values of the global parameters (lua/synth.lua has them as
// synth.defaults)
void CMiniDexed::ApplyGlobalDefaults (void)
{
	float masterVolNorm = (float)(m_pConfig->GetMasterVolume()) / 127.0f;
	setMasterVolume(masterVolNorm);

	SetParameter (ParameterReverbEnable, 1);
	SetParameter (ParameterReverbSize, 70);
	SetParameter (ParameterReverbHighDamp, 50);
	SetParameter (ParameterReverbLowDamp, 50);
	SetParameter (ParameterReverbLowPass, 30);
	SetParameter (ParameterReverbDiffusion, 65);
	SetParameter (ParameterReverbLevel, 99);

	SetParameter (ParameterCompressorEnable, 1);

	SetPerformanceSelectChannel(m_pConfig->GetPerformanceSelectChannel());
}

// The start-up state of a TG, before the start-up performance
void CMiniDexed::ApplyTGDefaults (unsigned i)
{
	assert (m_pTG[i]);

	SetVolume (100, i);
	SetExpression (127, i);
	ProgramChange (0, i);

	m_pTG[i]->setTranspose (24);

	m_pTG[i]->setPBController (2, 0);
	m_pTG[i]->setMWController (99, 1, 0); 

	m_pTG[i]->setFCController (99, 1, 0); 
	m_pTG[i]->setBCController (99, 1, 0);
	m_pTG[i]->setATController (99, 1, 0);
	
	tg_mixer->pan(i,mapfloat(m_nPan[i],0,127,0.0f,1.0f));
	tg_mixer->gain(i,1.0f);
	reverb_send_mixer->pan(i,mapfloat(m_nPan[i],0,127,0.0f,1.0f));
	reverb_send_mixer->gain(i,mapfloat(m_nReverbSend[i],0,99,0.0f,1.0f));
}

CMiniDexed::~CMiniDexed (void)
{
	delete m_WLAN;
	delete m_WPASupplicant;
	delete m_UDPMIDI;
	delete m_pFTPDaemon;
	delete m_pmDNSPublisher;
}

bool CMiniDexed::Initialize (void)
{
	LOGNOTE("CMiniDexed::Initialize called");
	assert (m_pConfig);
	assert (m_pSoundDevice);

	if (!m_UI.Initialize ())
	{
		return false;
	}

	// With LuaSynth, lua/synth.lua loads the voice banks
	m_bLuaStartup = m_pConfig->GetLuaSynth ();
	if (!m_bLuaStartup)
	{
		LoadVoiceBanks ();
	}

	if (m_SerialMIDI.Initialize ())
	{
		LOGNOTE ("Serial MIDI interface enabled");

		m_bUseSerial = true;
	}
	
	if (m_bLuaStartup)
	{
		// main.lua logs this
	}
	else if (m_pConfig->GetMIDIRXProgramChange())
	{
		int nPerfCh = GetParameter(ParameterPerformanceSelectChannel);
		if (nPerfCh == CMIDIDevice::Disabled) {
			LOGNOTE("Program Change: Enabled for Voices");
		} else if (nPerfCh == CMIDIDevice::OmniMode) {
			LOGNOTE("Program Change: Enabled for Performances (Omni)");
		} else {
			LOGNOTE("Program Change: Enabled for Performances (CH %d)", nPerfCh+1);
		}
	} else {
		LOGNOTE("Program Change: Disabled");
	}

	for (unsigned i = 0; i < m_nToneGenerators && !m_bLuaStartup; i++)
	{
		ApplyTGDefaults (i);
	}

	m_PerformanceConfig.Init(m_nToneGenerators);
	m_bStartupPerformanceOK = m_PerformanceConfig.Load ();
	if (!m_bLuaStartup)	// else main.lua applies it
	{
		ApplyStartupPerformance ();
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

	m_bLuaNetwork = m_pConfig->GetLuaSynth ();
	if (!m_bLuaNetwork)	// else lua/net.lua brings it up
	{
		InitNetwork();  // returns bool but we continue even if something goes wrong
		LOGNOTE("CMiniDexed::Initialize: InitNetwork() called");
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

	if (m_bSavePerformance)
	{
		DoSavePerformance ();

		m_bSavePerformance = false;
		pScheduler->Yield();
	}

	if (m_bSavePerformanceNewFile)
	{
		DoSavePerformanceNewFile ();
		m_bSavePerformanceNewFile = false;
		pScheduler->Yield();
	}
	
	if (m_bSetNewPerformanceBank && !m_bLoadPerformanceBusy && !m_bLoadPerformanceBankBusy)
	{
		DoSetNewPerformanceBank ();
		if (m_nSetNewPerformanceBankID == GetActualPerformanceBankID())
		{
			m_bSetNewPerformanceBank = false;
		}
		
		// If there is no pending SetNewPerformance already, then see if we need to find the first performance to load
		// NB: If called from the UI, then there will not be a SetNewPerformance, so load the first existing one.
		//     If called from MIDI, there will probably be a SetNewPerformance alongside the Bank select.
		if (!m_bSetNewPerformance && m_bSetFirstPerformance)
		{
			DoSetFirstPerformance();
		}
		pScheduler->Yield();
	}
	
	if (m_bSetNewPerformance && !m_bSetNewPerformanceBank && !m_bLoadPerformanceBusy && !m_bLoadPerformanceBankBusy)
	{
		DoSetNewPerformance ();
		if (m_nSetNewPerformanceID == GetActualPerformanceID())
		{
			m_bSetNewPerformance = false;
		}
		pScheduler->Yield();
	}
	
	if(m_bDeletePerformance)
	{
		DoDeletePerformance ();
		m_bDeletePerformance = false;
		pScheduler->Yield();
	}
		
	if (m_bProfileEnabled)
	{
		m_GetChunkTimer.Dump ();
		pScheduler->Yield();
	}
	if (m_pNet && !m_bLuaNetwork) {
		UpdateNetwork();
	}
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
				}
			}
		}
	}
}

#endif

CSysExFileLoader *CMiniDexed::GetSysExFileLoader (void)
{
	return &m_SysExFileLoader;
}

CPerformanceConfig *CMiniDexed::GetPerformanceConfig (void)
{
	return &m_PerformanceConfig;
}

void CMiniDexed::BankSelect (unsigned nBank, unsigned nTG)
{
	TRACE (TraceSynth, "bank tg=%u bank=%u", nTG, nBank);

	nBank=constrain((int)nBank,0,16383);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG
	
	if (GetSysExFileLoader ()->IsValidBank(nBank))
	{
		// Only change if we have the bank loaded
		m_nVoiceBankID[nTG] = nBank;

		m_UI.ParameterChanged ();
	}
}

void CMiniDexed::BankSelectPerformance (unsigned nBank)
{
	TRACE (TraceSynth, "bank_perf bank=%u", nBank);

	nBank=constrain((int)nBank,0,16383);

	if (GetPerformanceConfig ()->IsValidPerformanceBank(nBank))
	{
		// Only change if we have the bank loaded
		m_nVoiceBankIDPerformance = nBank;
		SetNewPerformanceBank (nBank);

		m_UI.ParameterChanged ();
	}
}

void CMiniDexed::BankSelectMSB (unsigned nBankMSB, unsigned nTG)
{
	TRACE (TraceSynth, "bank_msb tg=%u msb=%u", nTG, nBankMSB);

	nBankMSB=constrain((int)nBankMSB,0,127);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	// MIDI Spec 1.0 "BANK SELECT" states:
	//   "The transmitter must transmit the MSB and LSB as a pair,
	//   and the Program Change must be sent immediately after
	//   the Bank Select pair."
	//
	// So it isn't possible to validate the selected bank ID until
	// we receive both MSB and LSB so just store the MSB for now.
	m_nVoiceBankIDMSB[nTG] = nBankMSB;
}

void CMiniDexed::BankSelectMSBPerformance (unsigned nBankMSB)
{
	TRACE (TraceSynth, "bank_msb_perf msb=%u", nBankMSB);

	nBankMSB=constrain((int)nBankMSB,0,127);
	m_nVoiceBankIDMSBPerformance = nBankMSB;
}

void CMiniDexed::BankSelectLSB (unsigned nBankLSB, unsigned nTG)
{
	TRACE (TraceSynth, "bank_lsb tg=%u lsb=%u", nTG, nBankLSB);

	nBankLSB=constrain((int)nBankLSB,0,127);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	unsigned nBank = m_nVoiceBankID[nTG];
	unsigned nBankMSB = m_nVoiceBankIDMSB[nTG];
	nBank = (nBankMSB << 7) + nBankLSB;

	// Now should have both MSB and LSB so enable the BankSelect
	BankSelect(nBank, nTG);
}

void CMiniDexed::BankSelectLSBPerformance (unsigned nBankLSB)
{
	TRACE (TraceSynth, "bank_lsb_perf lsb=%u", nBankLSB);

	nBankLSB=constrain((int)nBankLSB,0,127);

	unsigned nBank = m_nVoiceBankIDPerformance;
	unsigned nBankMSB = m_nVoiceBankIDMSBPerformance;
	nBank = (nBankMSB << 7) + nBankLSB;

	// Now should have both MSB and LSB so enable the BankSelect
	BankSelectPerformance(nBank);
}

void CMiniDexed::ProgramChange (unsigned nProgram, unsigned nTG)
{
	TRACE (TraceSynth, "program tg=%u pgm=%u", nTG, nProgram);

	assert (m_pConfig);

	unsigned nBankOffset;
	bool bPCAcrossBanks = m_pConfig->GetExpandPCAcrossBanks();
	if (bPCAcrossBanks)
	{
		// Note: This doesn't actually change the bank in use
		//       but will allow PC messages of 0..127
		//       to select across four consecutive banks of voices.
		//
		//   So if the current bank = 5 then:
		//       PC  0-31  = Bank 5, Program 0-31
		//       PC 32-63  = Bank 6, Program 0-31
		//       PC 64-95  = Bank 7, Program 0-31
		//       PC 96-127 = Bank 8, Program 0-31
		nProgram=constrain((int)nProgram,0,127);
		nBankOffset = nProgram >> 5;
		nProgram = nProgram % 32;
	}
	else
	{
		nBankOffset = 0;
		nProgram=constrain((int)nProgram,0,31);
	}

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	m_nProgram[nTG] = nProgram;

	uint8_t Buffer[156];
	m_SysExFileLoader.GetVoice (m_nVoiceBankID[nTG]+nBankOffset, nProgram, Buffer);

	assert (m_pTG[nTG]);
	m_pTG[nTG]->loadVoiceParameters (Buffer);
	setOPMask(0b111111, nTG);

	if (m_pConfig->GetMIDIAutoVoiceDumpOnPC())
	{
		// Only do the voice dump back out over MIDI if we have a specific
		// MIDI channel configured for this TG
		if (m_nMIDIChannel[nTG] < CMIDIDevice::Channels)
		{
			m_SerialMIDI.SendSystemExclusiveVoice(nProgram, m_SerialMIDI.GetDeviceName(), 0, nTG);
		}
	}

	m_UI.ParameterChanged ();
}

void CMiniDexed::ProgramChangePerformance (unsigned nProgram)
{
	TRACE (TraceSynth, "program_perf pgm=%u", nProgram);

	if (ForwardPerformance (MD_PERF_PROGRAM, nProgram))
	{
		return;
	}

	if (m_nParameter[ParameterPerformanceSelectChannel] != CMIDIDevice::Disabled)
	{
		// Program Change messages change Performances.
		if (m_PerformanceConfig.IsValidPerformance(nProgram))
		{
			SetNewPerformance(nProgram);
		}
		m_UI.ParameterChanged ();
	}
}

void CMiniDexed::SetVolume (unsigned nVolume, unsigned nTG)
{
	TRACE (TraceSynth, "volume tg=%u v=%u", nTG, nVolume);

	nVolume=constrain((int)nVolume,0,127);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	m_nVolume[nTG] = nVolume;

	assert (m_pTG[nTG]);
	m_pTG[nTG]->setGain ((m_nVolume[nTG] * m_nExpression[nTG]) / (127.0f * 127.0f));

	m_UI.ParameterChanged ();
}

void CMiniDexed::SetExpression (unsigned nExpression, unsigned nTG)
{
	TRACE (TraceSynth, "expression tg=%u v=%u", nTG, nExpression);

	nExpression=constrain((int)nExpression,0,127);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	m_nExpression[nTG] = nExpression;

	assert (m_pTG[nTG]);
	m_pTG[nTG]->setGain ((m_nVolume[nTG] * m_nExpression[nTG]) / (127.0f * 127.0f));

	// Expression is a "live performance" parameter only set
	// via MIDI and not via the UI.
	//m_UI.ParameterChanged ();
}

void CMiniDexed::SetPan (unsigned nPan, unsigned nTG)
{
	TRACE (TraceSynth, "pan tg=%u v=%u", nTG, nPan);

	nPan=constrain((int)nPan,0,127);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	m_nPan[nTG] = nPan;
	
	tg_mixer->pan(nTG,mapfloat(nPan,0,127,0.0f,1.0f));
	reverb_send_mixer->pan(nTG,mapfloat(nPan,0,127,0.0f,1.0f));

	m_UI.ParameterChanged ();
}

void CMiniDexed::SetReverbSend (unsigned nReverbSend, unsigned nTG)
{
	TRACE (TraceSynth, "reverb_send tg=%u v=%u", nTG, nReverbSend);

	nReverbSend=constrain((int)nReverbSend,0,99);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	m_nReverbSend[nTG] = nReverbSend;

	reverb_send_mixer->gain(nTG,mapfloat(nReverbSend,0,99,0.0f,1.0f));
	
	m_UI.ParameterChanged ();
}

void CMiniDexed::SetMasterTune (int nMasterTune, unsigned nTG)
{
	TRACE (TraceSynth, "master_tune tg=%u v=%d", nTG, nMasterTune);

	nMasterTune=constrain((int)nMasterTune,-99,99);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	m_nMasterTune[nTG] = nMasterTune;

	assert (m_pTG[nTG]);
	m_pTG[nTG]->setMasterTune ((int8_t) nMasterTune);

	m_UI.ParameterChanged ();
}

void CMiniDexed::SetCutoff (int nCutoff, unsigned nTG)
{
	TRACE (TraceSynth, "cutoff tg=%u v=%d", nTG, nCutoff);

	nCutoff = constrain (nCutoff, 0, 99);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	m_nCutoff[nTG] = nCutoff;

	assert (m_pTG[nTG]);
	m_pTG[nTG]->setFilterCutoff (mapfloat (nCutoff, 0, 99, 0.0f, 1.0f));

	m_UI.ParameterChanged ();
}

void CMiniDexed::SetResonance (int nResonance, unsigned nTG)
{
	TRACE (TraceSynth, "resonance tg=%u v=%d", nTG, nResonance);

	nResonance = constrain (nResonance, 0, 99);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	m_nResonance[nTG] = nResonance;

	assert (m_pTG[nTG]);
	m_pTG[nTG]->setFilterResonance (mapfloat (nResonance, 0, 99, 0.0f, 1.0f));

	m_UI.ParameterChanged ();
}



void CMiniDexed::SetMIDIChannel (uint8_t uchChannel, unsigned nTG)
{
	TRACE (TraceSynth, "midi_channel tg=%u ch=%u", nTG, (unsigned) uchChannel);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	assert (uchChannel < CMIDIDevice::ChannelUnknown);

	// When changing to omni, remember the channel for Omni Off
	if (uchChannel == CMIDIDevice::OmniMode && m_nMIDIChannel[nTG] != CMIDIDevice::OmniMode)
	{
		CMIDIDevice::SetPreviousChannel (nTG, m_nMIDIChannel[nTG]);
	}

	m_nMIDIChannel[nTG] = uchChannel;

	for (unsigned i = 0; i < CConfig::MaxUSBMIDIDevices; i++)
	{
		assert (m_pMIDIKeyboard[i]);
		m_pMIDIKeyboard[i]->SetChannel (uchChannel, nTG);
	}

	m_PCKeyboard.SetChannel (uchChannel, nTG);

	// Also when serial MIDI is not in use: its device can still get
	// messages (injected by tests)
	m_SerialMIDI.SetChannel (uchChannel, nTG);
	if (m_UDPMIDI)
	{
		m_UDPMIDI->SetChannel (uchChannel, nTG);
	}

#ifdef ARM_ALLOW_MULTI_CORE
/* This doesn't appear to be used anywhere...
	unsigned nActiveTGs = 0;
	for (unsigned nTG = 0; nTG < CConfig::ToneGenerators; nTG++)
	{
		if (m_nMIDIChannel[nTG] != CMIDIDevice::Disabled)
		{
			nActiveTGs++;
		}
	}

	assert (nActiveTGs <= 8);
	static const unsigned Log2[] = {0, 0, 1, 2, 2, 3, 3, 3, 3};
		m_nActiveTGsLog2 = Log2[nActiveTGs];
*/
#endif

	m_UI.ParameterChanged ();
}

void CMiniDexed::keyup (int16_t pitch, unsigned nTG)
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

void CMiniDexed::keydown (int16_t pitch, uint8_t velocity, unsigned nTG)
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

void CMiniDexed::setSustain(bool sustain, unsigned nTG)
{
	TRACE (TraceSynth, "sustain tg=%u on=%d", nTG, (int) sustain);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	assert (m_pTG[nTG]);
	m_pTG[nTG]->setSustain (sustain);
}

void CMiniDexed::setSostenuto(bool sostenuto, unsigned nTG)
{
	TRACE (TraceSynth, "sostenuto tg=%u on=%d", nTG, (int) sostenuto);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	assert (m_pTG[nTG]);
	m_pTG[nTG]->setSostenuto (sostenuto);
}

void CMiniDexed::setHoldMode(bool holdmode, unsigned nTG)
{
	TRACE (TraceSynth, "hold tg=%u on=%d", nTG, (int) holdmode);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	assert (m_pTG[nTG]);
	m_pTG[nTG]->setHold (holdmode);
}

void CMiniDexed::panic(uint8_t value, unsigned nTG)
{
	TRACE (TraceSynth, "panic tg=%u v=%u", nTG, (unsigned) value);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	assert (m_pTG[nTG]);
	if (value == 0) {
		m_pTG[nTG]->panic ();
	}
}

void CMiniDexed::notesOff(uint8_t value, unsigned nTG)
{
	TRACE (TraceSynth, "notes_off tg=%u v=%u", nTG, (unsigned) value);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	assert (m_pTG[nTG]);
	if (value == 0) {
		m_pTG[nTG]->notesOff ();
	}
}

void CMiniDexed::setModWheel (uint8_t value, unsigned nTG)
{
	TRACE (TraceSynth, "modwheel tg=%u v=%u", nTG, (unsigned) value);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	assert (m_pTG[nTG]);
	m_pTG[nTG]->setModWheel (value);
}


void CMiniDexed::setFootController (uint8_t value, unsigned nTG)
{
	TRACE (TraceSynth, "foot tg=%u v=%u", nTG, (unsigned) value);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	assert (m_pTG[nTG]);
	m_pTG[nTG]->setFootController (value);
}

void CMiniDexed::setBreathController (uint8_t value, unsigned nTG)
{
	TRACE (TraceSynth, "breath tg=%u v=%u", nTG, (unsigned) value);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	assert (m_pTG[nTG]);
	m_pTG[nTG]->setBreathController (value);
}

void CMiniDexed::setAftertouch (uint8_t value, unsigned nTG)
{
	TRACE (TraceSynth, "aftertouch tg=%u v=%u", nTG, (unsigned) value);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	assert (m_pTG[nTG]);
	m_pTG[nTG]->setAftertouch (value);
}

void CMiniDexed::setPitchbend (int16_t value, unsigned nTG)
{
	TRACE (TraceSynth, "pitchbend tg=%u v=%d", nTG, (int) value);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	assert (m_pTG[nTG]);
	m_pTG[nTG]->setPitchbend (value);
}

void CMiniDexed::ControllersRefresh (unsigned nTG)
{
	TRACE (TraceSynth, "controllers_refresh tg=%u", nTG);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	assert (m_pTG[nTG]);
	m_pTG[nTG]->ControllersRefresh ();
}

void CMiniDexed::SetParameter (TParameter Parameter, int nValue)
{
	TRACE (TraceSynth, "global_set p=%d v=%d", (int) Parameter, nValue);

	assert (reverb);

	assert (Parameter < ParameterUnknown);
	m_nParameter[Parameter] = nValue;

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
		nValue=constrain((int)nValue,0,1);
		m_ReverbSpinLock.Acquire ();
		reverb->set_bypass (!nValue);
		m_ReverbSpinLock.Release ();
		break;

	case ParameterReverbSize:
		nValue=constrain((int)nValue,0,99);
		m_ReverbSpinLock.Acquire ();
		reverb->size (nValue / 99.0f);
		m_ReverbSpinLock.Release ();
		break;

	case ParameterReverbHighDamp:
		nValue=constrain((int)nValue,0,99);
		m_ReverbSpinLock.Acquire ();
		reverb->hidamp (nValue / 99.0f);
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
		m_ReverbSpinLock.Release ();
		break;

	case ParameterReverbDiffusion:
		nValue=constrain((int)nValue,0,99);
		m_ReverbSpinLock.Acquire ();
		reverb->diffusion (nValue / 99.0f);
		m_ReverbSpinLock.Release ();
		break;

	case ParameterReverbLevel:
		nValue=constrain((int)nValue,0,99);
		m_ReverbSpinLock.Acquire ();
		reverb->level (nValue / 99.0f);
		m_ReverbSpinLock.Release ();
		break;

	case ParameterPerformanceSelectChannel:
		// Nothing more to do
		break;

	case ParameterPerformanceBank:
		BankSelectPerformance(nValue);
		break;

	default:
		assert (0);
		break;
	}
}

int CMiniDexed::GetParameter (TParameter Parameter)
{
	assert (Parameter < ParameterUnknown);
	return m_nParameter[Parameter];
}

void CMiniDexed::SetTGParameter (TTGParameter Parameter, int nValue, unsigned nTG)
{
	TRACE (TraceSynth, "tg_set tg=%u p=%d v=%d", nTG, (int) Parameter, nValue);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	switch (Parameter)
	{
	case TGParameterVoiceBank:	BankSelect (nValue, nTG);	break;
	case TGParameterVoiceBankMSB:	BankSelectMSB (nValue, nTG);	break;
	case TGParameterVoiceBankLSB:	BankSelectLSB (nValue, nTG);	break;
	case TGParameterProgram:	ProgramChange (nValue, nTG);	break;
	case TGParameterVolume:		SetVolume (nValue, nTG);	break;
	case TGParameterPan:		SetPan (nValue, nTG);		break;
	case TGParameterMasterTune:	SetMasterTune (nValue, nTG);	break;
	case TGParameterCutoff:		SetCutoff (nValue, nTG);	break;
	case TGParameterResonance:	SetResonance (nValue, nTG);	break;
	case TGParameterPitchBendRange:	setPitchbendRange (nValue, nTG);	break;
	case TGParameterPitchBendStep:	setPitchbendStep (nValue, nTG);	break;
	case TGParameterPortamentoMode:		setPortamentoMode (nValue, nTG);	break;
	case TGParameterPortamentoGlissando:	setPortamentoGlissando (nValue, nTG);	break;
	case TGParameterPortamentoTime:		setPortamentoTime (nValue, nTG);	break;
	case TGParameterMonoMode:		setMonoMode (nValue , nTG);	break; 
	
	case TGParameterMWRange:					setModController(0, 0, nValue, nTG); break;
	case TGParameterMWPitch:					setModController(0, 1, nValue, nTG); break;
	case TGParameterMWAmplitude:				setModController(0, 2, nValue, nTG); break;
	case TGParameterMWEGBias:					setModController(0, 3, nValue, nTG); break;
	
	case TGParameterFCRange:					setModController(1, 0, nValue, nTG); break;
	case TGParameterFCPitch:					setModController(1, 1, nValue, nTG); break;
	case TGParameterFCAmplitude:				setModController(1, 2, nValue, nTG); break;
	case TGParameterFCEGBias:					setModController(1, 3, nValue, nTG); break;
	
	case TGParameterBCRange:					setModController(2, 0, nValue, nTG); break;
	case TGParameterBCPitch:					setModController(2, 1, nValue, nTG); break;
	case TGParameterBCAmplitude:				setModController(2, 2, nValue, nTG); break;
	case TGParameterBCEGBias:					setModController(2, 3, nValue, nTG); break;
	
	case TGParameterATRange:					setModController(3, 0, nValue, nTG); break;
	case TGParameterATPitch:					setModController(3, 1, nValue, nTG); break;
	case TGParameterATAmplitude:				setModController(3, 2, nValue, nTG); break;
	case TGParameterATEGBias:					setModController(3, 3, nValue, nTG); break;
	
	
	case TGParameterMIDIChannel:
		assert (0 <= nValue && nValue <= 255);
		SetMIDIChannel ((uint8_t) nValue, nTG);
		break;

	case TGParameterReverbSend:	SetReverbSend (nValue, nTG);	break;

	default:
		assert (0);
		break;
	}
}

int CMiniDexed::GetTGParameter (TTGParameter Parameter, unsigned nTG)
{
	assert (nTG < CConfig::AllToneGenerators);

	switch (Parameter)
	{
	case TGParameterVoiceBank:	return m_nVoiceBankID[nTG];
	case TGParameterVoiceBankMSB:	return m_nVoiceBankID[nTG] >> 7;
	case TGParameterVoiceBankLSB:	return m_nVoiceBankID[nTG] & 0x7F;
	case TGParameterProgram:	return m_nProgram[nTG];
	case TGParameterVolume:		return m_nVolume[nTG];
	case TGParameterPan:		return m_nPan[nTG];
	case TGParameterMasterTune:	return m_nMasterTune[nTG];
	case TGParameterCutoff:		return m_nCutoff[nTG];
	case TGParameterResonance:	return m_nResonance[nTG];
	case TGParameterMIDIChannel:	return m_nMIDIChannel[nTG];
	case TGParameterReverbSend:	return m_nReverbSend[nTG];
	case TGParameterPitchBendRange:	return m_nPitchBendRange[nTG];
	case TGParameterPitchBendStep:	return m_nPitchBendStep[nTG];
	case TGParameterPortamentoMode:		return m_nPortamentoMode[nTG];
	case TGParameterPortamentoGlissando:	return m_nPortamentoGlissando[nTG];
	case TGParameterPortamentoTime:		return m_nPortamentoTime[nTG];
	case TGParameterMonoMode:		return m_bMonoMode[nTG] ? 1 : 0; 
	
	case TGParameterMWRange:					return getModController(0, 0, nTG);
	case TGParameterMWPitch:					return getModController(0, 1, nTG);
	case TGParameterMWAmplitude:				return getModController(0, 2, nTG); 
	case TGParameterMWEGBias:					return getModController(0, 3, nTG); 
	
	case TGParameterFCRange:					return getModController(1, 0,  nTG); 
	case TGParameterFCPitch:					return getModController(1, 1,  nTG); 
	case TGParameterFCAmplitude:				return getModController(1, 2,  nTG); 
	case TGParameterFCEGBias:					return getModController(1, 3,  nTG); 
	
	case TGParameterBCRange:					return getModController(2, 0,  nTG); 
	case TGParameterBCPitch:					return getModController(2, 1,  nTG); 
	case TGParameterBCAmplitude:				return getModController(2, 2,  nTG); 
	case TGParameterBCEGBias:					return getModController(2, 3,  nTG); 
	
	case TGParameterATRange:					return getModController(3, 0,  nTG); 
	case TGParameterATPitch:					return getModController(3, 1,  nTG); 
	case TGParameterATAmplitude:				return getModController(3, 2,  nTG); 
	case TGParameterATEGBias:					return getModController(3, 3,  nTG); 
	
	
	default:
		assert (0);
		return 0;
	}
}

void CMiniDexed::SetVoiceParameter (uint8_t uchOffset, uint8_t uchValue, unsigned nOP, unsigned nTG)
{
	TRACE (TraceSynth, "voice_set tg=%u op=%u offset=%u v=%u", nTG, nOP, (unsigned) uchOffset, (unsigned) uchValue);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	assert (m_pTG[nTG]);
	assert (nOP <= 6);

	if (nOP < 6)
	{
		nOP = 5 - nOP;		// OPs are in reverse order

		if (uchOffset == DEXED_OP_ENABLE)
		{
			if (uchValue)
			{
				setOPMask(m_uchOPMask[nTG] | 1 << nOP, nTG);
			}
			else
			{
				setOPMask(m_uchOPMask[nTG] & ~(1 << nOP), nTG);
			}


			return;
		}		
	}

	uchOffset += nOP * 21;
	assert (uchOffset < 156);

	m_pTG[nTG]->setVoiceDataElement (uchOffset, uchValue);
}

uint8_t CMiniDexed::GetVoiceParameter (uint8_t uchOffset, unsigned nOP, unsigned nTG)
{
	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return 0;  // Not an active TG

	assert (m_pTG[nTG]);
	assert (nOP <= 6);

	if (nOP < 6)
	{
		nOP = 5 - nOP;		// OPs are in reverse order

		if (uchOffset == DEXED_OP_ENABLE)
		{
			return !!(m_uchOPMask[nTG] & (1 << nOP));
		}
	}

	uchOffset += nOP * 21;
	assert (uchOffset < 156);

	return m_pTG[nTG]->getVoiceDataElement (uchOffset);
}

std::string CMiniDexed::GetVoiceName (unsigned nTG)
{
	char VoiceName[11];
	memset (VoiceName, 0, sizeof VoiceName);
	VoiceName[0] = 32; // space
	assert (nTG < CConfig::AllToneGenerators);

	if (nTG < m_nToneGenerators)
	{
		assert (m_pTG[nTG]);
		m_pTG[nTG]->getName (VoiceName);
	}
	std::string Result (VoiceName);
	return Result;
}

#ifndef ARM_ALLOW_MULTI_CORE

void CMiniDexed::ProcessSound (void)
{
	assert (m_pSoundDevice);

	unsigned nFrames = m_nQueueSizeFrames - m_pSoundDevice->GetQueueFramesAvail ();
	if (nFrames >= m_nQueueSizeFrames/2)
	{
		if (m_bProfileEnabled)
		{
			m_GetChunkTimer.Start ();
		}

		float32_t SampleBuffer[nFrames];
		m_pTG[0]->getSamples (SampleBuffer, nFrames);

		float32_t fMasterVolume = nMasterVolume.load (std::memory_order_relaxed);
		for (unsigned i = 0; i < nFrames; i++)
		{
			SampleBuffer[i] *= fMasterVolume;
		}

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

		if (m_bProfileEnabled)
		{
			m_GetChunkTimer.Stop ();
		}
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

		if (m_bProfileEnabled)
		{
			m_GetChunkTimer.Start ();
		}

		m_nFramesToProcess = nFrames;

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

		float32_t fMasterVolume = nMasterVolume.load (std::memory_order_relaxed);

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
					tmp_float[(i*Channels)+tg]=m_OutputLevel[tg][i] * fMasterVolume;
				}
			}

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

			// BEGIN adding reverb
			if (m_nParameter[ParameterReverbEnable])
			{
				float32_t ReverbBuffer[2][nFrames];

				float32_t *ReverbSendBuffer[2];
				reverb_send_mixer->getBuffers(ReverbSendBuffer);

				reverb_send_mixer->zeroFill();

				for (uint8_t i = 0; i < m_nToneGenerators; i++)
				{
					reverb_send_mixer->doAddMix(i,m_OutputLevel[i]);
				}

				m_ReverbSpinLock.Acquire ();

				reverb->doReverb(ReverbSendBuffer[indexL],ReverbSendBuffer[indexR],ReverbBuffer[indexL], ReverbBuffer[indexR],nFrames);

				// scale down and add left reverb buffer by reverb level 
				arm_scale_f32(ReverbBuffer[indexL], reverb->get_level(), ReverbBuffer[indexL], nFrames);
				arm_add_f32(SampleBuffer[indexL], ReverbBuffer[indexL], SampleBuffer[indexL], nFrames);
				// scale down and add right reverb buffer by reverb level 
				arm_scale_f32(ReverbBuffer[indexR], reverb->get_level(), ReverbBuffer[indexR], nFrames);
				arm_add_f32(SampleBuffer[indexR], ReverbBuffer[indexR], SampleBuffer[indexR], nFrames);

				m_ReverbSpinLock.Release ();
			}
			// END adding reverb

			// swap stereo channels if needed prior to writing back out
			if (m_bChannelsSwapped)
			{
				indexL=1;
				indexR=0;
			}

			// Convert dual float array (left, right) to single int16 array (left/right)
			arm_scale_zip_f32(SampleBuffer[indexL], SampleBuffer[indexR], fMasterVolume, tmp_float, nFrames);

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

		if (m_bProfileEnabled)
		{
			m_GetChunkTimer.Stop ();
		}
	}
}

#endif

unsigned CMiniDexed::GetPerformanceSelectChannel (void)
{
	// Stores and returns Select Channel using MIDI Device Channel definitions
	return (unsigned) GetParameter (ParameterPerformanceSelectChannel);
}

void CMiniDexed::SetPerformanceSelectChannel (unsigned uCh)
{
	TRACE (TraceSynth, "perf_channel ch=%u", uCh);

	// Turns a configuration setting to MIDI Device Channel definitions
	// Mirrors the logic in Performance Config for handling MIDI channel configuration
	if (uCh == 0)
	{
		SetParameter (ParameterPerformanceSelectChannel, CMIDIDevice::Disabled);
	}
	else if (uCh < CMIDIDevice::Channels)
	{
		SetParameter (ParameterPerformanceSelectChannel, uCh - 1);
	}
	else
	{
		SetParameter (ParameterPerformanceSelectChannel, CMIDIDevice::OmniMode);
	}
}

bool CMiniDexed::SavePerformance (bool bSaveAsDeault)
{
	if (m_PerformanceConfig.GetInternalFolderOk())
	{
		m_bSavePerformance = true;
		m_bSaveAsDeault=bSaveAsDeault;

		return true;
	}
	else
	{
		return false;
	}
}

bool CMiniDexed::DoSavePerformance (void)
{
	for (unsigned nTG = 0; nTG < CConfig::AllToneGenerators; nTG++)
	{
		m_PerformanceConfig.SetBankNumber (m_nVoiceBankID[nTG], nTG);
		m_PerformanceConfig.SetVoiceNumber (m_nProgram[nTG], nTG);
		m_PerformanceConfig.SetMIDIChannel (m_nMIDIChannel[nTG], nTG);
		m_PerformanceConfig.SetVolume (m_nVolume[nTG], nTG);
		m_PerformanceConfig.SetPan (m_nPan[nTG], nTG);
		m_PerformanceConfig.SetDetune (m_nMasterTune[nTG], nTG);
		m_PerformanceConfig.SetCutoff (m_nCutoff[nTG], nTG);
		m_PerformanceConfig.SetResonance (m_nResonance[nTG], nTG);
		m_PerformanceConfig.SetPitchBendRange (m_nPitchBendRange[nTG], nTG);
		m_PerformanceConfig.SetPitchBendStep	(m_nPitchBendStep[nTG], nTG);
		m_PerformanceConfig.SetPortamentoMode (m_nPortamentoMode[nTG], nTG);
		m_PerformanceConfig.SetPortamentoGlissando (m_nPortamentoGlissando[nTG], nTG);
		m_PerformanceConfig.SetPortamentoTime (m_nPortamentoTime[nTG], nTG);

		m_PerformanceConfig.SetNoteLimitLow (m_nNoteLimitLow[nTG], nTG);
		m_PerformanceConfig.SetNoteLimitHigh (m_nNoteLimitHigh[nTG], nTG);
		m_PerformanceConfig.SetNoteShift (m_nNoteShift[nTG], nTG);
		if (nTG < m_pConfig->GetToneGenerators())
		{
			m_pTG[nTG]->getVoiceData(m_nRawVoiceData);
		} else {
			// Not an active TG so provide default voice by asking for an invalid voice ID.
			m_SysExFileLoader.GetVoice(CSysExFileLoader::MaxVoiceBankID, CSysExFileLoader::VoicesPerBank+1, m_nRawVoiceData);
		}
		m_PerformanceConfig.SetVoiceDataToTxt (m_nRawVoiceData, nTG); 
		m_PerformanceConfig.SetMonoMode (m_bMonoMode[nTG], nTG); 
				
		m_PerformanceConfig.SetModulationWheelRange (m_nModulationWheelRange[nTG], nTG);
		m_PerformanceConfig.SetModulationWheelTarget (m_nModulationWheelTarget[nTG], nTG);
		m_PerformanceConfig.SetFootControlRange (m_nFootControlRange[nTG], nTG);
		m_PerformanceConfig.SetFootControlTarget (m_nFootControlTarget[nTG], nTG);
		m_PerformanceConfig.SetBreathControlRange (m_nBreathControlRange[nTG], nTG);
		m_PerformanceConfig.SetBreathControlTarget (m_nBreathControlTarget[nTG], nTG);
		m_PerformanceConfig.SetAftertouchRange (m_nAftertouchRange[nTG], nTG);
		m_PerformanceConfig.SetAftertouchTarget (m_nAftertouchTarget[nTG], nTG);
		
		m_PerformanceConfig.SetReverbSend (m_nReverbSend[nTG], nTG);
	}

	m_PerformanceConfig.SetCompressorEnable (!!m_nParameter[ParameterCompressorEnable]);
	m_PerformanceConfig.SetReverbEnable (!!m_nParameter[ParameterReverbEnable]);
	m_PerformanceConfig.SetReverbSize (m_nParameter[ParameterReverbSize]);
	m_PerformanceConfig.SetReverbHighDamp (m_nParameter[ParameterReverbHighDamp]);
	m_PerformanceConfig.SetReverbLowDamp (m_nParameter[ParameterReverbLowDamp]);
	m_PerformanceConfig.SetReverbLowPass (m_nParameter[ParameterReverbLowPass]);
	m_PerformanceConfig.SetReverbDiffusion (m_nParameter[ParameterReverbDiffusion]);
	m_PerformanceConfig.SetReverbLevel (m_nParameter[ParameterReverbLevel]);

	if(m_bSaveAsDeault)
	{
		m_PerformanceConfig.SetNewPerformanceBank(0);
		m_PerformanceConfig.SetNewPerformance(0);
		
	}
	return m_PerformanceConfig.Save ();
}

void CMiniDexed::setMonoMode(uint8_t mono, uint8_t nTG)
{
	TRACE (TraceSynth, "mono tg=%u v=%u", (unsigned) nTG, (unsigned) mono);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	assert (m_pTG[nTG]);
	m_bMonoMode[nTG]= mono != 0; 
	m_pTG[nTG]->setMonoMode(constrain(mono, 0, 1));
	m_pTG[nTG]->doRefreshVoice();
	m_UI.ParameterChanged ();
}

void CMiniDexed::setPitchbendRange(uint8_t range, uint8_t nTG)
{
	TRACE (TraceSynth, "pb_range tg=%u v=%u", (unsigned) nTG, (unsigned) range);

	range = constrain (range, 0, 12);
	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	assert (m_pTG[nTG]);
	m_nPitchBendRange[nTG] = range;
	
	m_pTG[nTG]->setPitchbendRange(range);
	m_pTG[nTG]->ControllersRefresh();
	m_UI.ParameterChanged ();
}

void CMiniDexed::setPitchbendStep(uint8_t step, uint8_t nTG)
{
	TRACE (TraceSynth, "pb_step tg=%u v=%u", (unsigned) nTG, (unsigned) step);

	step= constrain (step, 0, 12);
	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	assert (m_pTG[nTG]);
	m_nPitchBendStep[nTG] = step;
	
	m_pTG[nTG]->setPitchbendStep(step);
	m_pTG[nTG]->ControllersRefresh();
	m_UI.ParameterChanged ();
}

void CMiniDexed::setPortamentoMode(uint8_t mode, uint8_t nTG)
{
	TRACE (TraceSynth, "porta_mode tg=%u v=%u", (unsigned) nTG, (unsigned) mode);

	mode= constrain (mode, 0, 1);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	assert (m_pTG[nTG]);
	m_nPortamentoMode[nTG] = mode;
	
	m_pTG[nTG]->setPortamentoMode(mode);
	m_pTG[nTG]->ControllersRefresh();
	m_UI.ParameterChanged ();
}

void CMiniDexed::setPortamentoGlissando(uint8_t glissando, uint8_t nTG)
{
	TRACE (TraceSynth, "porta_gliss tg=%u v=%u", (unsigned) nTG, (unsigned) glissando);

	glissando = constrain (glissando, 0, 1);
	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	assert (m_pTG[nTG]);
	m_nPortamentoGlissando[nTG] = glissando;
	
	m_pTG[nTG]->setPortamentoGlissando(glissando);
	m_pTG[nTG]->ControllersRefresh();
	m_UI.ParameterChanged ();
}

void CMiniDexed::setPortamentoTime(uint8_t time, uint8_t nTG)
{
	TRACE (TraceSynth, "porta_time tg=%u v=%u", (unsigned) nTG, (unsigned) time);

	time = constrain (time, 0, 99);
	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	assert (m_pTG[nTG]);
	m_nPortamentoTime[nTG] = time;
	
	m_pTG[nTG]->setPortamentoTime(time);
	m_pTG[nTG]->ControllersRefresh();
	m_UI.ParameterChanged ();
}

void CMiniDexed::setModWheelRange(uint8_t range, uint8_t nTG)
{
	TRACE (TraceSynth, "mw_range tg=%u v=%u", (unsigned) nTG, (unsigned) range);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	assert (m_pTG[nTG]);

	m_nModulationWheelRange[nTG] = range;
	m_pTG[nTG]->setMWController(range, m_pTG[nTG]->getModWheelTarget(), 0);
//	m_pTG[nTG]->setModWheelRange(constrain(range, 0, 99));  replaces with the above due to wrong constrain on dexed_synth module. 

	m_pTG[nTG]->ControllersRefresh();
	m_UI.ParameterChanged ();
}

void CMiniDexed::setModWheelTarget(uint8_t target, uint8_t nTG)
{
	TRACE (TraceSynth, "mw_target tg=%u v=%u", (unsigned) nTG, (unsigned) target);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	assert (m_pTG[nTG]);

	m_nModulationWheelTarget[nTG] = target;

	m_pTG[nTG]->setModWheelTarget(constrain(target, 0, 7));
	m_pTG[nTG]->ControllersRefresh();
	m_UI.ParameterChanged ();
}

void CMiniDexed::setFootControllerRange(uint8_t range, uint8_t nTG)
{
	TRACE (TraceSynth, "fc_range tg=%u v=%u", (unsigned) nTG, (unsigned) range);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	assert (m_pTG[nTG]);

	m_nFootControlRange[nTG]=range;
	m_pTG[nTG]->setFCController(range, m_pTG[nTG]->getFootControllerTarget(), 0);
//	m_pTG[nTG]->setFootControllerRange(constrain(range, 0, 99));  replaces with the above due to wrong constrain on dexed_synth module. 

	m_pTG[nTG]->ControllersRefresh();
	m_UI.ParameterChanged ();
}

void CMiniDexed::setFootControllerTarget(uint8_t target, uint8_t nTG)
{
	TRACE (TraceSynth, "fc_target tg=%u v=%u", (unsigned) nTG, (unsigned) target);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	assert (m_pTG[nTG]);

	m_nFootControlTarget[nTG] = target;

	m_pTG[nTG]->setFootControllerTarget(constrain(target, 0, 7));
	m_pTG[nTG]->ControllersRefresh();
	m_UI.ParameterChanged ();
}

void CMiniDexed::setBreathControllerRange(uint8_t range, uint8_t nTG)
{
	TRACE (TraceSynth, "bc_range tg=%u v=%u", (unsigned) nTG, (unsigned) range);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	assert (m_pTG[nTG]);

	m_nBreathControlRange[nTG]=range;
	m_pTG[nTG]->setBCController(range, m_pTG[nTG]->getBreathControllerTarget(), 0);
	//m_pTG[nTG]->setBreathControllerRange(constrain(range, 0, 99));

	m_pTG[nTG]->ControllersRefresh();
	m_UI.ParameterChanged ();
}

void CMiniDexed::setBreathControllerTarget(uint8_t target, uint8_t nTG)
{
	TRACE (TraceSynth, "bc_target tg=%u v=%u", (unsigned) nTG, (unsigned) target);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	assert (m_pTG[nTG]);

	m_nBreathControlTarget[nTG] = target;

	m_pTG[nTG]->setBreathControllerTarget(constrain(target, 0, 7));
	m_pTG[nTG]->ControllersRefresh();
	m_UI.ParameterChanged ();
}

void CMiniDexed::setAftertouchRange(uint8_t range, uint8_t nTG)
{
	TRACE (TraceSynth, "at_range tg=%u v=%u", (unsigned) nTG, (unsigned) range);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	assert (m_pTG[nTG]);

	m_nAftertouchRange[nTG]=range;
	m_pTG[nTG]->setATController(range, m_pTG[nTG]->getAftertouchTarget(), 0);
//	m_pTG[nTG]->setAftertouchRange(constrain(range, 0, 99));

	m_pTG[nTG]->ControllersRefresh();
	m_UI.ParameterChanged ();
}

void CMiniDexed::setAftertouchTarget(uint8_t target, uint8_t nTG)
{
	TRACE (TraceSynth, "at_target tg=%u v=%u", (unsigned) nTG, (unsigned) target);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	assert (m_pTG[nTG]);

	m_nAftertouchTarget[nTG] = target;

	m_pTG[nTG]->setAftertouchTarget(constrain(target, 0, 7));
	m_pTG[nTG]->ControllersRefresh();
	m_UI.ParameterChanged ();
}

void CMiniDexed::loadVoiceParameters(const uint8_t* data, uint8_t nTG)
{
	TRACE (TraceSynth, "voice_load tg=%u name=%.10s", (unsigned) nTG, (const char *) data + 145);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	assert (m_pTG[nTG]);

	uint8_t voice[161];

	memcpy(voice, data, sizeof(uint8_t)*161);

	// fix voice name
	for (uint8_t i = 0; i < 10; i++)
	{
		if (voice[151 + i] > 126) // filter characters
			voice[151 + i] = 32;
	}

	m_pTG[nTG]->loadVoiceParameters(&voice[6]);
	m_pTG[nTG]->doRefreshVoice();
	setOPMask(0b111111, nTG);

	m_UI.ParameterChanged ();
}

void CMiniDexed::setVoiceDataElement(uint8_t data, uint8_t number, uint8_t nTG)
{
	TRACE (TraceSynth, "voice_data tg=%u n=%u v=%u", (unsigned) nTG, (unsigned) number, (unsigned) data);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	assert (m_pTG[nTG]);

	m_pTG[nTG]->setVoiceDataElement(constrain(data, 0, 155),constrain(number, 0, 99));
	m_UI.ParameterChanged ();
}

int16_t CMiniDexed::checkSystemExclusive(const uint8_t* pMessage,const  uint16_t nLength, uint8_t nTG)
{
	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return 0;  // Not an active TG

	assert (m_pTG[nTG]);

	return(m_pTG[nTG]->checkSystemExclusive(pMessage, nLength));
}

void CMiniDexed::getSysExVoiceDump(uint8_t* dest, uint8_t nTG)
{
	uint8_t checksum = 0;
	uint8_t data[155];

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG < m_nToneGenerators)
	{
		assert (m_pTG[nTG]);
		m_pTG[nTG]->getVoiceData(data);
	}
	else
	{
		// Not an active TG so grab a default voice
		m_SysExFileLoader.GetVoice(CSysExFileLoader::MaxVoiceBankID, CSysExFileLoader::VoicesPerBank+1, data);
	}

	dest[0] = 0xF0; // SysEx start
	dest[1] = 0x43; // ID=Yamaha
	dest[2] = 0x00 | m_nMIDIChannel[nTG]; // 0x0c Sub-status 0 and MIDI channel
	dest[3] = 0x00; // Format number (0=1 voice)
	dest[4] = 0x01; // Byte count MSB
	dest[5] = 0x1B; // Byte count LSB
	for (uint8_t n = 0; n < 155; n++)
	{
		checksum -= data[n];
		dest[6 + n] = data[n];
	}
	dest[161] = checksum & 0x7f; // Checksum
	dest[162] = 0xF7; // SysEx end
}

void CMiniDexed::setOPMask(uint8_t uchOPMask, uint8_t nTG)
{
	TRACE (TraceSynth, "op_mask tg=%u mask=%u", (unsigned) nTG, (unsigned) uchOPMask);

	m_uchOPMask[nTG] = uchOPMask;
	m_pTG[nTG]->setOPAll (m_uchOPMask[nTG]);
}

void CMiniDexed::setMasterVolume(float32_t vol)
{
	TRACE (TraceSynth, "master_volume v=%d", (int) (vol * 1000000.0f + 0.5f));

    if (vol < 0.0)
        vol = 0.0;
    else if (vol > 1.0)
        vol = 1.0;

    // Apply logarithmic scaling to match perceived loudness
    vol = powf(vol, 2.0f);

    nMasterVolume.store (vol, std::memory_order_relaxed);
}

void CMiniDexed::ChangeMasterVolume (int nDelta)
{
	TRACE (TraceSynth, "master_volume_change d=%d", nDelta);

    // Atomic read-modify-write so a UI step cannot drop a concurrent
    // CC 7 or SysEx master-volume update.
    float32_t fOld = nMasterVolume.load (std::memory_order_relaxed);
    for (;;)
    {
        int nOld = (int)(fOld >= 1.0f ? 127 : (fOld <= 0.0f ? 0 : sqrtf (fOld) * 127.0f));
        int nNew = constrain (nOld + nDelta, 0, 127);
        float32_t fNew = powf ((float32_t) nNew / 127.0f, 2.0f);

        if (nMasterVolume.compare_exchange_weak (fOld, fNew, std::memory_order_relaxed))
        {
            break;
        }
    }
}

std::string CMiniDexed::GetPerformanceFileName(unsigned nID)
{
	return m_PerformanceConfig.GetPerformanceFileName(nID);
}

std::string CMiniDexed::GetPerformanceName(unsigned nID)
{
	return m_PerformanceConfig.GetPerformanceName(nID);
}

unsigned CMiniDexed::GetLastPerformance()
{
	return m_PerformanceConfig.GetLastPerformance();
}

unsigned CMiniDexed::GetPerformanceBank()
{
	return m_PerformanceConfig.GetPerformanceBank();
}

unsigned CMiniDexed::GetLastPerformanceBank()
{
	return m_PerformanceConfig.GetLastPerformanceBank();
}

unsigned CMiniDexed::GetActualPerformanceID()
{
	return m_PerformanceConfig.GetActualPerformanceID();
}

void CMiniDexed::SetActualPerformanceID(unsigned nID)
{
	m_PerformanceConfig.SetActualPerformanceID(nID);
}

unsigned CMiniDexed::GetActualPerformanceBankID()
{
	return m_PerformanceConfig.GetActualPerformanceBankID();
}

void CMiniDexed::SetActualPerformanceBankID(unsigned nBankID)
{
	m_PerformanceConfig.SetActualPerformanceBankID(nBankID);
}

bool CMiniDexed::SetNewPerformance(unsigned nID)
{
	TRACE (TraceSynth, "perf_set id=%u", nID);

	if (ForwardPerformance (MD_PERF_SELECT, nID))
	{
		return true;
	}

	m_bSetNewPerformance = true;
	m_nSetNewPerformanceID = nID;

	return true;
}

bool CMiniDexed::SetNewPerformanceBank(unsigned nBankID)
{
	TRACE (TraceSynth, "perf_bank_set id=%u", nBankID);

	if (ForwardPerformance (MD_PERF_BANK, nBankID))
	{
		return true;
	}

	m_bSetNewPerformanceBank = true;
	m_nSetNewPerformanceBankID = nBankID;

	return true;
}

void CMiniDexed::SetFirstPerformance(void)
{
	m_bSetFirstPerformance = true;
	return;
}

bool CMiniDexed::DoSetNewPerformance (void)
{
	m_bLoadPerformanceBusy = true;
	
	unsigned nID = m_nSetNewPerformanceID;
	m_PerformanceConfig.SetNewPerformance(nID);
	
	if (m_PerformanceConfig.Load ())
	{
		LoadPerformanceParameters();
		m_bLoadPerformanceBusy = false;
		return true;
	}
	else
	{
		SetMIDIChannel (CMIDIDevice::OmniMode, 0);
		m_bLoadPerformanceBusy = false;
		return false;
	}
}

bool CMiniDexed::DoSetNewPerformanceBank (void)
{
	m_bLoadPerformanceBankBusy = true;
	
	unsigned nBankID = m_nSetNewPerformanceBankID;
	m_PerformanceConfig.SetNewPerformanceBank(nBankID);
	
	m_bLoadPerformanceBankBusy = false;
	return true;
}

void CMiniDexed::DoSetFirstPerformance(void)
{
	unsigned nID = m_PerformanceConfig.FindFirstPerformance();
	SetNewPerformance(nID);
	m_bSetFirstPerformance = false;
	return;
}

bool CMiniDexed::SavePerformanceNewFile ()
{
	m_bSavePerformanceNewFile = m_PerformanceConfig.GetInternalFolderOk() && m_PerformanceConfig.CheckFreePerformanceSlot();
	return m_bSavePerformanceNewFile;
}

bool CMiniDexed::DoSavePerformanceNewFile (void)
{
	if (m_PerformanceConfig.CreateNewPerformanceFile())
	{
		if(SavePerformance(false))
		{
			return true;
		}
		else
		{
			return false;
		}
	}
	else
	{
		return false;
	}
	
}


void CMiniDexed::LoadPerformanceParameters(void)
{
	for (unsigned nTG = 0; nTG < CConfig::AllToneGenerators; nTG++)
		{
			
			BankSelect (m_PerformanceConfig.GetBankNumber (nTG), nTG);
			ProgramChange (m_PerformanceConfig.GetVoiceNumber (nTG), nTG);
			SetMIDIChannel (m_PerformanceConfig.GetMIDIChannel (nTG), nTG);
			SetVolume (m_PerformanceConfig.GetVolume (nTG), nTG);
			SetPan (m_PerformanceConfig.GetPan (nTG), nTG);
			SetMasterTune (m_PerformanceConfig.GetDetune (nTG), nTG);
			SetCutoff (m_PerformanceConfig.GetCutoff (nTG), nTG);
			SetResonance (m_PerformanceConfig.GetResonance (nTG), nTG);
			setPitchbendRange (m_PerformanceConfig.GetPitchBendRange (nTG), nTG);
			setPitchbendStep (m_PerformanceConfig.GetPitchBendStep (nTG), nTG);
			setPortamentoMode (m_PerformanceConfig.GetPortamentoMode (nTG), nTG);
			setPortamentoGlissando (m_PerformanceConfig.GetPortamentoGlissando  (nTG), nTG);
			setPortamentoTime (m_PerformanceConfig.GetPortamentoTime (nTG), nTG);

			m_nNoteLimitLow[nTG] = m_PerformanceConfig.GetNoteLimitLow (nTG);
			m_nNoteLimitHigh[nTG] = m_PerformanceConfig.GetNoteLimitHigh (nTG);
			m_nNoteShift[nTG] = m_PerformanceConfig.GetNoteShift (nTG);
			
			if(m_PerformanceConfig.VoiceDataFilled(nTG)) 
			{
			uint8_t* tVoiceData = m_PerformanceConfig.GetVoiceDataFromTxt(nTG);
			m_pTG[nTG]->loadVoiceParameters(tVoiceData); 
			setOPMask(0b111111, nTG);
			}
			setMonoMode(m_PerformanceConfig.GetMonoMode(nTG) ? 1 : 0, nTG); 
			SetReverbSend (m_PerformanceConfig.GetReverbSend (nTG), nTG);
					
			setModWheelRange (m_PerformanceConfig.GetModulationWheelRange (nTG),  nTG);
			setModWheelTarget (m_PerformanceConfig.GetModulationWheelTarget (nTG),  nTG);
			setFootControllerRange (m_PerformanceConfig.GetFootControlRange (nTG),  nTG);
			setFootControllerTarget (m_PerformanceConfig.GetFootControlTarget (nTG),  nTG);
			setBreathControllerRange (m_PerformanceConfig.GetBreathControlRange (nTG),  nTG);
			setBreathControllerTarget (m_PerformanceConfig.GetBreathControlTarget (nTG),  nTG);
			setAftertouchRange (m_PerformanceConfig.GetAftertouchRange (nTG),  nTG);
			setAftertouchTarget (m_PerformanceConfig.GetAftertouchTarget (nTG),  nTG);
			
		
		}

		// Effects
		SetParameter (ParameterCompressorEnable, m_PerformanceConfig.GetCompressorEnable () ? 1 : 0);
		SetParameter (ParameterReverbEnable, m_PerformanceConfig.GetReverbEnable () ? 1 : 0);
		SetParameter (ParameterReverbSize, m_PerformanceConfig.GetReverbSize ());
		SetParameter (ParameterReverbHighDamp, m_PerformanceConfig.GetReverbHighDamp ());
		SetParameter (ParameterReverbLowDamp, m_PerformanceConfig.GetReverbLowDamp ());
		SetParameter (ParameterReverbLowPass, m_PerformanceConfig.GetReverbLowPass ());
		SetParameter (ParameterReverbDiffusion, m_PerformanceConfig.GetReverbDiffusion ());
		SetParameter (ParameterReverbLevel, m_PerformanceConfig.GetReverbLevel ());

		m_UI.DisplayChanged ();
}

std::string CMiniDexed::GetNewPerformanceDefaultName(void)	
{
	return m_PerformanceConfig.GetNewPerformanceDefaultName();
}

void CMiniDexed::SetNewPerformanceName(const std::string &Name)
{
	TRACE (TraceSynth, "perf_name name=%s", Name.c_str ());

	m_PerformanceConfig.SetNewPerformanceName(Name);
}

bool CMiniDexed::IsValidPerformance(unsigned nID)
{
	return m_PerformanceConfig.IsValidPerformance(nID);
}

bool CMiniDexed::IsValidPerformanceBank(unsigned nBankID)
{
	return m_PerformanceConfig.IsValidPerformanceBank(nBankID);
}

void CMiniDexed::SetVoiceName (const std::string &VoiceName, unsigned nTG)
{
	TRACE (TraceSynth, "voice_name tg=%u name=%s", nTG, VoiceName.c_str ());

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	assert (m_pTG[nTG]);
	char Name[11];
	strncpy(Name, VoiceName.c_str(),10);
	Name[10] = '\0';
	m_pTG[nTG]->setName (Name);
}

bool CMiniDexed::DeletePerformance(unsigned nID)
{
	TRACE (TraceSynth, "perf_delete id=%u", nID);

	if (m_PerformanceConfig.IsValidPerformance(nID) && m_PerformanceConfig.GetInternalFolderOk())
	{
		m_bDeletePerformance = true;
		m_nDeletePerformanceID = nID;

		return true;
	}
	else
	{
		return false;
	}
}

bool CMiniDexed::DoDeletePerformance(void)
{
	unsigned nID = m_nDeletePerformanceID;
	if(m_PerformanceConfig.DeletePerformance(nID))
	{
		if (m_PerformanceConfig.Load ())
		{
			LoadPerformanceParameters();
			return true;
		}
		else
		{
			SetMIDIChannel (CMIDIDevice::OmniMode, 0);
		}
	}
	
	return false;
}

void CMiniDexed::LoadVoiceBanks (void)
{
	m_SysExFileLoader.Load (m_pConfig->GetHeaderlessSysExVoices ());
}

void CMiniDexed::ApplyStartupPerformance (void)
{
	if (m_bStartupPerformanceOK)
	{
		LoadPerformanceParameters();
	}
	else
	{
		SetMIDIChannel (CMIDIDevice::OmniMode, 0);
	}
}

void CMiniDexed::TakeOverStartup (bool bApply)
{
	if (!m_bLuaStartup)
	{
		return;
	}
	m_bLuaStartup = false;

	LOGNOTE ("C++ loads the voice banks");
	LoadVoiceBanks ();

	if (bApply)
	{
		// What the constructor and Initialize() left to main.lua
		ApplyGlobalDefaults ();
		for (unsigned i = 0; i < m_nToneGenerators; i++)
		{
			ApplyTGDefaults (i);
		}
		ApplyStartupPerformance ();
	}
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

void CMiniDexed::StoreTGVoice (unsigned nBank, unsigned nBankMSB, unsigned nProgram, unsigned nTG)
{
	assert (nTG < CConfig::AllToneGenerators);
	m_nVoiceBankID[nTG] = nBank;
	m_nVoiceBankIDMSB[nTG] = nBankMSB;
	m_nProgram[nTG] = nProgram;
}

void CMiniDexed::GetBankVoice (unsigned nBank, unsigned nVoice, uint8_t *pVoice)
{
	m_SysExFileLoader.GetVoice (nBank, nVoice, pVoice);
}

bool CMiniDexed::ForwardPerformance (unsigned nOp, unsigned nValue)
{
	uint8_t Data[3] = { (uint8_t) nOp, (uint8_t) (nValue & 0xFF), (uint8_t) ((nValue >> 8) & 0xFF) };

	return CLuaAPI::PushRaw (m_nPerfDevice, MD_EV_PERF, Data, sizeof Data);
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
void CMiniDexed::LoadPerformanceVoice (const uint8_t *pVoice, unsigned nTG)
{
	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;
	assert (m_pTG[nTG]);

	uint8_t Voice[NUM_VOICE_PARAM];
	memcpy (Voice, pVoice, sizeof Voice);
	m_pTG[nTG]->loadVoiceParameters (Voice);
	setOPMask (0b111111, nTG);
}

// What DoSavePerformance gives CPerformanceConfig for a TG
void CMiniDexed::GetTGPerformance (unsigned nTG, md_tg_perf *pOut)
{
	assert (nTG < CConfig::AllToneGenerators);

	pOut->bank = m_nVoiceBankID[nTG];
	pOut->bank_msb = m_nVoiceBankIDMSB[nTG];
	pOut->program = m_nProgram[nTG];
	pOut->channel = m_nMIDIChannel[nTG];
	pOut->volume = m_nVolume[nTG];
	pOut->pan = m_nPan[nTG];
	pOut->detune = m_nMasterTune[nTG];
	pOut->cutoff = m_nCutoff[nTG];
	pOut->resonance = m_nResonance[nTG];
	pOut->pb_range = m_nPitchBendRange[nTG];
	pOut->pb_step = m_nPitchBendStep[nTG];
	pOut->porta_mode = m_nPortamentoMode[nTG];
	pOut->porta_gliss = m_nPortamentoGlissando[nTG];
	pOut->porta_time = m_nPortamentoTime[nTG];
	pOut->note_low = m_nNoteLimitLow[nTG];
	pOut->note_high = m_nNoteLimitHigh[nTG];
	pOut->note_shift = m_nNoteShift[nTG];
	pOut->mono = m_bMonoMode[nTG] ? 1 : 0;
	pOut->reverb_send = m_nReverbSend[nTG];
	pOut->mw_range = m_nModulationWheelRange[nTG];
	pOut->mw_target = m_nModulationWheelTarget[nTG];
	pOut->fc_range = m_nFootControlRange[nTG];
	pOut->fc_target = m_nFootControlTarget[nTG];
	pOut->bc_range = m_nBreathControlRange[nTG];
	pOut->bc_target = m_nBreathControlTarget[nTG];
	pOut->at_range = m_nAftertouchRange[nTG];
	pOut->at_target = m_nAftertouchTarget[nTG];

	if (nTG < m_pConfig->GetToneGenerators ())
	{
		m_pTG[nTG]->getVoiceData (pOut->voice);
	}
	else
	{
		m_SysExFileLoader.GetVoice (CSysExFileLoader::MaxVoiceBankID,
					    CSysExFileLoader::VoicesPerBank+1, pOut->voice);
	}
}

// Lua hands the performances back: C++ selects what Lua had selected
void CMiniDexed::SyncPerformance (unsigned nBank, unsigned nID)
{
	m_PerformanceConfig.SetNewPerformanceBank (nBank);
	m_PerformanceConfig.SetNewPerformance (nID);
}

bool CMiniDexed::GetPerformanceSelectToLoad(void)
{
	return m_pConfig->GetPerformanceSelectToLoad();
}

void CMiniDexed::setModController (unsigned controller, unsigned parameter, uint8_t value, uint8_t nTG)
{
	 uint8_t nBits;
	
	switch (controller)
	{
		case 0:
			if (parameter == 0)
			{
				setModWheelRange(value, nTG);
			}
			else
			{
				value=constrain(value, 0, 1);
				nBits=m_nModulationWheelTarget[nTG];
				value == 1 ?  nBits |= 1 << (parameter-1) : nBits &= ~(1 << (parameter-1)); 
				setModWheelTarget(nBits , nTG); 
			}
		break;
		
		case 1:
			if (parameter == 0)
			{
				setFootControllerRange(value, nTG);
			}
			else
			{
				value=constrain(value, 0, 1);
				nBits=m_nFootControlTarget[nTG];
				value == 1 ?  nBits |= 1 << (parameter-1) : nBits &= ~(1 << (parameter-1)); 
				setFootControllerTarget(nBits , nTG); 
			}
		break;	

		case 2:
			if (parameter == 0)
			{
				setBreathControllerRange(value, nTG);
			}
			else
			{
				value=constrain(value, 0, 1);
				nBits=m_nBreathControlTarget[nTG];
				value == 1 ?  nBits |= 1 << (parameter-1) : nBits &= ~(1 << (parameter-1));
				setBreathControllerTarget(nBits , nTG); 
			}
		break;			
		
		case 3:
			if (parameter == 0)
			{
				setAftertouchRange(value, nTG);
			}
			else
			{
				value=constrain(value, 0, 1);
				nBits=m_nAftertouchTarget[nTG];
				value == 1 ?  nBits |= 1 << (parameter-1) : nBits &= ~(1 << (parameter-1));
				setAftertouchTarget(nBits , nTG); 
			}
		break;	
		default:
		break;
	}
}

unsigned CMiniDexed::getModController (unsigned controller, unsigned parameter, uint8_t nTG)
{
	unsigned nBits;
	switch (controller)
	{
		case 0:
			if (parameter == 0)
			{
			    return m_nModulationWheelRange[nTG];
			}
			else
			{
	
				nBits=m_nModulationWheelTarget[nTG];
				nBits &= 1 << (parameter-1);				
				return (nBits != 0 ? 1 : 0) ; 
			}
		break;
		
		case 1:
			if (parameter == 0)
			{
				return m_nFootControlRange[nTG];
			}
			else
			{
				nBits=m_nFootControlTarget[nTG];
				nBits &= 1 << (parameter-1)	;			
				return (nBits != 0 ? 1 : 0) ; 
			}
		break;	

		case 2:
			if (parameter == 0)
			{
				return m_nBreathControlRange[nTG];
			}
			else
			{
				nBits=m_nBreathControlTarget[nTG];	
				nBits &= 1 << (parameter-1)	;			
				return (nBits != 0 ? 1 : 0) ; 
			}
		break;			
		
		case 3:
			if (parameter == 0)
			{
				return m_nAftertouchRange[nTG];
			}
			else
			{
				nBits=m_nAftertouchTarget[nTG];
				nBits &= 1 << (parameter-1)	;			
				return (nBits != 0 ? 1 : 0) ; 
			}
		break;	
		
		default:
			return 0;
		break;
	}
	
}

// The decisions of the network bring-up. With LuaSynth, lua/net.lua takes
// them instead, with the same steps (NetStart() and the following).
void CMiniDexed::UpdateNetwork()
{
	if (!m_pNet) {
		LOGNOTE("CMiniDexed::UpdateNetwork: m_pNet is nullptr, returning early");
		return;
	}

	bool bNetIsRunning = NetRunning ();

	if (!m_bNetworkInit && bNetIsRunning)
	{
		LOGNOTE("CMiniDexed::UpdateNetwork: Network became ready, initializing network services");
		NetSetReady (true, false);
		CString IPString;
		CIPAddress (NetIPAddress ()).Format (&IPString);

		NetStartUDPMIDI ();

		if (m_pConfig->GetNetworkFTPEnabled()) {
			NetStartFTP (FTPUSERNAME, FTPPASSWORD);
		} else {
			LOGNOTE("FTP daemon not started (NetworkFTPEnabled=0)");
		}

		m_UI.DisplayWrite (IPString, "", "TG1", 0, 1);

		if (!NetPublish (m_pConfig->GetNetworkHostname(), CmDNSPublisher::ServiceTypeAppleMIDI, 5004, nullptr))
		{
			LOGPANIC ("Cannot publish mdns service");
		}

		if (!NetPublish (m_pConfig->GetNetworkHostname(), "_ftp._tcp", 21, "app=MiniDexed"))
		{
			LOGPANIC ("Cannot publish mdns service");
		}

		if (m_pConfig->GetSyslogEnabled())
		{
			LOGNOTE ("Syslog server is enabled in configuration");
			const CIPAddress& ServerIP = m_pConfig->GetNetworkSyslogServerIPAddress();
			if (ServerIP.IsSet () && !ServerIP.IsNull ())
			{
				NetStartSyslog ((u32) ServerIP, 8514);
			}
			else
			{
				LOGNOTE ("Syslog server IP not set");
			}	
		}
		else
		{
			LOGNOTE ("Syslog server is not enabled in configuration");
		}
		NetSetReady (true, true);
	}

	if (m_bNetworkReady && !bNetIsRunning)
	{
		LOGNOTE("CMiniDexed::UpdateNetwork: Network disconnected");
		NetSetReady (true, false);
		NetUnpublish (m_pConfig->GetNetworkHostname());
		LOGNOTE("Network disconnected.");
	}
	else if (!m_bNetworkReady && bNetIsRunning)
	{
		LOGNOTE("CMiniDexed::UpdateNetwork: Network connection reestablished");
		NetSetReady (true, true);
		
		if (!NetPublish (m_pConfig->GetNetworkHostname(), CmDNSPublisher::ServiceTypeAppleMIDI, 5004, nullptr))
		{
			LOGPANIC ("Cannot publish mdns service");
		}

		if (!NetPublish (m_pConfig->GetNetworkHostname(), "_ftp._tcp", 21, "app=MiniDexed"))
		{
			LOGPANIC ("Cannot publish mdns service");
		}
		
		LOGNOTE("Network connection reestablished.");
	}
}

bool CMiniDexed::InitNetwork()
{
	LOGNOTE("CMiniDexed::InitNetwork called");
	assert(m_pNet == nullptr);

	if (m_pConfig->GetNetworkEnabled())
	{
		LOGNOTE("CMiniDexed::InitNetwork: Network is enabled in configuration");

		LOGNOTE("CMiniDexed::InitNetwork: Network type set in configuration: %s", m_pConfig->GetNetworkType());

		u32 nIP = 0, nMask = 0, nGateway = 0, nDNS = 0;	// DHCP
		if (m_pConfig->GetNetworkDHCP())
		{
		}
		else if (m_pConfig->GetNetworkIPAddress().IsSet() && m_pConfig->GetNetworkSubnetMask().IsSet())
		{
			nIP = (u32) m_pConfig->GetNetworkIPAddress();
			nMask = (u32) m_pConfig->GetNetworkSubnetMask();
			nGateway = m_pConfig->GetNetworkDefaultGateway().IsSet() ? (u32) m_pConfig->GetNetworkDefaultGateway() : 0;
			nDNS = m_pConfig->GetNetworkDNSServer().IsSet() ? (u32) m_pConfig->GetNetworkDNSServer() : 0;
		}
		else
		{
			LOGNOTE ("CMiniDexed::InitNetwork: Neither DHCP nor IP address/subnet mask is set, using DHCP");
		}

		NetStart (m_pConfig->GetNetworkType(), m_pConfig->GetNetworkHostname(),
			  nIP, nMask, nGateway, nDNS, WLANFirmwarePath, WLANConfigFile);

		LOGNOTE("CMiniDexed::InitNetwork: returning %d", m_pNet != nullptr);
		return m_pNet != nullptr;
	}
	else
	{
		LOGNOTE("CMiniDexed::InitNetwork: Network is not enabled in configuration");
		return false;
	}
}

static CString FormatIP (u32 nIP)
{
	CString String;
	CIPAddress (nIP).Format (&String);
	return String;
}

bool CMiniDexed::NetStart (const char *pType, const char *pHostname, u32 nIP, u32 nMask,
			   u32 nGateway, u32 nDNS, const char *pFirmwarePath,
			   const char *pWPAConfig)
{
	assert (pType && pHostname && pFirmwarePath && pWPAConfig);
	TRACE (TraceNet, "start %s host=%s ip=%s mask=%s gw=%s dns=%s", pType, pHostname,
	       (const char *) FormatIP (nIP), (const char *) FormatIP (nMask),
	       (const char *) FormatIP (nGateway), (const char *) FormatIP (nDNS));

	if (m_pNet != nullptr)
	{
		LOGERR ("The network is already started");
		return false;
	}

	TNetDeviceType NetDeviceType;
	if (strcmp (pType, "wlan") == 0)
	{
		LOGNOTE("CMiniDexed::InitNetwork: Initializing WLAN");
		NetDeviceType = NetDeviceTypeWLAN;
		m_WLAN = new CBcm4343Device (pFirmwarePath);
		if (m_WLAN && m_WLAN->Initialize())
		{
			LOGNOTE("CMiniDexed::InitNetwork: WLAN initialized");
		}
		else
		{
			LOGERR("CMiniDexed::InitNetwork: Failed to initialize WLAN, maybe firmware files are missing?");
			delete m_WLAN; m_WLAN = nullptr;
			return false;
		}
	}
	else if (strcmp (pType, "ethernet") == 0)
	{
		LOGNOTE("CMiniDexed::InitNetwork: Initializing Ethernet");
		NetDeviceType = NetDeviceTypeEthernet;
	}
	else
	{
		LOGERR("CMiniDexed::InitNetwork: Network type is not set, please check your minidexed configuration file.");
		return false;
	}

	if (nIP == 0)
	{
		LOGNOTE("CMiniDexed::InitNetwork: Creating CNetSubSystem with DHCP (Hostname: %s)", pHostname);
		m_pNet = new CNetSubSystem (0, 0, 0, 0, pHostname, NetDeviceType);
	}
	else
	{
		LOGNOTE("CMiniDexed::InitNetwork: Creating CNetSubSystem with IP: %s / %s",
			(const char *) FormatIP (nIP), (const char *) FormatIP (nMask));
		u8 IP[4], Mask[4], Gateway[4], DNS[4];
		CIPAddress (nIP).CopyTo (IP);
		CIPAddress (nMask).CopyTo (Mask);
		CIPAddress (nGateway).CopyTo (Gateway);
		CIPAddress (nDNS).CopyTo (DNS);
		m_pNet = new CNetSubSystem (IP, Mask, nGateway ? Gateway : 0, nDNS ? DNS : 0,
					    pHostname, NetDeviceType);
	}

	if (!m_pNet || !m_pNet->Initialize(false))
	{
		LOGERR("CMiniDexed::InitNetwork: Failed to initialize network subsystem");
		delete m_pNet; m_pNet = nullptr;
		delete m_WLAN; m_WLAN = nullptr;
		return false;
	}
	// WPASupplicant needs to be started after netdevice available
	if (NetDeviceType == NetDeviceTypeWLAN)
	{
		LOGNOTE("CMiniDexed::InitNetwork: Initializing WPASupplicant");
		m_WPASupplicant = new CWPASupplicant (pWPAConfig);
		if (!m_WPASupplicant || !m_WPASupplicant->Initialize())
		{
			LOGERR("CMiniDexed::InitNetwork: Failed to initialize WPASupplicant, maybe wlan config is missing?");
			delete m_WPASupplicant; m_WPASupplicant = nullptr;
			// Continue without the supplicant
		}
	}
	m_pNetDevice = CNetDevice::GetNetDevice (NetDeviceType);

	// The UDP MIDI device, with the current channel assignments
	m_UDPMIDI = new CUDPMIDIDevice (this, m_pConfig, &m_UI);
	for (unsigned nTG = 0; nTG < m_nToneGenerators; ++nTG)
	{
		m_UDPMIDI->SetChannel (m_nMIDIChannel[nTG], nTG);
	}

	TRACE (TraceNet, "started");
	return true;
}

bool CMiniDexed::NetRunning (void)
{
	if (!m_pNet || !m_pNetDevice)
	{
		return false;
	}
	if (m_nNetTestLink >= 0)
	{
		return m_nNetTestLink != 0;
	}

	bool bRunning = m_pNet->IsRunning();
	if (m_pNetDevice->GetType() == NetDeviceTypeEthernet)
		bRunning &= m_pNetDevice->IsLinkUp();
	else if (m_pNetDevice->GetType() == NetDeviceTypeWLAN)
		bRunning &= (m_WPASupplicant && m_WPASupplicant->IsConnected());

	return bRunning;
}

u32 CMiniDexed::NetIPAddress (void)
{
	return m_pNet ? (u32) *m_pNet->GetConfig()->GetIPAddress() : 0;
}

void CMiniDexed::NetStartUDPMIDI (void)
{
	TRACE (TraceNet, "udpmidi");
	if (m_UDPMIDI)
	{
		m_UDPMIDI->Initialize();
	}
}

bool CMiniDexed::NetStartFTP (const char *pUser, const char *pPassword)
{
	assert (pUser && pPassword);
	if (!m_pNet || m_pFTPDaemon)
	{
		TRACE (TraceNet, "ftp 0");
		return false;
	}

	// The daemon gets the mDNS publisher as it is now (none at the start)
	m_FTPUser = pUser;
	m_FTPPassword = pPassword;
	m_pFTPDaemon = new CFTPDaemon (m_FTPUser, m_FTPPassword, m_pmDNSPublisher, m_pConfig);
	if (!m_pFTPDaemon->Initialize())
	{
		LOGERR("Failed to init FTP daemon");
		delete m_pFTPDaemon;
		m_pFTPDaemon = nullptr;
	}
	else 
	{
		LOGNOTE("FTP daemon initialized");
	}

	TRACE (TraceNet, "ftp %d", m_pFTPDaemon != nullptr);
	return m_pFTPDaemon != nullptr;
}

bool CMiniDexed::NetPublish (const char *pName, const char *pType, unsigned nPort,
			     const char *pText)
{
	assert (pName && pType);
	if (!m_pNet)
	{
		TRACE (TraceNet, "publish %s %s %u 0", pName, pType, nPort);
		return false;
	}

	if (!m_pmDNSPublisher)
	{
		m_pmDNSPublisher = new CmDNSPublisher (m_pNet);
	}

	// The TXT records, separated by '\n'
	static const unsigned MaxText = 8;
	CString Text[MaxText];
	const char *ppText[MaxText + 1] = {nullptr};
	unsigned nText = 0;
	while (pText && *pText && nText < MaxText)
	{
		const char *pEnd = strchr (pText, '\n');
		size_t nLength = pEnd ? (size_t) (pEnd - pText) : strlen (pText);
		char Record[256];
		snprintf (Record, sizeof Record, "%.*s", (int) nLength, pText);
		Text[nText] = Record;
		ppText[nText] = Text[nText];
		nText++;
		pText = pEnd ? pEnd + 1 : nullptr;
	}

	bool bOK = m_pmDNSPublisher->PublishService (pName, pType, nPort, nText ? ppText : nullptr);
	TRACE (TraceNet, "publish %s %s %u %d", pName, pType, nPort, bOK);
	return bOK;
}

void CMiniDexed::NetUnpublish (const char *pName)
{
	assert (pName);
	TRACE (TraceNet, "unpublish %s", pName);
	if (m_pmDNSPublisher)
	{
		m_pmDNSPublisher->UnpublishService (pName);
	}
}

void CMiniDexed::NetStartSyslog (u32 nServer, unsigned nPort)
{
	CString IPString = FormatIP (nServer);
	TRACE (TraceNet, "syslog %s:%u", (const char *) IPString, nPort);
	if (!m_pNet)
	{
		return;
	}

	LOGNOTE ("Sending log messages to syslog server %s:%u", (const char *) IPString, nPort);
	new CSysLogDaemon (m_pNet, CIPAddress (nServer), nPort);
}

void CMiniDexed::NetSetReady (bool bInit, bool bReady)
{
	TRACE (TraceNet, "ready init=%d ready=%d", bInit, bReady);
	m_bNetworkInit = bInit;
	m_bNetworkReady = bReady;
}

void CMiniDexed::TakeOverNetwork (void)
{
	if (!m_bLuaNetwork)
	{
		return;
	}
	m_bLuaNetwork = false;

#ifdef ARM_ALLOW_MULTI_CORE
	LOGNOTE ("C++ takes the network bring-up over");
	if (!m_pNet)
	{
		InitNetwork ();
	}
#endif
}
