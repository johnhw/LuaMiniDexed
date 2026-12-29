//
// recorder.h
//
// The output recorded to RAM as it is played (notes/recording.md): the
// audio core copies each chunk of the mix, as floats, into one buffer that
// the main loop set aside. Two modes: once (from the start until stopped
// or full) and loop (always the last N frames, wrapping round).
//
// MiniDexed - Dexed FM synthesizer for bare metal Raspberry Pi
// Copyright (C) 2026  The MiniDexed Team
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
#ifndef _recorder_h
#define _recorder_h

#include <stddef.h>
#include <stdint.h>

class CRecorder
{
public:
	enum TState
	{
		StateIdle,		// nothing held (or what was held is forgotten)
		StateRecording,
		StateFull,		// once: the buffer filled, recording stopped by itself
		StateStopped,		// stopped: what is held can be saved
		StateUnknown
	};

	// pfnMicros: a microsecond clock, if the audio core (Write) is not the
	// main loop's: a stop then waits for it (0: they never overlap)
	CRecorder (unsigned (*pfnMicros) (void) = 0);
	~CRecorder (void);

	// The main loop's (core 0). The buffer: pBuffer of nFrames frames of
	// nChannels floats, the caller's, kept until SetBuffer again. Only while
	// not recording; what was held is forgotten.
	void SetBuffer (float *pBuffer, size_t nFrames, unsigned nChannels);
	size_t GetCapacity (void) const		{ return m_nCapacity; }
	unsigned GetChannels (void) const	{ return m_nChannels; }

	// bLoop: keep the last nFrames (loop) or stop when nFrames are held
	// (once); nFrames 0 or over the capacity: the capacity. Only while not
	// recording; what was held is forgotten.
	bool Configure (bool bLoop, size_t nFrames);
	bool IsLoop (void) const		{ return m_bLoop; }
	size_t GetLimit (void) const		{ return m_nLimit; }

	// From empty (stopped first, if recording). false if there is no buffer.
	bool Start (void);
	// Stops recording; what is held stays (StateStopped, or StateFull as it
	// was). The audio core may be inside Write: waits for it to take the
	// stop, at most StopWaitMicros (an audio core that has stopped).
	void Stop (void);
	static const unsigned StopWaitMicros = 50000;
	// Forgets what is held (StateIdle), and stops recording.
	void Clear (void);

	TState GetState (void) const;
	// The frames held, and recorded since Start (loop: more than are held)
	size_t GetFrames (void) const;
	uint64_t GetTotalFrames (void) const;
	unsigned GetClips (void) const		{ return m_nClips; }	// samples over full scale
	float GetPeak (void) const		{ return m_fPeak; }

	// What is held, in order: at most two pieces (loop: the older end of
	// the buffer, then its start). nPiece 0 or 1; false if there is none.
	// Only when not recording.
	bool GetPiece (unsigned nPiece, const float **ppSamples, size_t *pFrames) const;
	// When what is held began: its first frame, counted in frames since
	// the first Write (every chunk is written, recording or not: the
	// session's clock). Only when not recording.
	uint64_t GetHeldStart (void) const;
	uint64_t GetStartClock (void) const	{ return m_nStartClock; }	// (its first frame on that clock)
	uint64_t GetClock (void) const		{ return m_nClock; }	// (frames so far)

	// What a loop holds, while it goes on (core/takewriter.h). Frames are counted from Start, as
	// GetTotalFrames has them. GetSpan: those there from nFrame on, up to nMost, as far as they lie
	// together; how many (0: none yet). They are good if Holds (nFrame) is still true after they were
	// read: the audio core goes on writing, MostWrite frames at a time, over the oldest
	size_t GetSpan (uint64_t nFrame, size_t nMost, const float **ppSamples) const;
	bool Holds (uint64_t nFrame) const;
	static const unsigned MostWrite = 4096;
	// The peak and the clips counted from the next chunk on, as a new take begins
	void ResetPeak (void)			{ m_bResetPeak = true; }

	// The audio core's: a chunk of the mix, interleaved, nChannels as the
	// buffer's (else nothing is recorded). bSwapped: the left and right of
	// a stereo chunk were swapped for the DAC (CConfig's ChannelsSwapped):
	// they are put back, so the file has them as they are meant.
	void Write (const float *pSamples, unsigned nChannels, unsigned nFrames, bool bSwapped);
	// The audio core's, after each Write of nFrames: the time now
	// (nMicros, a free-running microsecond clock, wrapping at 2^32) against
	// the clock (the frames through Write: where the next chunk begins).
	void Stamp (unsigned nMicros, unsigned nFrames);

	// The main loop's: a time on that microsecond clock (an event's arrival)
	// as a frame on the session's clock (GetClock, GetHeldStart). An event
	// that comes after a stamp is played from the next chunk, which begins
	// at the stamp's frame: the frame is that, plus the time since the
	// stamp at nRate (at most a chunk), less half a chunk, so the event is
	// within half a chunk of where its sound begins. One before the stamp
	// (Lua was busy) is that much earlier. -1 if no stamp yet.
	double ClockAt (unsigned nMicros, unsigned nRate) const;

private:
	unsigned (*m_pfnMicros) (void);
	float *m_pBuffer;
	size_t m_nCapacity;			// frames
	unsigned m_nChannels;
	bool m_bLoop;
	size_t m_nLimit;			// frames: once, the most; loop, the length

	// SHARED: core 0 sets it, and all above it before it, core 1 reads it at each Write; guard: flag m_bRun
	volatile bool m_bRun;
	// SHARED: core 1 says that it has seen a stop, and is in no Write; core 0 clears it to ask; guard: flag m_bAcked
	volatile bool m_bAcked;
	// SHARED: core 1's while it records, else core 0's; the samples up to m_nTotal are there; guard: flag m_nTotal
	volatile TState m_State;
	volatile uint64_t m_nTotal;		// frames written since Start
	volatile unsigned m_nClips;
	volatile float m_fPeak;
	volatile bool m_bResetPeak;		// the main loop asks, the audio core does it
	volatile uint64_t m_nClock;		// the audio core's alone: frames through Write
	volatile uint64_t m_nStartClock;	// the clock at the recording's first frame

	// SHARED: core 1 writes the last stamp, core 0 and its interrupts read it, again if the count (odd meanwhile) has moved; guard: flag m_nStampSeq
	volatile unsigned m_nStampSeq;
	volatile uint64_t m_nStampClock;
	volatile unsigned m_nStampMicros;
	volatile unsigned m_nStampFrames;
};

#endif
