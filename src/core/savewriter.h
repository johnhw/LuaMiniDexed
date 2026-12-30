//
// savewriter.h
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
// What the recorder holds, written to a WAV file with the sound muted (record.save = "stop"), so that a power cut
// leaves as much as was written: a note names the file (takenote.h), the header says 0 frames until there are some
// and then how many, and the note goes last. CTakeWriter::Mend does the rest at the next start, as for a take.
//
#ifndef _savewriter_h
#define _savewriter_h

#include "takenote.h"
#include "wavsave.h"
#include "bulkfile.h"
#include <stddef.h>
#include <stdint.h>

class CSaveWriter
{
public:
	static const int ErrorFormat = -102;	// over WAV's 4 GB, or a bad argument
	static const int ErrorWrite = -104;	// a write to the device failed
	static const unsigned HeaderEvery = 4;	// writes: of 2 MB each, about 0.6 s

	CSaveWriter (void);

	// The sound in two pieces (CRecorder::GetPiece), the memory for a write: both the caller's, until it has ended.
	// 0, or an error (-FRESULT or the above; there is no file then)
	int Begin (const char *pPath, const float *pPiece0, size_t nFrames0, const float *pPiece1, size_t nFrames1,
		   unsigned nChannels, unsigned nSampleRate, CWavSave::TFormat Format,
		   uint8_t *pStaging, size_t nStagingBytes, const CWavSave::TBroadcast *pBroadcast);
	// 1 more to do, 0 all of it is there, or an error: then the file has gone again
	int Step (void);
	// The file closed and removed. An error (-FRESULT): it is there still, and its note
	int Abort (void);

	const CBulkFile &File (void) const	{ return m_File; }
	const CWavSave &Wav (void) const	{ return m_Wav; }

private:
	int Fail (int nError)			{ Abort (); return nError; }
	bool Header (void);			// it says how many frames are there
	void RemoveNote (void);

private:
	CTakeNote m_Note;
	bool m_bNote;				// (there is one, and it is this file's)
	CBulkFile m_File;
	CWavSave m_Wav;
	enum TPhase { PhaseReserve, PhaseFirst, PhaseWrite } m_Phase;
	unsigned m_nWrites;			// since the header
};

#endif
