//
// clip.cpp (the core grain)
//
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
#include "clip.h"
#include "arena.h"
#include "wavsamples.h"
#include <fatfs/ff.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

namespace grain
{

CClip CClip::s_Clip[MaxClips + 1];
const char *CClip::s_pError = "";
bool CClip::s_bNoMemory = false;

static const float Pi2 = 6.2831853f;
static const float ShapeRate = 32000, ShapeHz = 261.6256f;	// (the computed ones: of key 60)
static const unsigned ShapeSeconds = 6, OwnFrames = 16384;
static FIL s_File;			// (one is read at a time)
static const CClip *s_pReading = 0;

const CClip *CClip::Get (unsigned n)
{
	if (IsReady (n)) return &s_Clip[n];
	CClip &rOwn = s_Clip[0];
	if (!rOwn.m_bReady)		// (made by the first that asks, core 0 as it makes a TG)
	{
		static int16_t Own[OwnFrames + 2 * Guard];
		const float fCycles = roundf (ShapeHz * OwnFrames / ShapeRate);
		for (unsigned i = 0; i < OwnFrames; i++)
		{
			const float w = Pi2 * fmodf (i * fCycles / OwnFrames, 1.0f);
			Own[Guard + i] = (int16_t) (9000 * (sinf (w) + 0.5f * sinf (2 * w) + 0.3f * sinf (3 * w) + 0.15f * sinf (5 * w)));
		}
		rOwn.m_pSide[0] = rOwn.m_pSide[1] = Own + Guard;
		rOwn.m_nFrames = OwnFrames;
		rOwn.m_fRate = ShapeRate;
		rOwn.m_bReady = true;
	}
	return &rOwn;
}

CClip *CClip::Free (unsigned &rNumber)
{
	s_pError = "";
	s_bNoMemory = false;
	for (rNumber = 1; rNumber <= MaxClips; rNumber++) if (!s_Clip[rNumber].m_bOpen) return &s_Clip[rNumber];
	rNumber = 0;
	s_pError = "too many sounds";
	s_bNoMemory = true;			// (one not used can be given up for it)
	return 0;
}

bool CClip::Room (uint32_t nFrames, unsigned nSides, float fRate)
{
	const uint32_t nSide = nFrames + 2 * Guard;
	m_pMemory = nFrames < (1u << 29) ? (int16_t *) CArena::Large ().Allocate ((size_t) nSide * nSides * sizeof *m_pMemory) : 0;
	if (m_pMemory == 0)
	{
		s_pError = "there is no memory for it";
		s_bNoMemory = true;
		return false;
	}
	for (unsigned c = 0; c < 2; c++)
	{
		m_pSide[c] = m_pMemory + Guard + (c < nSides ? c * nSide : 0);
		memset (m_pSide[c] - Guard, 0, Guard * sizeof *m_pMemory);
		memset (m_pSide[c] + nFrames, 0, Guard * sizeof *m_pMemory);
	}
	m_nFrames = nFrames;
	m_nDone = 0;
	m_fRate = fRate;
	m_bOpen = true;
	return true;
}

unsigned CClip::Open (const char *pPath, uint32_t nAt, uint32_t nFrames, unsigned nFormat, unsigned nChannels, float fRate, unsigned nRoot)
{
	unsigned n;
	CClip *p = Free (n);
	if (p == 0) return 0;
	if (nFormat < 1 || nFormat > 5 || nChannels < 1 || nChannels > 64 || nFrames < 8 || !(fRate >= 1000 && fRate <= 400000))
	{
		s_pError = "it is damaged";
		return 0;
	}
	if (s_pReading != 0)
	{
		s_pError = "another is being read";
		return 0;
	}
	if (f_open (&s_File, pPath, FA_READ) != FR_OK)
	{
		s_pError = "it is not on the card";
		return 0;
	}
	if (!p->Room (nFrames, nChannels > 1 ? 2 : 1, fRate))
	{
		f_close (&s_File);
		return 0;
	}
	s_pReading = p;
	p->m_bFile = true;
	p->m_nRoot = nRoot;
	p->m_nAt = nAt, p->m_nFormat = nFormat, p->m_nChannels = nChannels;
	return n;
}

unsigned CClip::Open (TShape Shape)
{
	unsigned n;
	CClip *p = Free (n);
	if (p == 0 || !p->Room ((uint32_t) (ShapeRate * ShapeSeconds), 1, ShapeRate)) return 0;
	p->m_nShape = Shape;
	return n;
}

unsigned CClip::OpenRing (float fRate)
{
	static const float Seconds = 10;
	unsigned n, nFrames = 1 << 16;
	while (nFrames < Seconds * fRate) nFrames *= 2;
	CClip *p = Free (n);
	if (p == 0 || !p->Room (nFrames, 1, fRate)) return 0;
	p->m_nMask = nFrames - 1;
	return n;
}

bool CClip::Write (const float *pFrames, unsigned n)
{
	for (unsigned i = 0; i < n; i++)
	{
		const uint32_t nAt = (uint32_t) (m_nEnd + i) & m_nMask;
		const int16_t s = (int16_t) (pFrames[i] * 32767);
		m_pSide[0][nAt] = s;
		if (nAt < Guard) m_pSide[0][nAt + m_nFrames] = s;	// (four are read at once, over its end)
	}
	m_nEnd += n;
	if (m_nEnd < 2 * Renumber) return false;
	m_nEnd -= Renumber;
	return true;
}

float CClip::Step (unsigned n, unsigned nBytes)
{
	if (IsReady (n)) return 1;
	s_pError = "";
	s_bNoMemory = false;
	if (n < 1 || n > MaxClips || !s_Clip[n].m_bOpen) return -1;
	CClip &r = s_Clip[n];
	const float f = r.m_bFile ? r.Read (nBytes) : r.m_nMask == 0 ? r.Compute (512) : r.Silence (1 << 14);
	if (f >= 1) __atomic_store_n (&r.m_bReady, true, __ATOMIC_RELEASE);
	return f;
}

void CClip::Close (unsigned n)
{
	if (n < 1 || n > MaxClips || !s_Clip[n].m_bOpen) return;
	CClip &r = s_Clip[n];
	if (s_pReading == &r)
	{
		f_close (&s_File);
		s_pReading = 0;
	}
	__atomic_store_n (&r.m_bReady, false, __ATOMIC_RELEASE);
	CArena::Large ().Free (r.m_pMemory);
	r = CClip ();
}

// A ring's memory, so many samples a step
float CClip::Silence (unsigned n)
{
	if (n > m_nFrames - m_nDone) n = m_nFrames - m_nDone;
	memset (m_pSide[0] + m_nDone, 0, n * sizeof *m_pMemory);
	m_nDone += n;
	return m_nDone < m_nFrames ? (float) m_nDone / m_nFrames * 0.999f : 1;
}

float CClip::Read (unsigned nBytes)
{
	static uint8_t Buffer[4096];
	const unsigned nSample = WavBytes (m_nFormat), nFrame = nSample * m_nChannels;
	for (unsigned nRead = 0; nRead < nBytes && m_nDone < m_nFrames;)
	{
		const uint32_t nAt = m_nAt + m_nDone * nFrame, nLeft = m_nFrames - m_nDone;
		uint32_t n = (sizeof Buffer - nAt % 512) / nFrame;
		if (n == 0) n = sizeof Buffer / nFrame;
		if (n > nLeft) n = nLeft;
		UINT nGot = 0;
		if (   (f_tell (&s_File) != nAt && f_lseek (&s_File, nAt) != FR_OK)
		    || f_read (&s_File, Buffer, n * nFrame, &nGot) != FR_OK || nGot != n * nFrame)
		{
			s_pError = "it cannot be read";
			return -1;
		}
		for (unsigned c = 0; c < GetSides (); c++)
		{
			const uint8_t *p = Buffer + c * nSample;
			for (uint32_t k = 0; k < n; k++, p += nFrame) m_pSide[c][m_nDone + k] = WavSample (p, m_nFormat);
		}
		m_nDone += n;
		nRead += n * nFrame;
	}
	if (m_nDone < m_nFrames) return (float) m_nDone / m_nFrames * 0.999f;
	f_close (&s_File);
	s_pReading = 0;
	return 1;
}

// --------------------------------------------------------------------------------------------
// Those that are computed: each something that changes all along, so that it matters where a grain is cut from

static float Chance (uint32_t n)		// (0 to 1, always the same for a number)
{
	n = (n ^ 61) ^ (n >> 16), n *= 9, n ^= n >> 4, n *= 0x27D4EB2D, n ^= n >> 15;
	return (n >> 8) * (1.0f / (1 << 24));
}

// A tone added, from nAt of the clip on: its phase is known from the time, so each step begins where the last ended
static void Tone (float *pOut, unsigned nFrames, double fFrom, float fHz, float fPhase, float fLevel, float fLevelTo)
{
	if (!(fHz < 0.45f * ShapeRate) || (fLevel < 1e-5f && fLevelTo < 1e-5f)) return;
	const double f = fFrom * fHz / ShapeRate + fPhase;
	const float w = Pi2 * (float) (f - floor (f)), d = Pi2 * fHz / ShapeRate;
	float s = sinf (w), c = cosf (w);
	const float sd = sinf (d), cd = cosf (d), fStep = (fLevelTo - fLevel) / nFrames;
	for (unsigned i = 0; i < nFrames; i++)
	{
		pOut[i] += s * fLevel;
		fLevel += fStep;
		const float t = s * cd + c * sd;
		c = c * cd - s * sd, s = t;
	}
}

// How a mouth colours a frequency, t of the way (0 to 4) from ah to oh, oo, ee and ah again
static float Mouth (float fHz, float t)
{
	static const float Formants[5][3] = { { 730, 1090, 2440 }, { 500, 840, 2600 }, { 320, 700, 2500 }, { 280, 2250, 2950 }, { 730, 1090, 2440 } };
	static const float Level[3] = { 1, 0.6f, 0.35f };
	const unsigned k = t < 0 ? 0 : t >= 4 ? 3 : (unsigned) t;
	float fSum = 0;
	for (unsigned i = 0; i < 3; i++)
	{
		const float fAt = Formants[k][i] + (Formants[k + 1][i] - Formants[k][i]) * (t - k), x = (fHz - fAt) / (60 + 0.08f * fAt);
		fSum += Level[i] / (1 + x * x);
	}
	return fSum + 0.01f;
}

float CClip::Compute (unsigned nFrames)
{
	float Out[512] = { 0 };
	if (nFrames > 512) nFrames = 512;
	if (nFrames > m_nFrames - m_nDone) nFrames = m_nFrames - m_nDone;
	const float t0 = m_nDone / ShapeRate, t1 = (m_nDone + nFrames) / ShapeRate, fAll = ShapeSeconds;
	switch (m_nShape)
	{
	case ShapeChoir:
	case ShapeStrings:
		for (unsigned v = 0; v < 4; v++)
		{
			static const float Detune[4] = { -0.0042f, 0.0031f, -0.0011f, 0.0058f };
			const float f0 = ShapeHz * (1 + Detune[v]);
			const unsigned nMost = m_nShape == ShapeChoir ? 20 : 30;
			for (unsigned h = 1; h <= nMost; h++)
			{
				const float fHz = f0 * h;
				auto Level = [&] (float t)
				{
					if (m_nShape == ShapeChoir) return 0.16f / sqrtf (h) * Mouth (fHz, 4 * t / fAll);
					// (each bow comes and goes by itself, and is brighter as it is harder)
					const float fBow = 0.55f + 0.45f * sinf (Pi2 * ((v + 2) * t / fAll + 0.25f * v));
					return 0.09f / h * fBow * expf (-(1 - fBow) * h * 0.25f);
				};
				Tone (Out, nFrames, m_nDone, fHz, Chance (v * 64 + h), Level (t0), Level (t1));
			}
		}
		break;

	case ShapeBells:
		for (unsigned k = 0; k < 10; k++)
		{
			static const int8_t Key[10] = { 0, 12, 7, 19, 0, 24, 7, 12, 19, 0 };
			static const float Partial[7] = { 0.5f, 1, 1.19f, 1.5f, 2, 2.74f, 4.07f }, Level[7] = { 0.5f, 1, 0.5f, 0.3f, 0.7f, 0.35f, 0.25f };
			const float fStart = k * 0.58f;
			if (t1 <= fStart) break;
			for (unsigned i = 0; i < 7; i++)
			{
				const float fHz = ShapeHz * exp2f (Key[k] / 12.0f) * Partial[i], fFall = 1.2f + 0.7f * i;
				auto At = [&] (float t) { return t < fStart ? 0 : 0.13f * Level[i] * expf (-fFall * (t - fStart)) * fminf (1, (t - fStart) * 300); };
				Tone (Out, nFrames, m_nDone, fHz, Chance (k * 8 + i), At (t0), At (t1));
			}
		}
		break;

	case ShapeDrops:
		for (unsigned k = 0; k < 90; k++)
		{
			const float fStart = (k + Chance (k)) * fAll / 90.5f, fFall = 25 + 60 * Chance (k + 1000);
			if (t1 <= fStart || t0 > fStart + 9 / fFall) continue;
			const float f = 400 * exp2f (3.5f * Chance (k + 2000)), fUp = f * 6 * Chance (k + 3000), fLevel = 0.5f * Chance (k + 4000);
			for (unsigned i = 0; i < nFrames; i++)
			{
				const float t = t0 + i / ShapeRate - fStart;
				if (t > 0) Out[i] += fLevel * fminf (1, t * 1000) * expf (-fFall * t) * sinf (Pi2 * (f + 0.5f * fUp * t) * t);
			}
		}
		break;

	case ShapeWind:			// (noise through a narrow filter that wanders: begun anew 2048 samples before, so that a step needs none of the last)
	{
		float s1 = 0, s2 = 0;
		for (int i = -2048; i < (int) nFrames; i++)
		{
			const float t = t0 + i / ShapeRate;
			const float fHz = 700 * exp2f (1.3f * sinf (Pi2 * t / fAll) + 0.6f * sinf (Pi2 * 3 * t / fAll + 1));
			const float g = Pi2 * 0.5f * fHz / ShapeRate, k = 0.12f, a = 1 / (1 + g * (g + k));
			const float x = Chance ((uint32_t) ((int) m_nDone + i + 4096)) - 0.5f;
			const float y = (x - s2 - (g + k) * s1) * a, b = g * y + s1, l = g * b + s2;
			s1 = g * y + b, s2 = g * b + l;
			if (i >= 0) Out[i] += 0.55f * b * (0.6f + 0.4f * sinf (Pi2 * 2 * t / fAll));
		}
		break;
	}
	}
	for (unsigned i = 0; i < nFrames; i++)
	{
		const float f = Out[i];
		m_pSide[0][m_nDone + i] = (int16_t) (32767 * (f > 1 ? 1 : f < -1 ? -1 : f));
	}
	m_nDone += nFrames;
	return m_nDone < m_nFrames ? (float) m_nDone / m_nFrames * 0.999f : 1;
}

}
