//
// savewriter.cpp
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
#include "savewriter.h"

CSaveWriter::CSaveWriter (void)
:	m_bNote (false),
	m_Phase (PhaseReserve),
	m_nWrites (0)
{
}

int CSaveWriter::Begin (const char *pPath, const float *pPiece0, size_t nFrames0, const float *pPiece1, size_t nFrames1,
			unsigned nChannels, unsigned nSampleRate, CWavSave::TFormat Format,
			uint8_t *pStaging, size_t nStagingBytes, const CWavSave::TBroadcast *pBroadcast)
{
	if (   pPath == 0 || !m_Note.SetVolume (pPath)
	    || !m_Wav.Begin (pPiece0, nFrames0, pPiece1, nFrames1, nChannels, nSampleRate, Format,
			     pStaging, nStagingBytes, pBroadcast, true))
	{
		return ErrorFormat;
	}
	m_Phase = PhaseReserve;
	m_nWrites = 0;
	// (without one the save goes on: it is all there is of what was recorded, and only a power cut would tell. An
	// earlier recording's note, which no mend has ended, is left as it is)
	m_bNote = m_Note.Make (pPath) == 0;
	const FRESULT r = m_File.Open (pPath, m_Wav.GetWriteBytes ());
	if (r != FR_OK)
	{
		RemoveNote ();
		return -(int) r;
	}

	return 0;
}

// STEPS: 1 the note and the room, 2 a header of 0 frames and the first sound, 3 the folder has the file's size, 4 sound, and now and then the header, 5 the header with all of it, closed, 6 the note goes; cut after 3: Mend at the next start, before: an empty file; retry: a new save, what was recorded is kept
// CRITICAL (transaction): a save said done with a write missing; held by: each write and the close looked at; the note goes last
int CSaveWriter::Step (void)
{
	int r;
	switch (m_Phase)
	{
	case PhaseReserve:
		r = m_File.Reserve ();
		if (r < 0)
		{
			return Fail (r);
		}
		if (r > 0)
		{
			m_Phase = PhaseFirst;
		}
		return 1;

	case PhaseFirst:			// (the folder told after it: what was on the card is never taken for sound)
		if (m_Wav.Step (&m_File) < 0)
		{
			return Fail (ErrorWrite);
		}
		r = m_File.Sync ();
		if (r != FR_OK)
		{
			return Fail (-r);
		}
		m_Phase = PhaseWrite;
		return Header () ? 1 : Fail (ErrorWrite);

	case PhaseWrite:
		break;
	}

	if (m_Wav.GetBytesDone () < m_Wav.GetWriteBytes ())
	{
		if (m_Wav.Step (&m_File) < 0 || (++m_nWrites >= HeaderEvery && !Header ()))
		{
			return Fail (ErrorWrite);
		}
		return 1;
	}
	if (!Header ())
	{
		return Fail (ErrorWrite);
	}
	const FRESULT nClosed = m_File.Close ();
	if (nClosed != FR_OK)
	{
		return -(int) nClosed;		// (its note stays, for the next start)
	}
	RemoveNote ();

	return 0;
}

bool CSaveWriter::Header (void)
{
	m_nWrites = 0;
	return m_File.WriteStart (m_Wav.HeaderSoFar (), CWavSave::HeaderBytes);
}

int CSaveWriter::Abort (void)
{
	const FRESULT r = m_File.Abort ();
	if (r == FR_OK)
	{
		RemoveNote ();
	}

	return -(int) r;
}

void CSaveWriter::RemoveNote (void)
{
	if (m_bNote)
	{
		m_Note.Remove ();
		m_bNote = false;
	}
}
