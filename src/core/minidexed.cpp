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
#include "blackbox.h"
#include "trace.h"
#include <circle/devicenameservice.h>
#include <circle/logger.h>
#include <circle/memory.h>
#include <circle/synchronize.h>
#include <circle/sound/pwmsoundbasedevice.h>
#include <circle/sound/i2ssoundbasedevice.h>
#include <circle/sound/hdmisoundbasedevice.h>
#include "nullsoundbasedevice.h"
#include <circle/gpiopin.h>
#include <string.h>
#include <stdio.h>
#include <assert.h>
#include <math.h>
#include "dsp/dsp.h"
#include "bootmark.h"
#include "gpio.h"


LOGMODULE ("minidexed");

// The second output's device: HDMI's, noting when its DMA takes each
// chunk from the queue (its interrupt, core 0), so the frames still to
// play can be counted smoothly (CDriftResampler::SmoothFill)
class CHDMIOutput : public CHDMISoundBaseDevice
{
public:
	CHDMIOutput (CInterruptSystem *pInterrupt, unsigned nSampleRate, unsigned nChunkSize)
	:	CHDMISoundBaseDevice (pInterrupt, nSampleRate, nChunkSize),
		m_nChunksTaken (0),
		m_nChunkTicks (0)
	{
	}

	// The frames queued, and in *pTicks when the DMA last took a chunk
	// (core 1: read again if a chunk was taken between)
	unsigned GetFrames (unsigned *pTicks)
	{
		unsigned nTaken, nFrames;
		do
		{
			nTaken = m_nChunksTaken;
			DataMemBarrier ();
			*pTicks = m_nChunkTicks;
			nFrames = GetQueueFramesAvail ();
			DataMemBarrier ();
		}
		while ((nTaken & 1) != 0 || nTaken != m_nChunksTaken);
		return nFrames;
	}

private:
	unsigned GetChunk (u32 *pBuffer, unsigned nChunkSize) override
	{
		m_nChunksTaken++;
		DataMemBarrier ();
		m_nChunkTicks = CTimer::GetClockTicks ();
		unsigned nResult = CSoundBaseDevice::GetChunk (pBuffer, nChunkSize);
		DataMemBarrier ();
		m_nChunksTaken++;
		return nResult;
	}

private:
	// written by GetChunk (the DMA's IRQ, core 0), read by GetFrames:
	// m_nChunksTaken is odd while a chunk is being taken
	volatile unsigned m_nChunksTaken;
	volatile unsigned m_nChunkTicks;	// clock ticks: the last chunk's
};

CMiniDexed::CMiniDexed (CConfig *pConfig, CInterruptSystem *pInterrupt,
			CGPIOManager *pGPIOManager, CI2CMaster *pI2CMaster, CSPIMaster *pSPIMaster)
:
#ifdef ARM_ALLOW_MULTI_CORE
	CMultiCoreSupport (CMemorySystem::Get ()),
#endif
	m_pConfig (pConfig),
	m_Engine (pConfig->GetToneGenerators (), pConfig->GetPolyphony (),
		  pConfig->GetSampleRate (), pConfig->GetChunkSize () / 2,
		  pConfig->GetEngineTypeId (), pConfig->GetOversampling ()),
	m_bIgnoreAllNotesOff (false),
	m_UI (pGPIOManager, pI2CMaster, pSPIMaster),
	m_PCKeyboard { {this, 0}, {this, 1}, {this, 2}, {this, 3} },
	m_GamePad { {this, 0}, {this, 1}, {this, 2}, {this, 3} },
	m_SerialMIDI (this, pInterrupt, pConfig),
	m_bUseSerial (false),
	m_Device (DevicePWM),
	m_bQuadDAC8Chan (false),
	m_nDAC (-1),
	m_bSoundFailed (false),
	m_pSoundDevice (0),
	m_bChannelsSwapped (pConfig->GetChannelsSwapped ()),
	m_pHDMISound (0),
	m_nHDMIFill (0),
	m_nHDMIFillAvg (0),
	m_nHDMIPPM (0),
	m_nHDMIDry (0),
	m_nHDMIRefused (0),
	m_fOutPeak (),
	m_nOutChannels (1),
	m_nChunkMaxMicros (0),
	m_nChunksDone (0),
	m_ChunkMaxParts (),
	m_nChunkWindowMicros (0),
	m_nChunkTimes (),
	m_nLateTold (0),
	m_nRefusedTold (0),
	m_nNotFiniteTold (0),
	m_nUnderrunBase (0),
	m_bWritten (false),
	m_nFirstWriteTicks (0),
	m_bFirstMarked (false),
	m_nDropped (0),
	m_Network (this),
	m_bMuteOutput (false),
	m_fMuteGain (1.0f),
	m_bRecordAbortOnPanic (false),
	m_VenueEQ (pConfig->GetSampleRate ()),
	m_bRecordDry (false)
{
	assert (m_pConfig);

	m_nToneGenerators = m_Engine.GetToneGenerators ();
	LOGNOTE("Tone Generators=%d, Polyphony=%d", m_nToneGenerators, m_Engine.GetPolyphony ());

	for (unsigned i = 0; i < CConfig::AllToneGenerators; i++)
	{
		m_uchMIDIChannel[i] = Disabled;
	}

	for (unsigned i = 0; i < CConfig::MaxUSBMIDIDevices; i++)
	{
		m_pMIDIKeyboard[i] = new CMIDIKeyboard (this, i);
		assert (m_pMIDIKeyboard[i]);
	}

	// select the sound device
	// sound.device (config.lua checks it: anything else is pwm)
	const char *pDeviceName = pConfig->GetSoundDevice ();
	m_Device =   strcmp (pDeviceName, "i2s") == 0 ? DeviceI2S
		   : strcmp (pDeviceName, "hdmi") == 0 ? DeviceHDMI
		   : strcmp (pDeviceName, "null") == 0 ? DeviceNull : DevicePWM;
	if (m_Device == DeviceI2S)
	{
		LOGNOTE ("I2S mode");
#if RASPPI==5
		// 8 lanes of I2S: a Pi 5's only (config.lua's rule also asks
		// for 8 TGs, and says why when it is not used)
		m_bQuadDAC8Chan = pConfig->GetQuadDAC8Chan ();
#endif
		if (m_bQuadDAC8Chan)
		{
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
	else if (m_Device == DeviceHDMI)
	{
#if RASPPI==5
		LOGWARN ("HDMI mode NOT supported on RPI 5: no audio output");

		m_pSoundDevice = new CNullSoundBaseDevice (pConfig->GetSampleRate (),
							   pConfig->GetChunkSize ());
#else
		LOGNOTE ("HDMI mode");

		m_pSoundDevice = new CHDMISoundBaseDevice (pInterrupt, pConfig->GetSampleRate (),
							   pConfig->GetChunkSize ());

		// The channels are swapped by default in the HDMI sound driver.
		// TODO: Remove this line, when this has been fixed in the driver.
		m_bChannelsSwapped = !m_bChannelsSwapped;
#endif
	}
	else if (m_Device == DeviceNull)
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

	// the second output: HDMI as well. config.lua's sound.also_hdmi rule
	// decides where it can be, and says why not; the same tests here (and
	// the #if) only keep a second HDMI device, or one with no sound, from
	// being made whatever the setting says
#if defined (ARM_ALLOW_MULTI_CORE) && RASPPI != 5
	if (pConfig->GetAlsoHDMI () && (m_Device == DevicePWM || m_Device == DeviceI2S)
	    && !m_bQuadDAC8Chan)
	{
		LOGNOTE ("HDMI as well (resampled to its clock)");
		m_pHDMISound = new CHDMIOutput (pInterrupt, pConfig->GetSampleRate (), HDMIChunkSize);
	}
#endif

#ifdef ARM_ALLOW_MULTI_CORE
	for (unsigned nCore = 0; nCore < CORES; nCore++)
	{
		m_CoreStatus[nCore] = CoreStatusInit;
	}
#endif

	// main.lua sets the defaults (synth.boot)
};

// 24-bit samples (in 32), m_nOutChannels of them a frame
bool CMiniDexed::SetupSoundQueue (void)
{
	// Need 2 x ChunkSize / Channel queue frames as the audio driver uses
	// two DMA channels each of ChunkSize and one single single frame
	// contains a sample for each of all the channels.
	//
	// See discussion here: https://github.com/rsta2/circle/discussions/453
	if (!m_pSoundDevice->AllocateQueueFrames (2 * m_pConfig->GetChunkSize () / m_nOutChannels))
	{
		LOGERR ("Cannot allocate sound queue");

		return false;
	}
	m_pSoundDevice->SetWriteFormat (SoundFormatSigned24_32, m_nOutChannels);
	m_nQueueSizeFrames = m_pSoundDevice->GetQueueSizeFrames ();

	return true;
}

bool CMiniDexed::Initialize (void)
{
	LOGNOTE("CMiniDexed::Initialize called");
	assert (m_pConfig);
	assert (m_pSoundDevice);

	m_UI.Initialize ();


	if (m_SerialMIDI.Initialize ())
	{
		LOGNOTE ("Serial MIDI interface enabled");

		m_bUseSerial = true;
	}
	
	
	// setup and start the sound device
#ifdef ARM_ALLOW_MULTI_CORE
	m_nOutChannels = m_bQuadDAC8Chan ? MaxOutChannels : 2;
#endif
	if (!SetupSoundQueue ())
	{
		return false;
	}

	if (!m_pSoundDevice->Start ())
	{
		// (an I2S DAC that does not answer at its address, HDMI with
		// no display): the rest goes on, silent, on the null device.
		// The failed device is left as it is (deleting a device that
		// started part way is not safe).
		LOGERR ("The sound device (%s) did not start: no sound", m_pConfig->GetSoundDevice ());
		m_bSoundFailed = true;
		m_Device = DeviceNull;
		m_pSoundDevice = new CNullSoundBaseDevice (m_pConfig->GetSampleRate (),
							   m_pConfig->GetChunkSize ());
		if (!SetupSoundQueue ())
		{
			return false;
		}
		m_pSoundDevice->Start ();
	}
	BootMark ("sound start");
	if (m_Device == DeviceI2S)
	{
		m_nDAC = m_pSoundDevice->GetController () != nullptr ? 1 : 0;
	}

	if (m_pHDMISound != 0)
	{
		// its own queue, sized for the chunks written (ProcessSound's);
		// the first write primes it (CDriftResampler::Refill)
		unsigned nWriteFrames = m_nQueueSizeFrames / 2;
		unsigned nQueueFrames = CDriftResampler::QueueFrames (nWriteFrames);
		m_HDMIDrift.Reset (CDriftResampler::TargetFrames (nWriteFrames));
		m_pHDMISound->SetWriteFormat (SoundFormatSigned24_32, CDriftResampler::Channels);
		if (   nQueueFrames > m_pConfig->GetSampleRate ()	// (Circle asserts it: a second at most)
		    || !m_pHDMISound->AllocateQueueFrames (nQueueFrames)
		    || !m_pHDMISound->Start ())
		{
			LOGWARN ("HDMI sound did not start: sound to %s only",
				 m_pConfig->GetSoundDevice ());
			delete m_pHDMISound;
			m_pHDMISound = 0;
		}
	}

#ifdef ARM_ALLOW_MULTI_CORE
	// (a queue holds 2 chunks: 4, and 100 ms)
	m_nWriteTicks = CTimer::GetClockTicks ();
	m_nDeviceStuckTicks = CLOCKHZ / 10 + (unsigned) ((u64) CLOCKHZ * 2 * m_nQueueSizeFrames
							 / m_pConfig->GetSampleRate ());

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
	if (bPlugAndPlayUpdated)
	{
		CString Name;
		Name.Format ("umidi%u", CConfig::MaxUSBMIDIDevices + 1);
		if (CDeviceNameService::Get ()->GetDevice (Name, FALSE) != 0)
		{
			LOGWARN ("Only %u USB MIDI devices are used: the last plugged in is not",
				 CConfig::MaxUSBMIDIDevices);
		}
	}

	for (auto &Keyboard : m_PCKeyboard) Keyboard.Process (bPlugAndPlayUpdated);
	for (auto &Pad : m_GamePad) Pad.Process (bPlugAndPlayUpdated);

	if (m_bUseSerial)
	{
		m_SerialMIDI.Process ();
		pScheduler->Yield();
	}

	m_UI.Process ();

	// The first chunk's boot mark, at its time on the audio core (which
	// must not take BootMark's slots: core 0's Lua marks the boot then)
	if (!m_bFirstMarked && m_bWritten)
	{
		DataMemBarrier ();		// (m_nFirstWriteTicks was set before)
		BootMark ("first buffer", m_nFirstWriteTicks);
		m_bFirstMarked = true;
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
		for (unsigned nOther = 2; nOther < CORES; nOther++)
		{
			while (m_CoreStatus[nOther] != CoreStatusIdle)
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
			// (the barriers: what this core rendered is seen by core 1
			// before the status says it is done, and what core 1 set up
			// is seen here after the status says go)
			DataMemBarrier ();
			m_CoreStatus[nCore] = CoreStatusIdle;		// ready to be kicked
			while (m_CoreStatus[nCore] == CoreStatusIdle)
			{
				// just wait
			}
			DataMemBarrier ();

			// now kicked from core 1

			if (m_CoreStatus[nCore] == CoreStatusExit)
			{
				m_CoreStatus[nCore] = CoreStatusUnknown;

				break;
			}

			assert (m_CoreStatus[nCore] == CoreStatusBusy);

			// the TGs no core has taken yet, one at a time

			unsigned nStartTicks = CTimer::GetClockTicks ();
			assert (m_nFramesToProcess <= m_pConfig->MaxChunkSize);
			m_Engine.RenderShare (m_nFramesToProcess, false);
			m_nCoreMicros[nCore] = (CTimer::GetClockTicks () - nStartTicks) / (CLOCKHZ / 1000000);
		}
	}
}

#endif

void CMiniDexed::SetMIDIChannel (uint8_t uchChannel, unsigned nTG)
{
	char ch[8];			// the channel as Lua has it: 1-16, omni or off
	snprintf (ch, sizeof ch, "%u", (unsigned) uchChannel + 1);
	TRACE (TraceSynth, "midi_channel tg=%u ch=%s", nTG + 1,
	       uchChannel == OmniMode ? "omni"
	       : uchChannel == Disabled ? "off" : ch);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	assert (uchChannel < ChannelUnknown);

	m_uchMIDIChannel[nTG] = uchChannel;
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

	// (Reset All Controllers silences nothing: not an abort)
	if (m_bRecordAbortOnPanic && (bReset || pMessage[1] != 121) && m_Recording.IsSaving ())
	{
		m_Recording.RequestAbort ();
	}

	u8 ucChannel = pMessage[0] & 0x0F;
	for (unsigned nTG = 0; nTG < m_nToneGenerators; nTG++)
	{
		if (bReset)
		{
			m_Engine.ResetControllers (nTG);
			m_Engine.SetTGControl (nTG, CSynthEngine::TGControlPanic, 0);
			continue;
		}

		// a TG whose channel is off (scripts play it) on any channel
		u8 ucTGChannel = m_uchMIDIChannel[nTG];
		if (   ucTGChannel != ucChannel && ucTGChannel != OmniMode
		    && ucTGChannel != Disabled)
		{
			continue;
		}

		switch (pMessage[1])
		{
		// (the value should be 0: any is taken, a panic must work)
		case 120:	// All Sound Off
			m_Engine.SetTGControl (nTG, CSynthEngine::TGControlPanic, 0);
			break;

		case 121:	// Reset All Controllers
			m_Engine.ResetControllers (nTG);
			break;

		case 123:	// All Notes Off: Omni TGs too (MIDI lets them ignore
				// it, but the default performance is all Omni: a DAW's
				// panic did nothing). midi.ignore_all_notes_off for a
				// device that sends it when it should not
			if (!m_bIgnoreAllNotesOff)
			{
				m_Engine.SetTGControl (nTG, CSynthEngine::TGControlNotesOff, 0);
			}
			break;
		}
	}
}

#ifndef ARM_ALLOW_MULTI_CORE

void CMiniDexed::ProcessSound (void)
{
	assert (m_pSoundDevice);

	unsigned nFrames = m_nQueueSizeFrames - m_pSoundDevice->GetQueueFramesAvail ();
	if (nFrames >= m_nQueueSizeFrames/2)
	{
		// a chunk, as with more cores: the buffers (CConfig::MaxChunkSize)
		// hold no more
		nFrames = m_nQueueSizeFrames / 2;
		assert (nFrames <= CConfig::MaxChunkSize);

		unsigned nStartTicks = CTimer::GetClockTicks ();

		m_Engine.BeginChunk (nFrames);

		m_Engine.MixMono (m_Mix, nFrames);
		RecordAndMute (m_Mix, m_Mix, 1, nFrames, false);	// (no effects: dry is the mix)

		m_VenueEQ.Process (m_Mix, 1, nFrames);
		WriteOutput (m_Mix, 1, nFrames);	// mono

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

		m_Engine.BeginChunk (nFrames);

		// kick secondary cores (after what they read is written)
		DataMemBarrier ();
		for (unsigned nCore = 2; nCore < CORES; nCore++)
		{
			assert (m_CoreStatus[nCore] == CoreStatusIdle);
			m_CoreStatus[nCore] = CoreStatusBusy;
		}

		// The TGs shared out among the cores as each is free (this one
		// too): here, those ready mixed between this core's, in order,
		// then the rest as they are ready
		assert (nFrames <= CConfig::MaxChunkSize);
		bool bMix = !m_bQuadDAC8Chan;
		if (bMix)
		{
			m_Engine.BeginMix (nFrames);
		}
		m_Engine.RenderShare (nFrames, bMix);
		unsigned nOwnTicks = CTimer::GetClockTicks ();
		if (bMix)
		{
			m_Engine.MixReady (true);
		}

		// wait for cores 2 and 3 to complete their work
		for (unsigned nCore = 2; nCore < CORES; nCore++)
		{
			while (m_CoreStatus[nCore] != CoreStatusIdle)
			{
				// just wait
			}
		}
		DataMemBarrier ();			// (then their output is read)
		unsigned nMixTicks = CTimer::GetClockTicks ();

		// The mixing, the effects and the master gain (synthengine.h)
		// (m_nOutChannels * nFrames is the chunk: at most MaxChunkSize)
		if (m_bQuadDAC8Chan)
		{
			m_Engine.Mix8 (m_Mix, nFrames);		// one TG a channel
			RecordAndMute (m_Mix, m_Mix, MaxOutChannels, nFrames, false);	// (no dry here)
			WriteOutput (m_Mix, MaxOutChannels, nFrames);
		}
		else
		{
			// (dry: only while recording, the copy's cost then only)
			bool bDry = m_bRecordDry && m_Recording.GetRecorder ()->GetState () == CRecorder::StateRecording;
			m_Engine.FinishStereo (m_Mix, nFrames, m_bChannelsSwapped, bDry ? m_Dry : 0);
			RecordAndMute (bDry ? m_Dry : m_Mix, m_Mix, 2, nFrames, m_bChannelsSwapped);
			m_VenueEQ.Process (m_Mix, 2, nFrames);
			WriteOutput (m_Mix, 2, nFrames);
			if (m_pHDMISound != 0)
			{
				WriteHDMI (m_Mix, nFrames);	// (after the device's: it waits for nothing)
			}
		}

		unsigned Parts[ChunkParts] = { (nOwnTicks - nStartTicks) / (CLOCKHZ / 1000000),
					       m_nCoreMicros[2], CORES > 3 ? m_nCoreMicros[CORES - 1] : 0,
					       (CTimer::GetClockTicks () - nMixTicks) / (CLOCKHZ / 1000000) };
		ChunkDone (nStartTicks, Parts);
		m_nWriteTicks = CTimer::GetClockTicks ();
		m_bDeviceStuck = false;
	}
	else
	{
		CheckDevice ();
	}
}

void CMiniDexed::CheckDevice (void)
{
	if (!m_bDeviceStuck && CTimer::GetClockTicks () - m_nWriteTicks >= m_nDeviceStuckTicks)
	{
		m_bDeviceStuck = true;		// (once: it goes on by itself if core 0 does)
		m_pSoundDevice->SilenceBuffers ();
		if (m_pHDMISound != 0)
		{
			m_pHDMISound->SilenceBuffers ();
		}
	}
}

#endif

unsigned CMiniDexed::GetUnderruns (void)
{
	if (!m_bWritten)
	{
		return 0;
	}
	DataMemBarrier ();			// (m_nUnderrunBase was set before)
	return m_pSoundDevice->GetUnderruns () - m_nUnderrunBase;
}

// Core 1 (a single core: the main loop's). The recorder first (pRecord:
// the output, or the dry mix), so a recording has none of the fades.
void CMiniDexed::RecordAndMute (const float *pRecord, float *pSamples, unsigned nChannels,
				unsigned nFrames, bool bSwapped)
{
	m_Recording.GetRecorder ()->Write (pRecord, nChannels, nFrames, bSwapped);
	m_Recording.GetRecorder ()->Stamp (CTimer::GetClockTicks (), nFrames);	// (MIDI's times to frames)

	float fTarget = m_bMuteOutput ? 0.0f : 1.0f;
	float fGain = m_fMuteGain;
	if (fGain == fTarget)
	{
		if (fTarget == 0.0f)
		{
			memset (pSamples, 0, nChannels * nFrames * sizeof *pSamples);
		}
		return;
	}
	// a ramp over the chunk, from where the last one ended
	float fStep = (fTarget - fGain) / nFrames;
	for (unsigned f = 0; f < nFrames; f++)
	{
		fGain += fStep;
		for (unsigned c = 0; c < nChannels; c++)
		{
			pSamples[f * nChannels + c] *= fGain;
		}
	}
	m_fMuteGain = fTarget;
}

// Every TG's notes cut (as All Sound Off): the main loop's
void CMiniDexed::SilenceTGs (void)
{
	for (unsigned nTG = 0; nTG < m_nToneGenerators; nTG++)
	{
		m_Engine.SetTGControl (nTG, CSynthEngine::TGControlPanic, 0);
	}
}

int CMiniDexed::RecordSave (const char *pPath, CWavSave::TFormat Format, CWavSave::TBroadcast *pBroadcast)
{
	int nResult = m_Recording.BeginSave (pPath, Format, m_pConfig->GetSampleRate (), pBroadcast);
	if (nResult == 0)
	{
		m_bMuteOutput = true;	// (no panic here: it would cut the notes before the fade)
	}

	return nResult;
}

// The kernel's main loop, each pass: a slice of a save that runs
void CMiniDexed::RecordSlice (void)
{
	if (!m_Recording.IsSaving ())
	{
		return;
	}
	CMIDILED::Hold (true);		// (what is played now is not heard: the LED says so)
	if (!m_Recording.Slice (RecordSliceMicros))
	{
		CMIDILED::Hold (false);
		SilenceTGs ();		// (what played on, and came in, while it saved: nothing to hang)
		m_bMuteOutput = false;
	}
}

void CMiniDexed::WriteOutput (const float *pSamples, unsigned nChannels, unsigned nFrames)
{
	if (!m_bWritten)			// (the device ran short before the first chunk)
	{
		m_nUnderrunBase = m_pSoundDevice->GetUnderruns ();
		m_nFirstWriteTicks = CTimer::GetClockTicks64 ();
		DataMemBarrier ();
		m_bWritten = true;
	}
	unsigned nSamples = nChannels * nFrames;
	assert (nSamples <= CConfig::MaxChunkSize);
	// the peaks, as the channels are meant (not as swapped for the DAC)
	assert (nChannels == m_nOutChannels);
	for (unsigned c = 0; c < nChannels; c++)
	{
		float fPeak = 0.0f;
		for (unsigned i = c; i < nSamples; i += nChannels)
		{
			float f = fabsf (pSamples[i]);
			if (f > fPeak) fPeak = f;
		}
		unsigned nTo = nChannels == 2 && m_bChannelsSwapped ? 1 - c : c;
		if (fPeak > m_fOutPeak[nTo]) m_fOutPeak[nTo] = fPeak;
	}

	dsp::ToQ23 (m_Out, pSamples, nSamples);

	// Prevent PCM510x analog mute from kicking in
	for (unsigned c = 0; c < nChannels; c++)
	{
		if (m_Out[nSamples - nChannels + c] == 0)
		{
			m_Out[nSamples - nChannels + c]++;
		}
	}

	int nBytes = (int) (nSamples * sizeof m_Out[0]);
	if (m_pSoundDevice->Write (m_Out, nBytes) != nBytes)
	{
		m_nDropped++;			// (no logging on the audio core)
	}
}

// The second output: the chunk resampled to HDMI's clock, written to its
// own queue (core 1)
void CMiniDexed::WriteHDMI (const float *pStereo, unsigned nFrames)
{
	assert (nFrames <= CConfig::MaxChunkSize / 2);
	const unsigned Channels = CDriftResampler::Channels;

	// the frames waiting, and (for the loop) those and what is left of
	// the DMA's chunk playing: smooth, where the queue alone steps by a
	// chunk, and beats against these writes
	unsigned nTicks;
	unsigned nFill = m_pHDMISound->GetFrames (&nTicks);
	unsigned nPlayed = (unsigned) ((u64) (CTimer::GetClockTicks () - nTicks)
				       * m_pConfig->GetSampleRate () / CLOCKHZ);
	unsigned nSeen = CDriftResampler::SmoothFill (nFill, nPlayed);

	// the queue empty (the first write, or it ran dry): silence first,
	// up to the loop's target
	unsigned nSilence = m_HDMIDrift.Refill (nFill);
	nFill += nSilence;
	nSeen += nSilence;
	static const int32_t Silence[CDriftResampler::DMAFrames * Channels] = { 0 };
	while (nSilence > 0)
	{
		unsigned n = nSilence < CDriftResampler::DMAFrames ? nSilence : CDriftResampler::DMAFrames;
		m_pHDMISound->Write (Silence, n * Channels * sizeof (int32_t));
		nSilence -= n;
	}

	unsigned nOut = m_HDMIDrift.Process (pStereo, nFrames, m_HDMIResampled, HDMIMaxOut, nSeen);
	m_nHDMIFill = nFill;
	m_nHDMIFillAvg = m_HDMIDrift.FillAverage ();
	m_nHDMIPPM = m_HDMIDrift.AdjustPPM ();
	m_nHDMIDry = m_HDMIDrift.DrySpells ();

	// the HDMI driver swaps the channels: they go to it swapped, which
	// FinishStereo has done already if sound.channels_swapped (that is
	// for the device's wiring, not HDMI's)
	dsp::ToQ23 (m_HDMIOut, m_HDMIResampled, nOut * Channels);
	if (!m_bChannelsSwapped)
	{
		for (unsigned i = 0; i < nOut; i++)
		{
			int32_t l = m_HDMIOut[2 * i];
			m_HDMIOut[2 * i] = m_HDMIOut[2 * i + 1];
			m_HDMIOut[2 * i + 1] = l;
		}
	}
	int nBytes = (int) (nOut * Channels * sizeof (int32_t));
	if (m_pHDMISound->Write (m_HDMIOut, nBytes) != nBytes)
	{
		m_nHDMIRefused++;
	}
}

void CMiniDexed::GetHDMIInfo (md_hdmi_info *pInfo)
{
	if (m_pHDMISound == 0)
	{
		return;
	}
	pInfo->running = m_pHDMISound->IsActive () ? 1 : 0;	// (a DMA error stops it)
	pInfo->queue = m_pHDMISound->GetQueueSizeFrames ();
	pInfo->fill = m_nHDMIFill;
	pInfo->fill_avg = m_nHDMIFillAvg;
	pInfo->ppm = m_nHDMIPPM;
	pInfo->dry = m_nHDMIDry;
	pInfo->refused = m_nHDMIRefused;
}

// The longest audio chunk (debug.profile, the console's stats), and the
// longest since the CPU guard last looked
void CMiniDexed::ChunkDone (unsigned nStartTicks, const unsigned *pParts)
{
	m_nChunksDone++;
	unsigned nMicros = (CTimer::GetClockTicks () - nStartTicks) / (CLOCKHZ / 1000000);
	if (nMicros > m_nChunkMaxMicros)
	{
		m_nChunkMaxMicros = nMicros;
		for (unsigned i = 0; i < ChunkParts; i++)
		{
			m_ChunkMaxParts[i] = pParts != 0 ? pParts[i] : 0;
		}
	}
	if (nMicros > m_nChunkWindowMicros)
	{
		m_nChunkWindowMicros = nMicros;
	}

	const unsigned nTenth = m_nQueueSizeFrames / 2 * 100000 / m_pConfig->GetSampleRate ();	// us
	const unsigned nTenths = nTenth == 0 ? 0 : nMicros / nTenth;
	volatile unsigned &rnBin = m_nChunkTimes[nTenths < 10 ? nTenths : nTenths < 15 ? 10 : 11];
	rnBin = rnBin + 1;

	// What went wrong, to the black box as it happens (with no sound device every chunk is late)
	auto Tell = [] (unsigned &rnTold, unsigned nNow, CBlackBox::TKind Kind, unsigned nMicros)
	{
		if (nNow != rnTold)
		{
			rnTold = nNow;
			CBlackBox::AddAudio (Kind, (s32) nMicros, (s32) nNow);
		}
	};
	if (m_Device != DeviceNull)
	{
		Tell (m_nLateTold, GetUnderruns (), CBlackBox::KindLate, nMicros);
		Tell (m_nRefusedTold, m_nDropped, CBlackBox::KindRefused, nMicros);
	}
	Tell (m_nNotFiniteTold, m_Engine.GetNotFinite () + m_Engine.GetEffects ()->GetNotFinite (),
	      CBlackBox::KindNotFinite, nMicros);
}

void CMiniDexed::GetChunkParts (unsigned *pMicros)
{
	for (unsigned i = 0; i < ChunkParts; i++)
	{
		pMicros[i] = m_ChunkMaxParts[i];
	}
}

float CMiniDexed::GetOutputPeak (unsigned nChannel, bool bReset)
{
	if (nChannel >= m_nOutChannels) return -1.0f;
	float fPeak = m_fOutPeak[nChannel];
	if (bReset) m_fOutPeak[nChannel] = 0.0f;
	return fPeak;
}

unsigned CMiniDexed::GetChunkMax (unsigned nMode)
{
	if (nMode == 2)
	{
		unsigned nMicros = m_nChunkWindowMicros;
		m_nChunkWindowMicros = 0;

		return nMicros;
	}

	unsigned nMicros = m_nChunkMaxMicros;
	if (nMode == 1)
	{
		m_nChunkMaxMicros = 0;
	}

	return nMicros;
}
