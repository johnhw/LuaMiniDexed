//
// recording.cpp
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
#include "recording.h"
#include "arena.h"
#include "net/ftpworker.h"
#include <circle/timer.h>
#include <circle/logger.h>
#include <circle/synchronize.h>
#include <circle/sched/scheduler.h>
#include <circle/sched/task.h>
#include <new>

LOGMODULE ("recording");

static unsigned Micros (void)
{
	return CTimer::GetClockTicks ();
}

CRecording::CRecording (void)
:
#ifdef ARM_ALLOW_MULTI_CORE
	m_Recorder (Micros),
#endif
	m_pBuffer (0),
	m_nBufferBytes (0),
	m_Take (&m_Recorder),
	m_bBackground (false),
	m_bTask (false),
	m_pStaging (0),
	m_Save (SaveNone),
	m_bAbort (false),
	m_nSaveError (0),
	m_nSaveRuns (0),
	m_nSaveStart (0),
	m_nSaveMicros (0)
{
}

size_t CRecording::Allocate (unsigned nChannels, size_t nFrames, size_t nReserveBytes)
{
	if (   m_Recorder.GetState () == CRecorder::StateRecording || IsReading ()
	    || nChannels == 0)
	{
		return m_Recorder.GetCapacity ();
	}
	m_Recorder.Clear ();

	// The save's, before the big block takes the room: a save needs no more
	if (m_pStaging == 0 && nFrames != 0)
	{
		m_pStaging = new (std::nothrow) uint8_t[StagingBytes];
	}

	// The block there, if it is the size; else it goes back (the recorder is stopped, and
	// the audio core has seen it), and one is taken, as large as there is room for
	const size_t nFrameBytes = nChannels * sizeof (float);
	// (no more than a WAV file can hold: it could not be saved. A Pi 5 may have the memory)
	const size_t nMost = CWavSave::MostFrames (nChannels);
	if (nFrames > nMost) nFrames = nMost;
	size_t nWant = nFrames * nFrameBytes;
	if (nWant != m_nBufferBytes)
	{
		CArena &rArena = CArena::Large ();
		m_Recorder.SetBuffer (0, 0, 0);
		rArena.Free (m_pBuffer);
		m_nBufferBytes = 0;
		// (a third for others: less what they have by now)
		if (nReserveBytes == ThirdForOthers)
		{
			const size_t nThird = rArena.GetSize () / 3, nTheirs = rArena.GetSize () - rArena.GetFree ();
			nReserveBytes = nThird > nTheirs ? nThird - nTheirs : 0;
		}
		// (and less what is free beside the largest block, which is theirs already)
		const size_t nLargest = rArena.GetLargest (), nBeside = rArena.GetFree () - nLargest;
		nReserveBytes = nReserveBytes > nBeside ? nReserveBytes - nBeside : 0;
		const size_t nRoom = nLargest > nReserveBytes ? nLargest - nReserveBytes : 0;
		if (nWant > nRoom)
		{
			nWant = nRoom / nFrameBytes * nFrameBytes;
		}
		m_pBuffer = (float *) rArena.Allocate (nWant);
		if (m_pBuffer != 0)
		{
			m_nBufferBytes = nWant;
			LOGNOTE ("%u MB for recording", (unsigned) (nWant >> 20));
		}
		else if (nFrames != 0)
		{
			LOGWARN ("No memory for %u MB", (unsigned) (nFrames * nFrameBytes >> 20));
		}
	}
	m_Recorder.SetBuffer (m_pBuffer, m_nBufferBytes / nFrameBytes, nChannels);

	return m_Recorder.GetCapacity ();
}

int CRecording::BeginSave (const char *pPath, CWavSave::TFormat Format, unsigned nSampleRate,
			     CWavSave::TBroadcast *pBroadcast)
{
	if (IsBusy ())
	{
		return ErrorBusy;
	}
	if (pPath == 0 || Format >= CWavSave::FormatUnknown)
	{
		return ErrorFormat;
	}
	m_Recorder.Stop ();
	const float *p0 = 0, *p1 = 0;
	size_t n0 = 0, n1 = 0;
	if (!m_Recorder.GetPiece (0, &p0, &n0))
	{
		return ErrorNothing;
	}
	m_Recorder.GetPiece (1, &p1, &n1);

	if (m_pStaging == 0)
	{
		return ErrorMemory;
	}
	pBroadcast->nTimeReference = m_Recorder.GetHeldStart ();
	m_nSaveStart = Micros ();
	const int nResult = m_Writer.Begin (pPath, p0, n0, p1, n1, m_Recorder.GetChannels (), nSampleRate, Format,
					    m_pStaging, StagingBytes, pBroadcast);
	if (nResult != 0)
	{
		return nResult;
	}
	m_nSaveRuns = 0;			// (known once the space is reserved: Slice)
	m_nSaveError = 0;
	m_nSaveMicros = 0;
	m_bAbort = false;
	m_bBackground = false;
	DataMemBarrier ();
	m_Save = SaveRunning;

	return 0;
}

// Writes the takes, for good once one was begun. The card's and USB's drivers give way to the main loop as they
// wait. With the SD card it steps aside while Lua is at work with files, as FTP's does (CWithCard); a USB drive
// has a lock of its own, and nobody waits for it
#ifndef HOST_KERNEL
class CTakeTask : public CTask
{
public:
	CTakeTask (CRecording *pRecording) : m_pRecording (pRecording) { SetName ("recording"); }

	void Run (void)
	{
		while (true)
		{
			CTakeWriter *pTake = m_pRecording->GetTake ();
			bool bMore = false;
			if (pTake->IsRunning ())
			{
				if (pTake->IsOnCard ())
				{
					CFTPWorker::CWithCard Card;
					bMore = m_pRecording->TakeStep ();
				}
				else
				{
					bMore = m_pRecording->TakeStep ();
				}
			}
			if (bMore)
			{
				CScheduler::Get ()->Yield ();
			}
			else
			{
				CScheduler::Get ()->MsSleep (10);
			}
		}
	}

private:
	CRecording *m_pRecording;
};
#endif

int CRecording::BeginTake (const char *pPath, CWavSave::TFormat Format, unsigned nSampleRate,
			   uint64_t nFrom, uint64_t nTo, CWavSave::TBroadcast *pBroadcast)
{
	if (IsBusy ())
	{
		return ErrorBusy;
	}
	pBroadcast->nTimeReference = m_Recorder.GetStartClock () + nFrom;
	const int nResult = m_Take.Begin (pPath, Format, m_Recorder.GetChannels (), nSampleRate, nFrom, nTo, pBroadcast);

	return nResult == 0 ? BeginTask () : nResult;
}

int CRecording::BeginMend (const char *pVolume)
{
	if (IsBusy ())
	{
		return ErrorBusy;
	}
	const int nResult = m_Take.BeginMend (pVolume);

	return nResult == 0 ? BeginTask () : nResult;
}

int CRecording::BeginTask (void)
{
	m_bBackground = true;
#ifndef HOST_KERNEL
	if (!m_bTask)
	{
		m_bTask = true;
		new CTakeTask (this);
	}
#endif
	return 0;
}

bool CRecording::Slice (unsigned nMicros)
{
	if (m_Save != SaveRunning)
	{
		return false;
	}
	unsigned nStart = Micros ();
	do
	{
		DataMemBarrier ();
		if (m_bAbort)
		{
			EndSave (SaveAborted, m_Writer.Abort ());

			return false;
		}
		const int r = m_Writer.Step ();
		if (r <= 0)
		{
			EndSave (r == 0 ? SaveDone : SaveFailed, r);

			return false;
		}
		m_nSaveRuns = m_Writer.File ().GetRuns ();
	}
	while (Micros () - nStart < nMicros);

	return true;
}

void CRecording::EndSave (TSave Result, int nError)
{
	m_nSaveError = nError;
	m_nSaveMicros = Micros () - m_nSaveStart;
	m_bAbort = false;
	DataMemBarrier ();
	m_Save = Result;
}
