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

#include "config.h"
#include "curves.h"
#include "tgparam.h"
#include "userinterface.h"
#include "midikeyboard.h"
#include "pckeyboard.h"
#include "gamepad.h"
#include "serialmididevice.h"
#include "venue_eq.h"
#include "click.h"
#include "recording.h"
#include <circle/timer.h>
#include <stdint.h>
#include <circle/types.h>
#include <circle/interrupt.h>
#include <circle/gpiomanager.h>
#include <circle/i2cmaster.h>
#include <circle/spimaster.h>
#include <circle/multicore.h>
#include <circle/sound/soundbasedevice.h>
#include "common.h"
#include "luaapi.h"
#include "synthengine.h"
#include "net/network.h"

class CHDMIOutput;
class CUSBOutput;

class CMiniDexed
#ifdef ARM_ALLOW_MULTI_CORE
:	public CMultiCoreSupport
#endif
{
public:
	// A TG's MIDI channel: 0-15, or these
	enum TChannel
	{
		Channels = 16,
		OmniMode = Channels,
		Disabled,
		ChannelUnknown
	};

	CMiniDexed (CConfig *pConfig, CInterruptSystem *pInterrupt,
		    CGPIOManager *pGPIOManager, CI2CMaster *pI2CMaster, CSPIMaster *pSPIMaster);
	~CMiniDexed (void) {}

	bool Initialize (void);

	void Process (bool bPlugAndPlayUpdated);

#ifdef ARM_ALLOW_MULTI_CORE
	void Run (unsigned nCore);
#endif

	unsigned GetToneGenerators (void) const { return m_nToneGenerators; }

	// The synthesizer itself (synthengine.h): the TGs, voices, effects,
	// curves and mixing
	CSynthEngine *GetEngine (void) { return &m_Engine; }
	CVenueEQ *GetVenueEQ (void) { return &m_VenueEQ; }
	CClick *GetClick (void) { return &m_Click; }

	void SetMIDIChannel (uint8_t uchChannel, unsigned nTG);

	// The panics: All Sound Off (CC 120), Reset All Controllers (121) and
	// All Notes Off (123) on the TGs of the message's channel, System
	// Reset (FF) on every TG; a TG whose channel is off takes them on any
	// channel. Taken by each MIDI device as a message
	// arrives (so that they work even if Lua is stuck), and by Lua for
	// the messages it plays (md_midi_panic). All Notes Off is ignored if
	// SetIgnoreAllNotesOff says so (a TG in omni mode takes it).
	// From a USB MIDI IRQ it may race the main loop's TG parameters:
	// Reset All Controllers' expression, say, overwritten by a volume Lua
	// is applying with the old one. Lua takes the panic afterwards too and
	// applies it again, which heals that; the panic's job is to silence.
	void Panic (const u8 *pMessage, size_t nLength);
	void SetIgnoreAllNotesOff (bool bIgnore) { m_bIgnoreAllNotesOff = bIgnore; }
	void SetNotesOffApart (unsigned nTG, bool bApart) { m_bNotesOffApart[nTG] = bApart; }	// (Lua gives it that TG)
	// The longest audio chunk so far, in microseconds; the time it may take
	// is ChunkSize / 2 frames. nMode 1: start again; 2: instead the longest
	// since the last such call, started again (the CPU guard's own)
	unsigned GetChunkMax (unsigned nMode);
	// Chunks the sound device had to fill with silence (an underrun: the
	// queue held less than a chunk), counted from the first chunk written
	// (circle-sound-underruns.diff)
	unsigned GetUnderruns (void);
	// Chunks written so far (the audio's heartbeat: the kernel feeds the
	// hardware watchdog only while it goes on)
	unsigned GetChunksDone (void) const	{ return m_nChunksDone; }
	// Chunks the sound device had no room for (lost: the audio was early)
	unsigned GetDropped (void) const { return m_nDropped; }
	// How the chunks' times are spread, since the start: how many took less than a tenth of
	// the time there is for one, less than two tenths... less than all of it; less than
	// one and a half of it; and more
	static const unsigned ChunkBins = 12;
	unsigned GetChunkTimes (unsigned nBin) const	{ return nBin < ChunkBins ? m_nChunkTimes[nBin] : 0; }
	// The DAC, as the sound started: -1 the device is not I2S, 0 no DAC
	// answered on I2C (none, or one with no I2C: a PCM5102A), 1 one did
	// (a PCM512x or WM8960, set up by its controller)
	int GetDAC (void) const { return m_nDAC; }

	// The sound device did not start: no sound (the null device instead)
	bool HasSoundFailed (void) const { return m_bSoundFailed; }
	// The output's peak in channel nChannel (channels from 0, the left: 2,
	// 8 with quad_dac_8chan, 1 when mono), the loudest sample (0..1 and
	// more: clipped) written since the last read with bReset; -1: no such
	// channel. A meter for one reader (the reset is the read's): a reset
	// that meets a chunk being written may lose that chunk's peak, or itself
	static const unsigned MaxOutChannels = 8;	// (quad_dac_8chan's)
	float GetOutputPeak (unsigned nChannel, bool bReset);
	// The second output, HDMI (md_audio_hdmi): nothing set if it does not
	// run (pInfo cleared by the caller)
	void GetHDMIInfo (md_output_info *pInfo);
	// The same of a USB audio interface (md_audio_usb), and its descriptors
	void GetUSBAudioInfo (md_output_info *pOutput, md_usb_audio_info *pInfo);
	unsigned GetUSBAudioDescriptors (void *pBuffer, unsigned nSize);
	// Before the USB host starts: it makes the driver, if the setting is on
	void StartUSBAudio (void);
	// The parts of that longest chunk (GetChunkMax's, until nMode 1), in
	// microseconds: core 1's TGs, core 2's, core 3's, then the mixing and
	// effects on core 1 (0 for a part not taken: one core). Read while
	// the audio runs: a diagnostic (tests/hw/load.sh)
	static const unsigned ChunkParts = 4;
	void GetChunkParts (unsigned *pMicros);
	CNetwork *GetNetwork (void) { return &m_Network; }

	// Recording the output (core/recording.h, notes/recording.md): the
	// recorder takes each chunk as mixed (core 1). A save mutes the output
	// (faded over a chunk; the notes play on, unheard), then runs a slice
	// at a time from the main loop (RecordSlice); at its end the TGs are
	// silenced and the output unmuted. With SetRecordAbortOnPanic, a
	// panic message (All Sound Off, All Notes Off, System Reset) as it
	// arrives aborts a save.
	CRecording *GetRecording (void)		{ return &m_Recording; }
	unsigned GetOutChannels (void) const	{ return m_nOutChannels; }
	unsigned GetSampleRate (void) const	{ return m_pConfig->GetSampleRate (); }
	int RecordSave (const char *pPath, CWavSave::TFormat Format, CWavSave::TBroadcast *pBroadcast);
	void RecordSlice (void);
	// The output faded out over a chunk, for good (a reboot)
	void MuteOutput (void)		{ m_bMuteOutput = true; }
	void SetRecordAbortOnPanic (bool bAbort) { m_bRecordAbortOnPanic = bAbort; }
	// The recorder's source: the output, or dry (the TGs' mix before the
	// effects, at the master volume: the stereo output only, as the 8-
	// channel output has no mix and the mono none of the effects). Whether
	// dry is what it records.
	bool SetRecordDry (bool bDry)	{ m_bRecordDry = bDry && m_nOutChannels == 2;
					  return m_bRecordDry; }
	static const unsigned RecordSliceMicros = 250000;	// a slice of a save, then a main-loop pass

private:
	bool SetupSoundQueue (void);	// m_pSoundDevice's queue and format; false: no memory
	void ProcessSound (void);	// a chunk, if the device has room for one
	void KickCores (void);
	void WaitCores (void);
	// Writes nFrames frames of nChannels interleaved samples to the sound
	// device, as 24-bit (no channel ends the chunk at 0: PCM510x auto-mute)
	void WriteOutput (const float *pSamples, unsigned nChannels, unsigned nFrames);
	// The chunk to the recorder, then muted (or faded) if a save asks
	void RecordAndMute (const float *pRecord, float *pSamples, unsigned nChannels,
			    unsigned nFrames, bool bSwapped);
	void SilenceTGs (void);

#ifdef ARM_ALLOW_MULTI_CORE
	enum TCoreStatus
	{
		CoreStatusInit,
		CoreStatusIdle,
		CoreStatusBusy
	};
#endif

private:
	CConfig *m_pConfig;

	CSynthEngine m_Engine;
	unsigned m_nToneGenerators;

	// SHARED: core 0 sets them, its interrupts read them (Panic); guard: atomic
	u8 m_uchMIDIChannel[CConfig::AllToneGenerators];
	bool m_bIgnoreAllNotesOff;
	bool m_bNotesOffApart[CConfig::AllToneGenerators] = { false };

	CUserInterface m_UI;

	CMIDIKeyboard *m_pMIDIKeyboard[CConfig::MaxUSBMIDIDevices];
	CPCKeyboard m_PCKeyboard[CPCKeyboard::MaxKeyboards];
	CGamePad m_GamePad[CGamePad::MaxPads];
	CSerialMIDIDevice m_SerialMIDI;
	bool m_bUseSerial;
	enum TSoundDevice { DevicePWM, DeviceI2S, DeviceHDMI, DeviceNull } m_Device;
	int m_nDAC;
	bool m_bSoundFailed;

	CSoundBaseDevice *m_pSoundDevice;
	bool m_bChannelsSwapped;
	unsigned m_nQueueSizeFrames;

	// Second outputs, each with the device's sound resampled to its own clock
	// (secondoutput.h). Made at boot; then core 1 writes them
	CHDMIOutput *m_pHDMISound;	// sound.also_hdmi (0 but on a multi-core Pi 1-4)
	[[maybe_unused]] CUSBOutput *m_pUSBSound;	// sound.also_usb (0 but on a Pi 4 or 5: elsewhere nothing reads it)

	// The sound device takes nothing (core 0 hangs with its interrupts
	// off): its DMA would play the last two chunks round and round, loud,
	// till the hardware watchdog restarts the Pi. Core 1 silences them.
	void CheckDevice (void);
	unsigned m_nWriteTicks = 0;		// (core 1's) the last chunk's
	unsigned m_nDeviceStuckTicks = 0;	// so long after it (set by Initialize; 0, one core: never)
	bool m_bDeviceStuck = false;

#ifdef ARM_ALLOW_MULTI_CORE
	// SHARED: core 1 says go (Busy), cores 2 and 3 done (Idle): the engine's buffers go over with it; guard: flag m_CoreStatus
	volatile TCoreStatus m_CoreStatus[CORES];
#endif

	// SHARED: cores 2 and 3 their TGs' time in this chunk, core 1 reads; guard: flag m_CoreStatus
	volatile unsigned m_nCoreMicros[4] = {};

	// SHARED: core 1 raises them, core 0 reads and resets them (a meter: one may be lost); guard: atomic
	volatile float m_fOutPeak[MaxOutChannels];

	// 2: stereo. 8: a Pi 5's quad DAC, 1: a Pi with one core; both have a TG on each channel, no effects,
	// no dry recording and no HDMI beside it
	unsigned m_nOutChannels;

	void ChunkDone (unsigned nStartTicks, const unsigned (&rParts)[ChunkParts]);
	// SHARED: core 1 counts, core 0 reads, and starts the longest again (a diagnostic: one may be lost); guard: atomic
	volatile unsigned m_nChunkMaxMicros;
	volatile unsigned m_nChunksDone;
	unsigned m_ChunkMaxParts[ChunkParts];
	volatile unsigned m_nChunkWindowMicros[2];	// (md_audio_chunk_max (2) and (3))
	volatile unsigned m_nChunkTimes[ChunkBins];

	// core 1's: what the black box was told of
	unsigned m_nLateTold, m_nRefusedTold, m_nNotFiniteTold;
	// GetUnderruns' and Process's boot mark: the device's count and the time at the first chunk
	// SHARED: core 1 sets them once, then that a chunk has been written, core 0 reads; guard: flag m_bWritten
	unsigned m_nUnderrunBase;
	u64 m_nFirstWriteTicks;
	volatile bool m_bWritten;

	bool m_bFirstMarked;			// (core 0's)
	volatile unsigned m_nDropped;		// SHARED: core 1 counts, core 0 reads (GetDropped); guard: atomic

	// The chunk mixed, and as written (core 1's; at most MaxChunkSize
	// samples in all its channels)
	float m_Mix[CConfig::MaxChunkSize];
	int32_t m_Out[CConfig::MaxChunkSize];

	CNetwork m_Network;

	CRecording m_Recording;
	volatile bool m_bMuteOutput;		// SHARED: core 0 sets it (a save, a reboot), core 1 reads it; guard: atomic
	float m_fMuteGain;			// core 1's: the gain at the last chunk's end
	volatile bool m_bRecordAbortOnPanic;	// SHARED: core 0 sets it, its interrupts read it (Panic); guard: atomic
	CVenueEQ m_VenueEQ;			// (after the recorder: audio/venue_eq.h)
	CClick m_Click;				// (after that: audio/click.h)
	volatile bool m_bRecordDry;		// SHARED: core 0 sets it, core 1 reads it; guard: atomic
	float m_Dry[CConfig::MaxChunkSize];	// the dry mix, when recorded
};

#endif
