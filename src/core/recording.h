//
// recording.h
//
// Recording the output (notes/recording.md): the recorder's memory, and
// the save to a WAV file a slice at a time from the main loop, with the
// sound muted (CMiniDexed). What to record, when, where to and in which
// format are Lua's (record.lua); this does what it is told and says how
// it went.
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
#include "bulkfile.h"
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
	static const int ErrorFormat = -102;	// over WAV's 4 GB, or a bad argument
	static const int ErrorMemory = -103;	// no staging buffer
	static const int ErrorWrite = -104;	// a write to the device failed

	static const size_t StagingBytes = 2 * 1024 * 1024;	// a write's (2 MB: 130-170 ms)

	CRecording (void);

	CRecorder *GetRecorder (void)		{ return &m_Recorder; }
	CEventLog *GetEventLog (void)		{ return &m_EventLog; }	// (what the TGs were given)

	// The memory for nFrames frames of nChannels, leaving nReserveBytes of
	// the heap free for everything else; less if there is not that much.
	// The block is kept for the kernel's life (Circle's heap does not take
	// blocks this large back): one large enough already is used again, a
	// larger one is a new block (the old is lost). Only while not
	// recording or saving. The frames given (0: none).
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

	bool IsSaving (void) const		{ return m_Save == SaveRunning; }
	TSave GetSave (void) const		{ return m_Save; }
	const char *GetSavePath (void) const	{ return m_File.GetPath (); }
	int GetSaveError (void) const		{ return m_nSaveError; }
	uint64_t GetSaveDone (void) const	{ return m_WavSave.GetBytesDone (); }
	uint64_t GetSaveTotal (void) const	{ return m_WavSave.GetWriteBytes (); }
	unsigned GetSaveClips (void) const	{ return m_WavSave.GetClips (); }
	unsigned GetSaveRuns (void) const	{ return m_nSaveRuns; }
	uint64_t GetSaveReserved (void) const	{ return m_File.GetReserved (); }	// (the file's space so far)
	unsigned GetSaveMicros (void) const	{ return m_nSaveMicros; }

private:
	void EndSave (TSave Result, int nError);

private:
	CRecorder m_Recorder;
	CEventLog m_EventLog;
	float *m_pBuffer;			// Allocate's
	size_t m_nBufferBytes;

	CWavSave m_WavSave;
	CBulkFile m_File;
	uint8_t *m_pStaging;			// Allocate's (made once, kept)
	volatile TSave m_Save;
	volatile bool m_bAbort;			// RequestAbort (any context); the main loop clears it
	int m_nSaveError;
	unsigned m_nSaveRuns;
	unsigned m_nSaveStart;
	unsigned m_nSaveMicros;
};

#endif
