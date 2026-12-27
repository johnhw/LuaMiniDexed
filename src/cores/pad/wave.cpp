//
// wave.cpp (the core pad)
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
#include "wave.h"
#include "arena.h"
#include <fatfs/ff.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

namespace pad
{

// Four numbers at once: NEON's on every Pi but the first, which does them one by one
typedef float V4 __attribute__ ((vector_size (16)));

static const float LowestHz = 16.351598f;	// table 0's pitch: C0
static const float MostOfRate = 0.26f;		// the highest harmonic, of a table's rate
static const float Loudness = 0.18f;		// a table's mean (RMS), of the most a sample can be
static const float ShapeHz = 130.81278f;	// the pitch at which a shape's formants are said
static const unsigned MostHarmonics = 2048;

CWave CWave::s_Wave[MaxWaves + 1];
float CWave::s_fRate = 96000;
#define OCTAVE(n)	2 * LowestHz * (1 << n)
const float CWave::s_MostHz[Tables] =
{
	OCTAVE (0), OCTAVE (1), OCTAVE (2), OCTAVE (3), OCTAVE (4),
	OCTAVE (5), OCTAVE (6), OCTAVE (7), OCTAVE (8), OCTAVE (9),
};
const char *CWave::s_pError = "";
bool CWave::s_bNoMemory = false;

// What makes one wave: it is the only one, as only one is made at a time
class CMaker
{
public:
	bool Start (CWave *pWave, const char *pPath, const TWaveSpec &rSpec, bool bHeap);
	int Step (float &rDone);			// 1: done; 0: there is more; -1: it failed
	void Stop (void);
	CWave *GetWave (void) const	{ return m_pWave; }

private:
	enum TStage { Reading, Windowing, FirstFFT, Powers, Correlating, SecondFFT, Measuring, Spreading, Smoothing, Phasing, TableFFT };
	void Go (TStage Stage)		{ m_Stage = Stage; m_n = 0; }

	bool OpenFile (const char *pPath);
	int ReadFile (void);
	bool FindPitch (void);
	void Measure (void);
	void Shape (void);
	void Smooth (void);
	void PlaceTables (void);
	void Spread (unsigned n);
	void Phase (unsigned nFrom, unsigned nTo);

	void SetupTwiddles (void);
	void FFTFour (unsigned nPoints);
	bool FFTStep (unsigned nBits, unsigned nAt, int16_t *pEven, int16_t *pOdd);
	// Where the FFT leaves its number n (its rows are its columns)
	static unsigned At (unsigned n, unsigned nBits)
	{
		const unsigned h = nBits / 2;
		return (n & ((1u << h) - 1)) << h | n >> h;
	}

	struct TComplex { float r, i; };
	static const unsigned AnalysisBits = 16;
	static const unsigned MostFrames = 1u << (AnalysisBits - 1);	// of the file, looked at
	static const unsigned CycleFrames = 4096;	// a file no longer than this is one cycle
	static const unsigned Levels = 12;

	CWave *m_pWave = 0;
	TWaveSpec m_Spec;
	TStage m_Stage;
	unsigned m_n;				// how far the stage is
	unsigned m_nTable;			// the table that is made
	bool m_bHeap;

	TComplex *m_pWork = 0;			// the FFT's: a table's length of them
	float *m_pPower = 0;			// each frequency's power; then coarser ones, each half as many
	float *m_pLevel[Levels];
	unsigned m_nLevels;
	double m_fPowerSum;

	float m_fHarmonic[MostHarmonics + 1];	// from 1
	float m_fEnvelope[MostHarmonics + 1];	// the same, smoothed: power
	unsigned m_nHarmonics;
	float m_fPitch;				// of what they are from, Hz

	FIL m_File;
	bool m_bFileOpen = false;
	unsigned m_nFormat, m_nChannels, m_nFrameBytes;
	float m_fFileRate;
	unsigned m_nFrames;			// to read, then read
	float *m_pFrames;			// (in the second half of m_pWork)
	uint8_t m_Buffer[4096 + 64] __attribute__ ((aligned (8)));
	unsigned m_nLeft;			// a frame's part, left from the last read

	V4 m_FFT[2][2][512];			// two buffers, real and imaginary: four transforms at once
	unsigned m_nIn;
	TComplex m_Coarse[512], m_Fine[512];	// e^(2 pi i n / 512), e^(2 pi i n / 2^18)
	bool m_bTwiddles = false;
};

static CMaker s_Maker;

// --------------------------------------------------------------------------------------------
// The inverse FFT (no scaling) of 2^nBits numbers in m_pWork, nBits even: as a square, its
// columns, then its rows, four at a time, so that each step is small and stays in the cache

void CMaker::SetupTwiddles (void)
{
	if (m_bTwiddles) return;
	m_bTwiddles = true;
	for (unsigned n = 0; n < 512; n++)
	{
		const double f = 2 * Pi * n / 512, g = f / 512;
		m_Coarse[n].r = cos (f), m_Coarse[n].i = sin (f);
		m_Fine[n].r = cos (g), m_Fine[n].i = sin (g);
	}
}

// Of nPoints (128, 256 or 512), four at once: Stockham's, by fours, then a two
void CMaker::FFTFour (unsigned nPoints)
{
	unsigned nIn = 0;
	const unsigned nScale = 512 / nPoints;
	unsigned n = nPoints, s = 1;
	for (; n >= 4; n /= 4, s *= 4, nIn ^= 1)
	{
		const V4 *xr = m_FFT[nIn][0], *xi = m_FFT[nIn][1];
		V4 *yr = m_FFT[nIn ^ 1][0], *yi = m_FFT[nIn ^ 1][1];
		const unsigned m = n / 4;
		for (unsigned p = 0; p < m; p++)
		{
			const TComplex w1 = m_Coarse[p * s * nScale], w2 = m_Coarse[2 * p * s * nScale], w3 = m_Coarse[3 * p * s * nScale];
			for (unsigned q = 0; q < s; q++)
			{
				const unsigned a = q + s * p, b = a + s * m, c = b + s * m, d = c + s * m, o = q + s * 4 * p;
				const V4 pr = xr[a] + xr[c], pi = xi[a] + xi[c], mr = xr[a] - xr[c], mi = xi[a] - xi[c];
				const V4 qr = xr[b] + xr[d], qi = xi[b] + xi[d], jr = xi[d] - xi[b], ji = xr[b] - xr[d];
				yr[o] = pr + qr, yi[o] = pi + qi;
				V4 r = mr + jr, i = mi + ji;
				yr[o + s] = r * w1.r - i * w1.i, yi[o + s] = r * w1.i + i * w1.r;
				r = pr - qr, i = pi - qi;
				yr[o + 2 * s] = r * w2.r - i * w2.i, yi[o + 2 * s] = r * w2.i + i * w2.r;
				r = mr - jr, i = mi - ji;
				yr[o + 3 * s] = r * w3.r - i * w3.i, yi[o + 3 * s] = r * w3.i + i * w3.r;
			}
		}
	}
	if (n == 2)
	{
		const V4 *xr = m_FFT[nIn][0], *xi = m_FFT[nIn][1];
		V4 *yr = m_FFT[nIn ^ 1][0], *yi = m_FFT[nIn ^ 1][1];
		for (unsigned q = 0; q < s; q++)
		{
			yr[q] = xr[q] + xr[q + s], yi[q] = xi[q] + xi[q + s];
			yr[q + s] = xr[q] - xr[q + s], yi[q + s] = xi[q] - xi[q + s];
		}
		nIn ^= 1;
	}
	m_nIn = nIn;
}

static inline int16_t Sample (float f)
{
	return f >= 32767.0f ? 32767 : f <= -32767.0f ? -32767 : (int16_t) lrintf (f);
}

// Step nAt, from 0: true if it was the last. With pEven the result goes there, the real part,
// and to pOdd, the imaginary one; else it is left in m_pWork (At)
bool CMaker::FFTStep (unsigned nBits, unsigned nAt, int16_t *pEven, int16_t *pOdd)
{
	const unsigned nHalf = nBits / 2, R = 1u << nHalf, nQuarter = R / 4;
	V4 *xr = m_FFT[0][0], *xi = m_FFT[0][1];
	if (nAt < nQuarter)				// four columns
	{
		const unsigned k = 4 * nAt;
		for (unsigned i = 0; i < R; i++)
		{
			const TComplex *p = m_pWork + (i << nHalf) + k;
			xr[i] = (V4) { p[0].r, p[1].r, p[2].r, p[3].r };
			xi[i] = (V4) { p[0].i, p[1].i, p[2].i, p[3].i };
		}
		FFTFour (R);
		const V4 *yr = m_FFT[m_nIn][0], *yi = m_FFT[m_nIn][1];
		for (unsigned i = 0; i < R; i++)
		{
			TComplex *p = m_pWork + (i << nHalf) + k;
			for (unsigned l = 0; l < 4; l++)
			{
				const unsigned a = (i * (k + l)) << (18 - nBits);
				const TComplex c = m_Coarse[a >> 9], f = m_Fine[a & 511];
				const float wr = c.r * f.r - c.i * f.i, wi = c.r * f.i + c.i * f.r;
				p[l].r = yr[i][l] * wr - yi[i][l] * wi;
				p[l].i = yr[i][l] * wi + yi[i][l] * wr;
			}
		}
		return false;
	}
	const unsigned k = 4 * (nAt - nQuarter);	// four rows
	TComplex *p = m_pWork + (k << nHalf);
	for (unsigned i = 0; i < R; i++)
	{
		xr[i] = (V4) { p[i].r, p[i + R].r, p[i + 2 * R].r, p[i + 3 * R].r };
		xi[i] = (V4) { p[i].i, p[i + R].i, p[i + 2 * R].i, p[i + 3 * R].i };
	}
	FFTFour (R);
	const V4 *yr = m_FFT[m_nIn][0], *yi = m_FFT[m_nIn][1];
	for (unsigned i = 0; i < R; i++)
	{
		for (unsigned l = 0; l < 4; l++)
		{
			if (pEven != 0)
			{
				pEven[(i << nHalf) + k + l] = Sample (yr[i][l]);
				pOdd[(i << nHalf) + k + l] = Sample (yi[i][l]);
			}
			else
			{
				p[(l << nHalf) + i].r = yr[i][l];
				p[(l << nHalf) + i].i = yi[i][l];
			}
		}
	}
	return nAt + 1 == 2 * nQuarter;
}

// --------------------------------------------------------------------------------------------
// A file's harmonics

static uint32_t U32 (const uint8_t *p)	{ return p[0] | p[1] << 8 | p[2] << 16 | (uint32_t) p[3] << 24; }
static unsigned U16 (const uint8_t *p)	{ return p[0] | p[1] << 8; }

// The file is at the first frame to be read then. It is not trusted
bool CMaker::OpenFile (const char *pPath)
{
	CWave::s_pError = "it is not on the card";
	if (f_open (&m_File, pPath, FA_READ) != FR_OK) return false;
	m_bFileOpen = true;
	CWave::s_pError = "it is no WAV file that can be read (16, 24 or 32 bits)";
	uint8_t Head[40];
	UINT nRead = 0;
	if (f_read (&m_File, Head, 12, &nRead) != FR_OK || nRead != 12 || memcmp (Head, "RIFF", 4) != 0 || memcmp (Head + 8, "WAVE", 4) != 0) return false;
	const uint64_t nSize = f_size (&m_File);
	uint64_t nAt = 12;
	m_nFormat = 0;
	for (unsigned i = 0; i < 64; i++)
	{
		if (f_lseek (&m_File, nAt) != FR_OK || f_read (&m_File, Head, 8, &nRead) != FR_OK || nRead != 8) return false;
		const uint32_t nBytes = U32 (Head + 4);
		if (memcmp (Head, "fmt ", 4) == 0)
		{
			memset (Head, 0, sizeof Head);
			if (nBytes < 16 || f_read (&m_File, Head, nBytes < sizeof Head ? nBytes : sizeof Head, &nRead) != FR_OK || nRead < 16) return false;
			const unsigned nTag = U16 (Head) == 0xFFFE ? U16 (Head + 24) : U16 (Head), nBits = U16 (Head + 14);
			m_nChannels = U16 (Head + 2);
			m_fFileRate = (float) U32 (Head + 4);
			if (nTag == 1 && (nBits == 8 || nBits == 16 || nBits == 24 || nBits == 32)) m_nFormat = nBits;
			else if (nTag == 3 && nBits == 32) m_nFormat = 1;
			else return false;
			m_nFrameBytes = m_nChannels * (nBits / 8);
			if (m_nChannels < 1 || m_nChannels > 16 || !(m_fFileRate >= 4000 && m_fFileRate <= 400000)) return false;
		}
		else if (memcmp (Head, "data", 4) == 0)
		{
			if (m_nFormat == 0) return false;
			const uint64_t nThere = nSize - nAt - 8;
			const uint64_t nFrames = (nBytes < nThere ? nBytes : nThere) / m_nFrameBytes;
			CWave::s_pError = "it is too short";
			if (nFrames < 16) return false;
			uint64_t nSkip = 0;
			m_nFrames = (unsigned) nFrames;
			if (nFrames > MostFrames)
			{
				nSkip = (uint64_t) ((nFrames - MostFrames) * (double) m_Spec.fPlace);
				m_nFrames = MostFrames;
			}
			CWave::s_pError = "it cannot be read";
			m_nLeft = 0;
			return f_lseek (&m_File, nAt + 8 + nSkip * m_nFrameBytes) == FR_OK;
		}
		nAt += 8 + (uint64_t) nBytes + nBytes % 2;
	}
	return false;
}

// A few KB of it, as one channel: 1: all is there; -1: it cannot be read
int CMaker::ReadFile (void)
{
	const uint64_t nWant = (uint64_t) (m_nFrames - m_n) * m_nFrameBytes - m_nLeft;
	UINT nAsk = 4096 - (unsigned) (f_tell (&m_File) % 512), nRead = 0;	// (then whole sectors)
	if (nAsk > nWant) nAsk = (UINT) nWant;
	if (f_read (&m_File, m_Buffer + m_nLeft, nAsk, &nRead) != FR_OK || nRead != nAsk) return -1;
	const unsigned nBytes = m_nLeft + nRead, nFrames = nBytes / m_nFrameBytes;
	const uint8_t *p = m_Buffer;
	const float fScale = 1.0f / m_nChannels;
	for (unsigned i = 0; i < nFrames; i++)
	{
		float f = 0;
		for (unsigned c = 0; c < m_nChannels; c++)
		{
			if (m_nFormat == 16)		f += (int16_t) U16 (p) * (1.0f / 32768), p += 2;
			else if (m_nFormat == 24)	f += (int32_t) (U16 (p) << 8 | (uint32_t) p[2] << 24) * (1.0f / 2147483648.0f), p += 3;
			else if (m_nFormat == 8)	f += (*p++ - 128) * (1.0f / 128);
			else if (m_nFormat == 32)	f += (int32_t) U32 (p) * (1.0f / 2147483648.0f), p += 4;
			else
			{
				const uint32_t n = U32 (p);
				float x;
				memcpy (&x, &n, sizeof x);
				f += fabsf (x) < 1000.0f ? x : 0.0f;	// (no NaN)
				p += 4;
			}
		}
		m_pFrames[m_n++] = f * fScale;
	}
	m_nLeft = nBytes - nFrames * m_nFrameBytes;
	memmove (m_Buffer, p, m_nLeft);
	return m_n >= m_nFrames ? 1 : 0;
}

// m_pWork has the autocorrelation of what was read: the period is the first high peak of it
bool CMaker::FindPitch (void)
{
	CWave::s_pError = "it is silent";
	const float fZero = m_pWork[0].r;
	if (!(fZero > 0)) return false;
	const unsigned nWindow = m_nFrames < MostFrames ? m_nFrames : MostFrames;
	// (a window's own falls off with the lag: that is taken out)
	auto R = [&] (unsigned n) -> float
	{
		const float x = (float) n / nWindow;		// Hann's autocorrelation
		const float w = (1 - x) * (2 + cosf (2 * (float) Pi * x)) * (1.0f / 3) + sinf (2 * (float) Pi * x) * (0.5f / (float) Pi);
		return m_pWork[At (n, AnalysisBits)].r / (fZero * (w > 0.05f ? w : 0.05f));
	};
	unsigned nFrom = (unsigned) (m_fFileRate / 4500), nTo = (unsigned) (m_fFileRate / 25);
	if (m_Spec.nRoot > 0)
	{
		const float fLag = m_fFileRate / (440 * exp2f ((m_Spec.nRoot - 69) / 12.0f));
		nFrom = (unsigned) (fLag * 0.92f), nTo = (unsigned) (fLag * 1.09f) + 1;
	}
	if (nFrom < 2) nFrom = 2;
	if (nTo > nWindow / 2) nTo = nWindow / 2;
	if (nTo < nFrom + 2) nTo = nFrom + 2;
	// Its peaks after it was first below 0 (with a key given: all in reach)
	unsigned n = nFrom;
	if (m_Spec.nRoot == 0)
	{
		unsigned k = 1;
		while (k < nTo && R (k) > 0) k++;
		if (k < nTo && k > n) n = k;
	}
	float fMost = 0;
	const unsigned nStart = n;
	float a = R (n - 1), b = R (n);
	for (unsigned k = n; k < nTo; k++)
	{
		const float c = R (k + 1);
		if (b >= a && b > c && b > fMost) fMost = b;
		a = b, b = c;
	}
	unsigned nBest = 0;
	a = R (nStart - 1), b = R (nStart);
	for (unsigned k = nStart; k < nTo && nBest == 0; k++)
	{
		const float c = R (k + 1);
		if (b >= a && b > c && b >= 0.9f * fMost) nBest = k;
		a = b, b = c;
	}
	float fLag;
	if (nBest > 0)
	{
		a = R (nBest - 1), b = R (nBest);
		const float c = R (nBest + 1), d = a - 2 * b + c;
		fLag = nBest + (d < 0 ? 0.5f * (a - c) / d : 0);
	}
	else if (m_Spec.nRoot > 0) fLag = m_fFileRate / (440 * exp2f ((m_Spec.nRoot - 69) / 12.0f));
	else
	{
		CWave::s_pError = "no pitch is found in it: set Root to the key it was played at";
		return false;
	}
	m_fPitch = m_fFileRate / fLag;
	return true;
}

// The harmonics' levels, from the powers in m_pPower; and the pitch, closer: by where they are
void CMaker::Measure (void)
{
	const float fBins = (1u << AnalysisBits) / m_fFileRate;
	const unsigned nTop = 1u << (AnalysisBits - 1);
	const bool bCycle = m_nFrames <= CycleFrames;
	const float fLobe = 2.5f * (1u << AnalysisBits) / MostFrames;	// a partial's, of a Hann window
	double fUp = 0, fDown = 0;
	float f = m_fPitch * fBins;
	memset (m_fHarmonic, 0, sizeof m_fHarmonic);
	m_nHarmonics = 0;
	for (unsigned n = 1; n <= MostHarmonics; n++)
	{
		const float c = n * f;
		float w = bCycle ? 0.5f * f : 0.2f * f;
		if (w < fLobe) w = fLobe;
		if (w > 0.5f * f) w = 0.5f * f;
		const int nFrom = (int) ceilf (c - w), nTo = (int) floorf (c + w);
		if (nTo >= (int) nTop) break;
		double fSum = 0, fAt = 0;
		for (int k = nFrom < 1 ? 1 : nFrom; k <= nTo; k++) fSum += m_pPower[k], fAt += (double) k * m_pPower[k];
		m_fHarmonic[n] = sqrtf ((float) fSum);
		m_nHarmonics = n;
		if (!bCycle && fSum > 0 && n <= 40)
		{
			const double g = sqrt (fSum);
			fUp += g * n * (fAt / fSum), fDown += g * n * n;
			if (fDown > 0 && fabs (fUp / fDown - f) < 0.02 * f) f = (float) (fUp / fDown);
		}
	}
	m_fPitch = f / fBins;
}

// --------------------------------------------------------------------------------------------
// A shape's harmonics

void CMaker::Shape (void)
{
	struct TFormant { float fHz, fWidth, fLevel; };
	static const TFormant
		Strings[] = { { 300, 200, 1 }, { 480, 200, 0.8f }, { 1100, 500, 0.5f }, { 2600, 900, 0.7f }, { 4500, 2000, 0.25f } },
		Ah[] = { { 660, 130, 1 }, { 1120, 140, 0.55f }, { 2750, 260, 0.12f }, { 3300, 300, 0.09f }, { 4500, 500, 0.03f } },
		Ee[] = { { 280, 90, 1 }, { 2250, 180, 0.2f }, { 2900, 220, 0.16f }, { 3600, 300, 0.08f }, { 4900, 500, 0.03f } },
		Oo[] = { { 320, 90, 1 }, { 750, 120, 0.25f }, { 2300, 250, 0.03f }, { 3200, 300, 0.02f }, { 4300, 500, 0.006f } };
	static const uint8_t Drawbars[] = { 8, 8, 8, 4, 0, 5, 0, 3, 0, 2, 0, 2, 0, 0, 0, 3 };	// harmonics 1 to 16
	m_fPitch = ShapeHz;
	m_nHarmonics = MostHarmonics;
	m_fHarmonic[0] = 0;
	for (unsigned n = 1; n <= MostHarmonics; n++)
	{
		const float x = (float) n;
		const TFormant *pFormant = 0;
		float f = 1 / x;
		switch (m_Spec.nShape)
		{
		case ShapeSquare:	if (n % 2 == 0) f = 0;				break;
		case ShapeTriangle:	f = n % 2 == 0 ? 0 : f / x;			break;
		case ShapePulse:	f *= fabsf (sinf ((float) Pi * 0.2f * x));	break;
		case ShapeOrgan:	f = n <= 16 ? Drawbars[n - 1] / 8.0f : 0;	break;
		case ShapeStrings:	pFormant = Strings;				break;
		case ShapeAh:		pFormant = Ah;					break;
		case ShapeEe:		pFormant = Ee;					break;
		case ShapeOo:		pFormant = Oo;					break;
		case ShapeBell:		f = n > 24 ? 0 : (n % 3 == 0 ? 0.35f : 1) * expf (-0.17f * x);	break;
		case ShapeHollow:	f = n % 4 == 1 ? f : n % 2 == 1 ? 0.4f * f : 0.06f * f;	break;
		default:		break;
		}
		if (pFormant != 0)
		{
			float g = 0.004f;
			for (unsigned k = 0; k < 5; k++)
			{
				const float d = (x * ShapeHz - pFormant[k].fHz) / pFormant[k].fWidth;
				g += pFormant[k].fLevel / (1 + d * d);
			}
			f = g * (m_Spec.nShape == ShapeStrings ? f : powf (x, -0.4f));
		}
		m_fHarmonic[n] = f;
	}
}

// What of the harmonics is formants: their mean over five
void CMaker::Smooth (void)
{
	static const float Weight[] = { 1, 2, 3, 2, 1 };
	for (int n = 1; n <= (int) m_nHarmonics; n++)
	{
		float fSum = 0, fAll = 0;
		for (int k = -2; k <= 2; k++)
		{
			if (n + k < 1 || n + k > (int) m_nHarmonics) continue;
			fSum += Weight[k + 2] * m_fHarmonic[n + k] * m_fHarmonic[n + k];
			fAll += Weight[k + 2];
		}
		m_fEnvelope[n] = fSum / fAll;
	}
	m_fEnvelope[0] = m_fEnvelope[1];
}

// --------------------------------------------------------------------------------------------
// The tables

// The pitch of each: a whole number of cycles in its length, so that harmonics as narrow as
// can be are in tune, and make one wave over and over
void CMaker::PlaceTables (void)
{
	for (unsigned k = 0; k < CWave::Tables; k++)
	{
		const float f = LowestHz * (1u << k) / CWave::s_fRate * (1u << m_pWave->m_nBits);
		m_pWave->m_nCycles[k] = f < 1 ? 1 : (unsigned) (f + 0.5f);
	}
}

// Harmonic n's power, over its band. A wide one goes to a coarser row of frequencies, so that
// none takes long; a band's power is the harmonic's however wide it is (its sound is not
// darker for being wider, as it is with the first PADsynth's levels)
void CMaker::Spread (unsigned n)
{
	const unsigned nBits = m_pWave->m_nBits, nTop = 1u << (nBits - 1);
	const float fCycles = (float) m_pWave->m_nCycles[m_nTable], fHzBin = CWave::s_fRate / (1u << nBits);
	const float x = (float) n, fPlace = powf (x, 1 + m_Spec.fStretch);
	const float fBin = fCycles * fPlace;
	if (!(fBin < MostOfRate * (1u << nBits)) || n > m_nHarmonics) return;

	float f = m_fHarmonic[n];
	const float fRatio = fCycles * fHzBin / m_fPitch;
	const float fMoved = x * powf (fRatio, m_Spec.fFormants);
	if (m_Spec.fFormants > 0)
	{
		if (fMoved >= m_nHarmonics) return;
		const unsigned k = (unsigned) fMoved;
		const float e = m_fEnvelope[k] + (m_fEnvelope[k + 1] - m_fEnvelope[k]) * (fMoved - k);
		f *= sqrtf (e / (m_fEnvelope[n] + 1e-20f));
	}
	f *= powf (x, m_Spec.fTilt * (1 / 6.0206f));
	if (n % 2 == 0 && m_Spec.fOdd > 0) f *= 1 - m_Spec.fOdd;
	if (n % 2 == 1 && n > 1 && m_Spec.fOdd < 0) f *= 1 + m_Spec.fOdd;
	const float fPower = f * f;
	if (!(fPower > 0) || !(fPower < 1e20f)) return;

	float w = 0.5f * (exp2f (m_Spec.fBandwidth / 1200) - 1) * fCycles * powf (x, m_Spec.fSpread);
	if (w < 0.3f) w = 0.3f;
	if (w > nTop / 8) w = nTop / 8;
	unsigned l = 0;
	while (w > 12 && l + 1 < m_nLevels) w *= 0.5f, l++;
	const float c = fBin / (1u << l);
	const int nMost = (nTop >> l) - 1;
	int nFrom = (int) ceilf (c - 3 * w), nTo = (int) floorf (c + 3 * w);
	if (nFrom < 1) nFrom = 1;
	if (nTo > nMost) nTo = nMost;
	float Band[80], fSum = 0;
	for (int k = nFrom; k <= nTo && k < nFrom + 80; k++)
	{
		const float d = (k - c) / w;
		fSum += Band[k - nFrom] = expf (-2 * d * d);
	}
	if (!(fSum > 1e-6f)) return;
	const float fScale = fPower / (fSum * (1u << l));
	for (int k = nFrom; k <= nTo && k < nFrom + 80; k++) m_pLevel[l][k] += Band[k - nFrom] * fScale;
	m_fPowerSum += fPower;
}

// Frequencies nFrom to nTo: each at its power, with a phase by chance (the same each time). Two
// tables go through one FFT, the one's sound the real part and the other's the imaginary. The
// higher ones are given what the B-spline that plays them (CToneGenerator::ReadTable) takes away
void CMaker::Phase (unsigned nFrom, unsigned nTo)
{
	const unsigned N = 1u << m_pWave->m_nBits;
	const float fScale = 32767 * Loudness * (m_fPowerSum > 0 ? (float) sqrt (0.5 / m_fPowerSum) : 0);
	const float fSquare = (float) (Pi * Pi) / ((float) N * N);
	const bool bSecond = m_nTable % 2 == 1;
	uint32_t r = (nFrom + 1) * 2654435761u ^ (m_nTable + 1) * 0x9E3779B1u;
	for (unsigned k = nFrom; k < nTo; k++)
	{
		r ^= r << 13, r ^= r >> 17, r ^= r << 5;
		const float u = (float) k * k * fSquare, fSpline = 1 - u * (1.0f / 6 - u * (1.0f / 120 - u * (1.0f / 5040)));	// (sin x / x)
		const float f = sqrtf (m_pPower[k]) * fScale / (fSpline * fSpline * fSpline * fSpline);
		const float a = f * m_Coarse[r >> 23].r, b = f * m_Coarse[r >> 23].i;
		TComplex &rUp = m_pWork[k], &rDown = m_pWork[N - k];
		if (!bSecond)	rUp.r = a, rUp.i = b, rDown.r = a, rDown.i = -b;
		else		rUp.r -= b, rUp.i += a, rDown.r += b, rDown.i += a;
	}
}

// --------------------------------------------------------------------------------------------

bool CMaker::Start (CWave *pWave, const char *pPath, const TWaveSpec &rSpec, bool bHeap)
{
	SetupTwiddles ();
	m_pWave = pWave;
	m_Spec = rSpec;
	m_bHeap = bHeap;
	const bool bFile = pPath != 0 && pPath[0] != 0;
	const unsigned N = 1u << pWave->m_nBits;
	const size_t nWork = N * sizeof *m_pWork, nPower = (N + 2 * Levels) * sizeof *m_pPower;
	uint8_t *p = (uint8_t *) (bHeap ? malloc (nWork + nPower) : CArena::Large ().Allocate (nWork + nPower));
	if (p == 0)
	{
		CWave::s_pError = "there is no memory for it";
		CWave::s_bNoMemory = true;
		return false;
	}
	m_pWork = (TComplex *) p;
	m_pPower = (float *) (p + nWork);
	m_pFrames = (float *) (m_pWork + N / 2);
	m_nLevels = 0;
	for (float *pLevel = m_pPower; m_nLevels < Levels && (N / 2 >> m_nLevels) >= 64; m_nLevels++)
	{
		m_pLevel[m_nLevels] = pLevel;
		pLevel += (N / 2 >> m_nLevels) + 2;
	}
	PlaceTables ();
	m_nTable = 0;
	pWave->m_fPitch = 0;
	if (!bFile)
	{
		Shape ();
		Smooth ();
		Go (Spreading);
		return true;
	}
	if (!OpenFile (pPath)) return false;
	Go (Reading);
	return true;
}

void CMaker::Stop (void)
{
	if (m_bFileOpen) f_close (&m_File);
	m_bFileOpen = false;
	if (m_pWork != 0)
	{
		if (m_bHeap) free (m_pWork);
		else CArena::Large ().Free (m_pWork);
	}
	m_pWork = 0;
	m_pWave = 0;
}

int CMaker::Step (float &rDone)
{
	const unsigned nBits = m_pWave->m_nBits, N = 1u << nBits, A = 1u << AnalysisBits;
	const unsigned nLength = N + CWave::Guard, Piece = 4096;
	rDone = 0;
	switch (m_Stage)
	{
	case Reading: {
		const int n = ReadFile ();
		if (n < 0) CWave::s_pError = "it cannot be read";
		if (n > 0)
		{
			f_close (&m_File);
			m_bFileOpen = false;
			Go (Windowing);
		}
		return n < 0 ? -1 : 0;
	}

	case Windowing: {			// (a cycle: over and over)
		const bool bCycle = m_nFrames <= CycleFrames;
		const unsigned nWindow = bCycle ? MostFrames : m_nFrames;
		for (unsigned nTo = m_n + Piece; m_n < nTo; m_n++)
		{
			float f = 0;
			if (m_n < nWindow) f = m_pFrames[bCycle ? m_n % m_nFrames : m_n] * (0.5f - 0.5f * cosf (2 * (float) Pi * m_n / nWindow));
			m_pWork[m_n].r = f, m_pWork[m_n].i = 0;
		}
		if (m_n >= A) Go (FirstFFT);
		return 0;
	}

	case FirstFFT:
		if (FFTStep (AnalysisBits, m_n++, 0, 0)) Go (Powers);
		return 0;

	case Powers: {				// (none below 20 Hz: an offset, a rumble; of one cycle, which has no pitch: the offset)
		const unsigned nLow = m_nFrames <= CycleFrames ? A / m_nFrames / 2 : (unsigned) (20 * A / m_fFileRate);
		for (unsigned nTo = m_n + Piece; m_n < nTo; m_n++)
		{
			const TComplex c = m_pWork[At (m_n, AnalysisBits)];
			m_pPower[m_n] = m_n > nLow ? c.r * c.r + c.i * c.i : 0;
		}
		if (m_n < A / 2) return 0;
		if (m_nFrames <= CycleFrames)
		{
			m_fPitch = m_fFileRate / m_nFrames;
			Go (Measuring);
		}
		else Go (Correlating);
		return 0;
	}

	case Correlating:
		for (unsigned nTo = m_n + Piece; m_n < nTo; m_n++)
		{
			m_pWork[m_n].r = m_n == A / 2 ? 0 : m_pPower[m_n < A / 2 ? m_n : A - m_n];
			m_pWork[m_n].i = 0;
		}
		if (m_n >= A) Go (SecondFFT);
		return 0;

	case SecondFFT:
		if (!FFTStep (AnalysisBits, m_n++, 0, 0)) return 0;
		if (!FindPitch ()) return -1;
		Go (Measuring);
		return 0;

	case Measuring: {
		Measure ();
		float fMost = 0;
		for (unsigned n = 1; n <= m_nHarmonics; n++) fMost = fmaxf (fMost, m_fHarmonic[n]);
		if (!(fMost > 1e-6f))
		{
			CWave::s_pError = "it is silent";
			return -1;
		}
		Smooth ();
		m_pWave->m_fPitch = m_fPitch;
		Go (Spreading);
		return 0;
	}

	case Spreading:
		if (m_n == 0)
		{
			memset (m_pPower, 0, (N + 2 * Levels) * sizeof *m_pPower);
			m_fPowerSum = 0;
		}
		for (unsigned i = 0; i < 32; i++) Spread (++m_n);
		if (m_n >= m_nHarmonics || powf (m_n, 1 + m_Spec.fStretch) * m_pWave->m_nCycles[m_nTable] > MostOfRate * N)
		{
			Go (Smoothing);
			m_n = m_nLevels - 1;
		}
		return 0;

	case Smoothing:				// the coarse rows into the finer ones
		if (m_n > 0)
		{
			const float *pFrom = m_pLevel[m_n];
			float *pTo = m_pLevel[m_n - 1];
			const unsigned nFrom = N / 2 >> m_n;
			for (unsigned k = 0; k < nFrom; k++)
			{
				pTo[2 * k] += pFrom[k];
				pTo[2 * k + 1] += 0.5f * (pFrom[k] + pFrom[k + 1]);
			}
			m_n--;
			return 0;
		}
		Go (Phasing);
		return 0;

	case Phasing:
		if (m_n == 0)
		{
			m_n = 1;
			if (m_nTable % 2 == 0) m_pWork[0].r = m_pWork[0].i = m_pWork[N / 2].r = m_pWork[N / 2].i = 0;
		}
		{
			const unsigned nTo = m_n + Piece < N / 2 ? m_n + Piece : N / 2;
			Phase (m_n, nTo);
			m_n = nTo;
		}
		if (m_n < N / 2) return 0;
		if (m_nTable++ % 2 == 0) Go (Spreading);
		else Go (TableFFT);
		return 0;

	case TableFFT: {			// (m_nTable is the next one)
		int16_t *pOdd = m_pWave->m_pTables + (m_nTable - 1) * nLength, *pEven = pOdd - nLength;
		rDone = 0.999f * m_nTable / CWave::Tables;
		if (!FFTStep (nBits, m_n++, pEven + 1, pOdd + 1)) return 0;
		for (int16_t *p = pEven; p <= pOdd; p += nLength) p[0] = p[N], p[N + 1] = p[1], p[N + 2] = p[2];
		Go (Spreading);
		return m_nTable >= CWave::Tables ? 1 : 0;
	}
	}
	return -1;
}

// --------------------------------------------------------------------------------------------

bool CWave::Make (unsigned nBits, const char *pPath, const TWaveSpec &rSpec, bool bHeap)
{
	const size_t nBytes = Tables * ((1u << nBits) + Guard) * sizeof *m_pTables;
	m_nBits = nBits;
	m_pTables = (int16_t *) (bHeap ? malloc (nBytes) : CArena::Large ().Allocate (nBytes));
	if (m_pTables == 0)
	{
		s_pError = "there is no memory for it";
		s_bNoMemory = true;
		return false;
	}
	return s_Maker.Start (this, pPath, rSpec, bHeap);
}

const CWave *CWave::Get (unsigned n)
{
	CWave &rBuiltin = s_Wave[0];
	if (!rBuiltin.m_bOpen)
	{
		rBuiltin.m_bOpen = true;
		static const TWaveSpec Spec = { ShapeSaw, 0, 0, 40, 1, 0, -3, 0, 0 };
		float fDone;
		int nResult = -1;
		if (rBuiltin.Make (BuiltinBits, 0, Spec, true)) while ((nResult = s_Maker.Step (fDone)) == 0) {}
		s_Maker.Stop ();
		if (nResult < 0)		// (no memory as the kernel starts: silence, and not no table)
		{
			free (rBuiltin.m_pTables);
			static int16_t Silence[Tables * ((1u << 4) + Guard)];
			rBuiltin.m_nBits = 4;
			rBuiltin.m_pTables = Silence;
			for (unsigned &r : rBuiltin.m_nCycles) r = 1;
		}
		rBuiltin.m_bReady = true;
	}
	return IsReady (n) ? &s_Wave[n] : &rBuiltin;
}

unsigned CWave::Open (const char *pPath, const TWaveSpec &rSpec)
{
	s_pError = "";
	s_bNoMemory = false;
	Get (0);
	if (s_Maker.GetWave () != 0)
	{
		s_pError = "another is being made";
		return 0;
	}
	unsigned n = 1;
	while (n <= MaxWaves && s_Wave[n].m_bOpen) n++;
	if (n > MaxWaves)
	{
		s_pError = "too many waves";
		s_bNoMemory = true;		// (one not used can be given up for it)
		return 0;
	}
	// (each as it can be used, whatever it was)
	auto Keep = [] (float f, float fLeast, float fMost) { return f >= fLeast ? f <= fMost ? f : fMost : fLeast; };
	TWaveSpec Spec = rSpec;
	Spec.nShape = Spec.nShape < 0 || Spec.nShape >= Shapes ? 0 : Spec.nShape;
	Spec.fPlace = Keep (Spec.fPlace, 0, 1);
	Spec.nRoot = Spec.nRoot < 0 ? 0 : Spec.nRoot > 127 ? 127 : Spec.nRoot;
	Spec.fBandwidth = Keep (Spec.fBandwidth, 0, 1200);
	Spec.fSpread = Keep (Spec.fSpread, 0, 3);
	Spec.fStretch = Keep (Spec.fStretch, -0.5f, 0.5f);
	Spec.fTilt = Keep (Spec.fTilt, -24, 24);
	Spec.fOdd = Keep (Spec.fOdd, -1, 1);
	Spec.fFormants = Keep (Spec.fFormants, 0, 1);
	s_Wave[n].m_bOpen = true;
	if (s_Wave[n].Make (Bits, pPath, Spec, false)) return n;
	Close (n);
	return 0;
}

float CWave::Step (unsigned n)
{
	if (IsReady (n)) return 1;
	if (n < 1 || n > MaxWaves || s_Maker.GetWave () != &s_Wave[n])
	{
		s_pError = "it is not being made";
		return -1;
	}
	float fDone = 0;
	const int nResult = s_Maker.Step (fDone);
	if (nResult < 0) return -1;
	if (nResult == 0) return fDone;
	s_Maker.Stop ();
	__atomic_store_n (&s_Wave[n].m_bReady, true, __ATOMIC_RELEASE);
	return 1;
}

void CWave::Close (unsigned n)
{
	if (n < 1 || n > MaxWaves || !s_Wave[n].m_bOpen) return;
	CWave &rWave = s_Wave[n];
	if (s_Maker.GetWave () == &rWave) s_Maker.Stop ();
	rWave.m_bReady = false;
	if (rWave.m_pTables != 0) CArena::Large ().Free (rWave.m_pTables);
	rWave.m_pTables = 0;
	rWave.m_bOpen = false;
}

unsigned CWave::ChooseTable (float fHz, int nNow) const
{
	const float f = log2f (fHz > 1 ? fHz : 1) - log2f (LowestHz);
	if (nNow >= 0 && nNow < (int) Tables && fabsf (f - nNow) < 0.58f) return nNow;
	const int n = (int) floorf (f + 0.5f);
	return n < 0 ? 0 : n >= (int) Tables ? Tables - 1 : n;
}

}
