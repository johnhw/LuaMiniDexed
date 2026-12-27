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
#include "driftresampler.h"
#include "venue_eq.h"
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
	void GetHDMIInfo (md_hdmi_info *pInfo);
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

	u8 m_uchMIDIChannel[CConfig::AllToneGenerators];	// for the panics
	bool m_bIgnoreAllNotesOff;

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

	// The second output (sound.also_hdmi): the device's sound resampled
	// to HDMI's clock (notes/hdmi.md). Made at boot; then core 1
	// writes it and owns the resampler and the buffers, and publishes the
	// counts (volatile, each a word) that core 0 reads (GetHDMIInfo)
	static const unsigned HDMIChunkSize = 2 * CDriftResampler::DMAFrames;	// samples
	static const unsigned HDMIMaxOut = CDriftResampler::MaxOut (CConfig::MaxChunkSize / 2);
	void WriteHDMI (const float *pStereo, unsigned nFrames);
	CHDMIOutput *m_pHDMISound;		// (0 but on a multi-core Pi 1-4)
	CDriftResampler m_HDMIDrift;
	float m_HDMIResampled[HDMIMaxOut * CDriftResampler::Channels];
	int32_t m_HDMIOut[HDMIMaxOut * CDriftResampler::Channels];
	volatile unsigned m_nHDMIFill;		// the frames queued at the last write
	volatile unsigned m_nHDMIFillAvg;	// m_HDMIDrift's, as published
	volatile int m_nHDMIPPM;
	volatile unsigned m_nHDMIDry;		// m_HDMIDrift's DrySpells ()
	volatile unsigned m_nHDMIRefused;	// writes the queue had no room for

	// The sound device takes nothing (core 0 hangs with its interrupts
	// off): its DMA would play the last two chunks round and round, loud,
	// till the hardware watchdog restarts the Pi. Core 1 silences them.
	void CheckDevice (void);
	unsigned m_nWriteTicks = 0;		// (core 1's) the last chunk's
	unsigned m_nDeviceStuckTicks = 0;	// so long after it (set by Initialize; 0, one core: never)
	bool m_bDeviceStuck = false;

#ifdef ARM_ALLOW_MULTI_CORE
	volatile TCoreStatus m_CoreStatus[CORES];
#endif
	volatile unsigned m_nCoreMicros[4] = {};	// core 2's and 3's TGs, this chunk

	// GetOutputPeak's: core 1 raises them as it writes, core 0 reads and
	// resets them (no lock: a meter)
	volatile float m_fOutPeak[MaxOutChannels];
	// 2: stereo. 8: a Pi 5's quad DAC, 1: a Pi with one core; both have a TG on each channel, no effects,
	// no dry recording and no HDMI beside it
	unsigned m_nOutChannels;

	void ChunkDone (unsigned nStartTicks, const unsigned (&rParts)[ChunkParts]);
	volatile unsigned m_nChunkMaxMicros;
	volatile unsigned m_nChunksDone;
	unsigned m_ChunkMaxParts[ChunkParts];
	volatile unsigned m_nChunkWindowMicros;
	volatile unsigned m_nChunkTimes[ChunkBins];	// core 1 counts, core 0 reads
	// core 1's: what the black box was told of
	unsigned m_nLateTold, m_nRefusedTold, m_nNotFiniteTold;
	// GetUnderruns: the device's count at the first chunk, set once by
	// core 1 before m_bWritten (a barrier between), read by core 0
	volatile unsigned m_nUnderrunBase;
	volatile bool m_bWritten;		// a chunk has been written
	// core 1's (as m_nUnderrunBase); core 0 makes the boot mark (Process)
	u64 m_nFirstWriteTicks;
	bool m_bFirstMarked;			// (core 0's)
	volatile unsigned m_nDropped;		// GetDropped (core 1 counts)

	// The chunk mixed, and as written (core 1's; at most MaxChunkSize
	// samples in all its channels)
	float m_Mix[CConfig::MaxChunkSize];
	int32_t m_Out[CConfig::MaxChunkSize];

	CNetwork m_Network;

	CRecording m_Recording;
	volatile bool m_bMuteOutput;		// core 0 sets it (a save, a reboot), core 1 reads it
	float m_fMuteGain;			// core 1's: the gain at the last chunk's end
	volatile bool m_bRecordAbortOnPanic;	// core 0 sets it, Panic reads it (any context)
	CVenueEQ m_VenueEQ;			// (after the recorder: audio/venue_eq.h)
	volatile bool m_bRecordDry;		// core 0 sets it, core 1 reads it
	float m_Dry[CConfig::MaxChunkSize];	// the dry mix, when recorded
};

#endif
