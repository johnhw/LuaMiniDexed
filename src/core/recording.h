//
// recording.h
//
// Recording the output (notes/recording.md): the recorder's memory, and
// the save to a WAV file a slice at a time from the main loop, with the
// sound muted (CMiniDexed). What to record, when, where to and in which
// format are Lua's (record.lua); this does what it is told and says how
// it went.
//
// Or in the background (CTakeWriter): from a loop that goes on, by a task beside the
// main loop. Nothing is muted. One of the two at a time.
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
#ifndef _recording_h
#define _recording_h

#include "recorder.h"
#include "eventlog.h"
#include "wavsave.h"
#include "savewriter.h"
#include "takewriter.h"
#include <stddef.h>
#include <stdint.h>

class CRecording
{
public:
	enum TSave
	{
		SaveNone,		// none yet
		SaveRunning,
		SaveDone,
		SaveFailed,		// GetSaveError says why
		SaveAborted
	};

	// Errors (GetSaveError, BeginSave): FatFs's FRESULT negated, or these
	static const int ErrorNothing = -100;	// nothing recorded
	static const int ErrorBusy = -101;	// a save is running
	static const int ErrorFormat = CSaveWriter::ErrorFormat;	// over WAV's 4 GB, or a bad argument
	static const int ErrorMemory = -103;	// no staging buffer
	static const int ErrorWrite = CSaveWriter::ErrorWrite;	// a write to the device failed

	static const size_t StagingBytes = 2 * 1024 * 1024;	// a write's (2 MB: 130-170 ms)

	CRecording (void);

	CRecorder *GetRecorder (void)		{ return &m_Recorder; }
	CEventLog *GetEventLog (void)		{ return &m_EventLog; }	// (what the TGs were given)

	// The memory for nFrames frames of nChannels, out of that for large
	// blocks (CArena::Large), leaving nReserveBytes of it for others; less
	// if there is not that much. 0 frames: what it had is given back. Only
	// while not recording or saving. The frames given (0: none). ThirdForOthers: a third of it all
	// stays for them, what they have by now counted.
	static const size_t ThirdForOthers = (size_t) -1;
	size_t Allocate (unsigned nChannels, size_t nFrames, size_t nReserveBytes);

	// Begins writing what the recorder holds (it is stopped first) to
	// pPath. 0, or an error (the file is not made).
	// pBroadcast: the file's bext chunk, its time reference filled in here
	// (the recorder's clock at what is held's first frame)
	int BeginSave (const char *pPath, CWavSave::TFormat Format, unsigned nSampleRate,
		       CWavSave::TBroadcast *pBroadcast);
	// The save's next writes, for about nMicros (each is a whole write of
	// up to StagingBytes); true while it runs
	bool Slice (unsigned nMicros);
	// Asks the save to stop and its file to be removed (any context: a
	// panic from a USB IRQ); taken at the next write
	void RequestAbort (void)		{ m_bAbort = true; }

	// In the background: the frames nFrom to nTo (CTakeWriter::Open: until GetTake ()->EndAt) of the
	// recorder, a loop. 0, or an error (CTakeWriter's are these)
	int BeginTake (const char *pPath, CWavSave::TFormat Format, unsigned nSampleRate,
		       uint64_t nFrom, uint64_t nTo, CWavSave::TBroadcast *pBroadcast);
	int BeginMend (const char *pVolume);
	CTakeWriter *GetTake (void)		{ return &m_Take; }
	bool IsBackground (void) const		{ return m_bBackground; }	// (the last begun)
	// The task's: a piece of it; false: nothing to do for a moment. (Tests call it too)
	bool TakeStep (void)			{ return m_Take.Step (); }

	bool IsSaving (void) const		{ return m_Save == SaveRunning; }	// (with the sound muted)
	bool IsReading (void) const		{ return IsSaving () || (m_Take.IsRunning () && !m_Take.IsMend ()); }
	bool IsBusy (void) const		{ return IsSaving () || m_Take.IsRunning (); }
	TSave GetSave (void) const		{ return m_Save; }
	const char *GetSavePath (void) const	{ return m_Writer.File ().GetPath (); }
	int GetSaveError (void) const		{ return m_nSaveError; }
	uint64_t GetSaveDone (void) const	{ return m_Writer.Wav ().GetBytesDone (); }
	uint64_t GetSaveTotal (void) const	{ return m_Writer.Wav ().GetWriteBytes (); }
	unsigned GetSaveClips (void) const	{ return m_Writer.Wav ().GetClips (); }
	unsigned GetSaveRuns (void) const	{ return m_nSaveRuns; }
	uint64_t GetSaveReserved (void) const	{ return m_Writer.File ().GetReserved (); }	// (the file's space so far)
	unsigned GetSaveMicros (void) const	{ return m_nSaveMicros; }

private:
	void EndSave (TSave Result, int nError);
	int BeginTask (void);

private:
	CRecorder m_Recorder;
	CEventLog m_EventLog;
	float *m_pBuffer;			// Allocate's
	size_t m_nBufferBytes;

	CSaveWriter m_Writer;
	CTakeWriter m_Take;
	bool m_bBackground;
	bool m_bTask;				// (it was started)
	uint8_t *m_pStaging;			// Allocate's (made once, kept)
	// SHARED: core 0's; an interrupt reads whether a save runs, and asks for its end (Panic); guard: atomic
	volatile TSave m_Save;
	volatile bool m_bAbort;
	int m_nSaveError;
	unsigned m_nSaveRuns;
	unsigned m_nSaveStart;
	unsigned m_nSaveMicros;
};

#endif
