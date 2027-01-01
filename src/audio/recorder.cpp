//
// recorder.cpp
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
#include "recorder.h"
#include <circle/synchronize.h>
#include <string.h>

CRecorder::CRecorder (unsigned (*pfnMicros) (void))
:	m_pfnMicros (pfnMicros),
	m_pBuffer (0),
	m_nCapacity (0),
	m_nChannels (0),
	m_bLoop (false),
	m_nLimit (0),
	m_bRun (false),
	m_bAcked (true),
	m_State (StateIdle),
	m_nTotal (0),
	m_nClips (0),
	m_fPeak (0.0f),
	m_bResetPeak (false),
	m_nClock (0),
	m_nStartClock (0),
	m_nStampSeq (0),
	m_nStampClock (0),
	m_nStampMicros (0),
	m_nStampFrames (0)
{
}

CRecorder::~CRecorder (void)
{
	m_pBuffer = 0;			// (the caller's)
}

void CRecorder::SetBuffer (float *pBuffer, size_t nFrames, unsigned nChannels)
{
	if (m_bRun)
	{
		return;
	}
	m_pBuffer = nChannels != 0 ? pBuffer : 0;
	m_nCapacity = m_pBuffer != 0 ? nFrames : 0;
	m_nChannels = m_pBuffer != 0 ? nChannels : 0;
	if (m_nLimit == 0 || m_nLimit > m_nCapacity)
	{
		m_nLimit = m_nCapacity;
	}
	m_nTotal = 0;
	m_State = StateIdle;
	DataMemBarrier ();
}

bool CRecorder::Configure (bool bLoop, size_t nFrames)
{
	if (m_bRun)
	{
		return false;
	}
	m_bLoop = bLoop;
	m_nLimit = nFrames == 0 || nFrames > m_nCapacity ? m_nCapacity : nFrames;
	m_nTotal = 0;
	m_State = StateIdle;
	DataMemBarrier ();

	return true;
}

bool CRecorder::Start (void)
{
	if (m_pBuffer == 0 || m_nLimit == 0)
	{
		return false;
	}
	Stop ();		// (the audio core may be inside Write: it would put the old total back)
	m_nTotal = 0;
	m_nClips = 0;
	m_fPeak = 0.0f;
	m_bResetPeak = false;
	m_State = StateRecording;
	m_bAcked = false;
	DataMemBarrier ();
	m_bRun = true;
	DataMemBarrier ();

	return true;
}

// CRITICAL (race): the audio core writes into memory that was given back; held by: m_bRun off, then its answer waited for, 50 ms; SetBuffer refuses while it runs
void CRecorder::Stop (void)
{
	if (!m_bRun)
	{
		return;
	}
	m_bAcked = false;
	DataMemBarrier ();
	m_bRun = false;
	DataMemBarrier ();
	if (m_pfnMicros != 0)
	{
		// (the audio core takes it at its next chunk: a few ms; an audio
		// core that has stopped never does, and is not inside Write)
		unsigned nStart = (*m_pfnMicros) ();
		while (!m_bAcked && (*m_pfnMicros) () - nStart < StopWaitMicros)
		{
			DataMemBarrier ();
		}
	}
	DataMemBarrier ();
	if (m_State == StateRecording)
	{
		m_State = StateStopped;
	}
	DataMemBarrier ();
}

void CRecorder::Clear (void)
{
	Stop ();
	m_nTotal = 0;
	m_State = StateIdle;
	DataMemBarrier ();
}

CRecorder::TState CRecorder::GetState (void) const
{
	DataMemBarrier ();
	return m_State;
}

size_t CRecorder::GetFrames (void) const
{
	DataMemBarrier ();
	uint64_t nTotal = m_nTotal;

	return nTotal < m_nLimit ? (size_t) nTotal : m_nLimit;
}

uint64_t CRecorder::GetTotalFrames (void) const
{
	DataMemBarrier ();
	return m_nTotal;
}

uint64_t CRecorder::GetHeldStart (void) const
{
	DataMemBarrier ();
	uint64_t nTotal = m_nTotal;
	uint64_t nHeld = nTotal <= m_nLimit ? nTotal : m_nLimit;

	return m_nStartClock + (nTotal - nHeld);
}

bool CRecorder::GetPiece (unsigned nPiece, const float **ppSamples, size_t *pFrames) const
{
	DataMemBarrier ();
	if (m_bRun || m_pBuffer == 0 || m_nLimit == 0 || nPiece > 1)
	{
		return false;
	}
	uint64_t nTotal = m_nTotal;
	if (nTotal <= m_nLimit)		// never wrapped: one piece from the start
	{
		if (nPiece != 0 || nTotal == 0)
		{
			return false;
		}
		*ppSamples = m_pBuffer;
		*pFrames = (size_t) nTotal;

		return true;
	}
	size_t nOldest = (size_t) (nTotal % m_nLimit);	// (loop only: once stops at the limit)
	if (nPiece == 0)
	{
		*ppSamples = m_pBuffer + nOldest * m_nChannels;
		*pFrames = m_nLimit - nOldest;

		return true;
	}
	if (nOldest == 0)
	{
		return false;
	}
	*ppSamples = m_pBuffer;
	*pFrames = nOldest;

	return true;
}

size_t CRecorder::GetSpan (uint64_t nFrame, size_t nMost, const float **ppSamples) const
{
	const uint64_t nTotal = GetTotalFrames ();
	DataMemBarrier ();			// (the samples after the count that shows them)
	if (m_pBuffer == 0 || m_nLimit == 0 || nFrame >= nTotal)
	{
		return 0;
	}
	const size_t nAt = (size_t) (nFrame % m_nLimit);
	size_t n = m_nLimit - nAt;
	if (n > nTotal - nFrame) n = (size_t) (nTotal - nFrame);
	if (n > nMost) n = nMost;
	*ppSamples = m_pBuffer + nAt * m_nChannels;

	return n;
}

bool CRecorder::Holds (uint64_t nFrame) const
{
	DataMemBarrier ();
	return nFrame + m_nLimit >= GetTotalFrames () + (m_bRun ? MostWrite : 0);
}

void CRecorder::Stamp (unsigned nMicros, unsigned nFrames)
{
	m_nStampSeq = m_nStampSeq + 1;		// (odd: being written)
	DataMemBarrier ();
	m_nStampClock = m_nClock;
	m_nStampMicros = nMicros;
	m_nStampFrames = nFrames;
	DataMemBarrier ();
	m_nStampSeq = m_nStampSeq + 1;
}

double CRecorder::ClockAt (unsigned nMicros, unsigned nRate) const
{
	uint64_t nClock = 0;
	unsigned nAt = 0, nFrames = 0;
	for (unsigned nTry = 0; ; nTry++)
	{
		unsigned nSeq = m_nStampSeq;
		DataMemBarrier ();
		nClock = m_nStampClock;
		nAt = m_nStampMicros;
		nFrames = m_nStampFrames;
		DataMemBarrier ();
		if (nSeq == 0)
		{
			return -1.0;			// no chunk yet
		}
		if ((nSeq & 1) == 0 && nSeq == m_nStampSeq)
		{
			break;
		}
		if (nTry > 1000)
		{
			break;				// (the audio core stuck mid-stamp: as read)
		}
	}
	int nDelta = (int) (nMicros - nAt);	// (signed: wraps at 2^32)
	double fSince = (double) nDelta * nRate / 1000000.0;
	if (fSince > nFrames)
	{
		fSince = nFrames;		// (the next chunk late: the sound waits for it)
	}
	return (double) nClock + fSince - nFrames / 2.0;
}

void CRecorder::Write (const float *pSamples, unsigned nChannels, unsigned nFrames, bool bSwapped)
{
	uint64_t nClock = m_nClock;
	m_nClock = nClock + nFrames;
	DataMemBarrier ();
	if (!m_bRun)
	{
		if (!m_bAcked)
		{
			m_bAcked = true;		// not inside a Write from here
			DataMemBarrier ();
		}
		return;
	}
	DataMemBarrier ();		// (the buffer, its limit and the rest as Start had them, not from before)
	if (m_State != StateRecording || nChannels != m_nChannels || pSamples == 0)
	{
		return;
	}

	uint64_t nTotal = m_nTotal;
	if (nTotal == 0)
	{
		m_nStartClock = nClock;		// (its first frame)
	}
	size_t nFramesLeft = nFrames;
	if (!m_bLoop && nTotal + nFramesLeft > m_nLimit)
	{
		nFramesLeft = (size_t) (m_nLimit - nTotal);
	}
	if (m_bResetPeak)
	{
		m_bResetPeak = false;
		m_fPeak = 0.0f;
		m_nClips = 0;
	}
	unsigned nClips = 0;
	float fPeak = m_fPeak;
	size_t nDone = 0;
	while (nDone < nFramesLeft)
	{
		size_t nAt = m_bLoop ? (size_t) ((nTotal + nDone) % m_nLimit) : (size_t) (nTotal + nDone);
		size_t nRun = nFramesLeft - nDone;
		if (nRun > m_nLimit - nAt)
		{
			nRun = m_nLimit - nAt;		// to the end of the buffer, then round
		}
		const float *pFrom = pSamples + nDone * nChannels;
		float *pTo = m_pBuffer + nAt * nChannels;
		size_t nSamples = nRun * nChannels;
		if (bSwapped && nChannels == 2)
		{
			for (size_t i = 0; i < nSamples; i += 2)
			{
				pTo[i] = pFrom[i + 1];
				pTo[i + 1] = pFrom[i];
			}
		}
		else
		{
			memcpy (pTo, pFrom, nSamples * sizeof (float));
		}
		for (size_t i = 0; i < nSamples; i++)
		{
			float f = pTo[i] < 0.0f ? -pTo[i] : pTo[i];
			if (f > fPeak) fPeak = f;
			if (f > 1.0f) nClips++;
		}
		nDone += nRun;
	}
	m_fPeak = fPeak;
	m_nClips = m_nClips + nClips;

	DataMemBarrier ();		// (the samples before the count that shows them)
	m_nTotal = nTotal + nDone;
	if (!m_bLoop && m_nTotal >= m_nLimit)
	{
		m_State = StateFull;
	}
	DataMemBarrier ();
}
