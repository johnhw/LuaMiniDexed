//
// takewriter.h
//
// A recording written to its file while it is played, and while it goes on (record.save = "background";
// notes/recording.md): from the recorder's loop, which holds the last moments, to a CGrowFile, a small piece at
// a time. A task of its own calls Step (CRecording), so the notes and the sound go on while the card is busy; the
// loop bridges the card's pauses.
//
// The file says every HeaderSeconds, sooner at first, how much of it is sound. So it plays up to there whatever happens: the power
// goes, the drive is pulled out, the card fails. A note beside it (UnfinishedName, at the volume's root) names it
// while it is written, for Mend at the next start.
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
#ifndef _takewriter_h
#define _takewriter_h

#include "growfile.h"
#include "recorder.h"
#include "wavsave.h"

class CTakeWriter
{
public:
	enum TState { StateNone, StateRunning, StateDone, StateFailed, StateAborted };

	// Why it ended before it was asked to (StateDone), or failed: FatFs's FRESULT negated, or these. As
	// CRecording's errors, which begin at -100
	static const int ErrorNothing = -100;	// ended before it had a frame
	static const int ErrorWrite = -104;	// a write failed
	static const int ErrorSlow = -105;	// Done: the loop came round first; the file has all up to there
	static const int ErrorLength = -106;	// Done: WAV's 4 GB; the next frame is another file's
	static const int ErrorRoom = -(int) FR_DENIED;	// Done: the volume is full
	static const int ErrorUnmended = -107;	// Failed: the volume has a note of an earlier take that no mend has ended

	static const uint64_t Open = ~0ull;	// (nTo: the end is not known)
	static const unsigned PieceBytes = 0x10000;	// a write: 5 ms of a card's time. USB sends as much at once
	static const uint64_t LowBytes = 4 << 20;	// so much is laid out ahead at least,
	static const uint64_t HighBytes = 16 << 20;	// and then up to this
	static const unsigned HeaderSeconds = 10;
	static const char UnfinishedName[];

	CTakeWriter (CRecorder *pRecorder);
	~CTakeWriter (void);

	// The main loop's. A file for the frames nFrom to nTo (Open: until EndAt) of the recorder, which has to be a
	// loop. 0, or an error; what the card says comes later. pBroadcast is copied, its time reference as given
	int Begin (const char *pPath, CWavSave::TFormat Format, unsigned nChannels, unsigned nSampleRate,
		   uint64_t nFrom, uint64_t nTo, const CWavSave::TBroadcast *pBroadcast);
	void EndAt (uint64_t nTo);
	void Abort (void)			{ m_bAbort = true; }	// (its file is removed)
	// Instead of a take: the file that was being written on this volume ("SD:") when the power went, cut to
	// what its header says; removed if there is nothing in it. GetPath, GetRate and GetFrames say which, and how much.
	// StateNone: there is nothing to mend. StateFailed: the card failed, and the note stays for another try
	int BeginMend (const char *pVolume);

	// The task's: a piece of work. False: nothing to do for a moment. Step in Step (two tasks) does nothing
	bool Step (void);
	bool IsInStep (void) const		{ return m_bInStep; }

	TState GetState (void) const		{ return m_State; }
	bool IsRunning (void) const		{ return m_State == StateRunning; }
	bool IsMend (void) const		{ return m_bMend; }
	bool IsOnCard (void) const		{ return m_Unfinished[0] == 'S' && m_Unfinished[1] == 'D'; }
	int GetError (void) const		{ return m_nError; }	// (StateAborted: its file could not be removed)
	const char *GetPath (void) const	{ return m_Path; }
	unsigned GetRate (void) const		{ return m_nRate; }
	uint64_t GetFrom (void) const		{ return m_nFrom; }
	uint64_t GetFrames (void) const		{ return m_nPos - m_nFrom; }	// (written)
	// What the file plays: all once it is done
	uint64_t GetGoodFrames (void) const	{ return m_nSaid; }
	uint64_t GetBytes (void) const		{ return CWavSave::HeaderBytes + GetFrames () * m_nFrameBytes; }
	uint64_t GetBytesAsked (void) const;	// (0: the end is not known)
	unsigned GetClips (void) const		{ return m_Wav.GetClips (); }

private:
	bool Work (void);
	bool Fail (int nError);
	bool Finish (int nError);
	bool Header (uint64_t nFrames);
	bool WritePiece (size_t nFrames);
	bool Mend (void);
	bool EndMend (int r, TState State);
	int Discard (void);			// its file, then its note; -FRESULT: the file is there still, and the note
	int MakeNote (void);			// 0, or an error: then there is none of this take's
	int RemoveNote (void);			// FR_OK, also if there was none

private:
	CRecorder *m_pRecorder;
	CGrowFile m_File;
	CWavSave m_Wav;
	CWavSave::TBroadcast m_Broadcast;
	CWavSave::TFormat m_Format;
	unsigned m_nChannels;
	unsigned m_nRate;
	unsigned m_nFrameBytes;
	char m_Path[CGrowFile::MaxPath];
	char m_Unfinished[40];

	uint8_t *m_pMemory;
	uint8_t *m_pPiece;			// PieceBytes, on a boundary of as many: DMA takes it as it is

	// SHARED: the main loop begins, ends and aborts, the task writes and says that it is done, last of all; guard: no yield
	volatile TState m_State;
	volatile bool m_bAbort;
	volatile uint64_t m_nTo;

	bool m_bMend;
	bool m_bInStep;
	enum TPhase { PhaseOpen, PhaseLay, PhaseWrite } m_Phase;
	bool m_bLaying;				// (from LowBytes up to HighBytes)
	int m_nError;
	uint64_t m_nFrom;
	uint64_t m_nPos;			// the next frame
	uint64_t m_nMost;			// the frame at which WAV's 4 GB are full
	uint64_t m_nSaid;			// frames, as the header has them
};

#endif
