//
// tonegenerator.cpp (the core pad)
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
#include "tonegenerator.h"
#include <math.h>
#include <stdio.h>
#include <string.h>
#ifdef __ARM_NEON
#include <arm_neon.h>
#endif

static const float NoteLevel = 0.36f;		// a table's full scale: a note's mean is then about -24 dB
static const float WheelSemitones = 0.5f;	// the controllers' vibrato, at the most
static const float WheelCutoff = 48;		// and what they add to the cutoff, semitones
static const float FadeSeconds = 0.06f;		// from one wave, or table, to the next
static const float Silent = 5e-5f;
// Numbers done at once: NEON's on every Pi but the first
typedef float V4 __attribute__ ((vector_size (16)));
typedef int32_t I4 __attribute__ ((vector_size (16)));
typedef uint32_t U4 __attribute__ ((vector_size (16)));

// Four samples of each of four places: the first of each, the second, the third, the fourth
static inline void Four (const int16_t *p0, const int16_t *p1, const int16_t *p2, const int16_t *p3, V4 &a, V4 &b, V4 &c, V4 &d)
{
#ifdef __ARM_NEON				// (the compiler does this one sample at a time)
	const int16x4x2_t p = vzip_s16 (vld1_s16 (p0), vld1_s16 (p2)), q = vzip_s16 (vld1_s16 (p1), vld1_s16 (p3));
	const int16x4x2_t r = vzip_s16 (p.val[0], q.val[0]), s = vzip_s16 (p.val[1], q.val[1]);
	a = vcvtq_f32_s32 (vmovl_s16 (r.val[0]));
	b = vcvtq_f32_s32 (vmovl_s16 (r.val[1]));
	c = vcvtq_f32_s32 (vmovl_s16 (s.val[0]));
	d = vcvtq_f32_s32 (vmovl_s16 (s.val[1]));
#else
	a = (V4) { (float) p0[0], (float) p1[0], (float) p2[0], (float) p3[0] };
	b = (V4) { (float) p0[1], (float) p1[1], (float) p2[1], (float) p3[1] };
	c = (V4) { (float) p0[2], (float) p1[2], (float) p2[2], (float) p3[2] };
	d = (V4) { (float) p0[3], (float) p1[3], (float) p2[3], (float) p3[3] };
#endif
}

enum { FilterOff, FilterLow12, FilterLow24, FilterBand, FilterHigh, FilterTypes };

const char *const CToneGenerator::VoiceParamName[ParamCount] =
{
	"wave.file",
	"level", "width", "coarse", "fine", "velocity",
	"env.attack", "env.decay", "env.sustain", "env.release",
	"filter.type", "filter.cutoff", "filter.resonance", "filter.track", "filter.velocity",
	"filter_env.depth", "filter_env.attack", "filter_env.decay", "filter_env.sustain", "filter_env.release",
	"pitch_env.depth", "pitch_env.attack", "pitch_env.decay", "pitch_env.sustain", "pitch_env.release",
	"lfo.rate", "lfo.pitch", "lfo.level", "lfo.cutoff",
};

CToneGenerator *CToneGenerator::s_pTG[MaxTGs];

CToneGenerator::CToneGenerator (unsigned nMaxNotes, unsigned nSampleRate, unsigned nOversampling,
				unsigned nTG, unsigned nType)
:	CTGNotes (nMaxNotes, nSampleRate),
	m_nRandom (0x2545F491u * (nTG + 1) | 1)
{
	CWave::SetRate (2.0f * nSampleRate);
	m_pWave = CWave::Get (0);
	if (nTG < MaxTGs) s_pTG[nTG] = this;
	float Any[ParamCount] = { 0 };			// (until Lua gives it a voice)
	Any[ParamWidth] = 100, Any[ParamVelocity] = 50, Any[ParamAttack] = 40, Any[ParamSustain] = 99, Any[ParamRelease] = 55;
	Any[ParamCutoff] = 135, Any[ParamLFORate] = 5;
	for (unsigned n = 0; n < ParamCount; n++) m_Param[n] = 0;
	LoadVoiceParams (Any);
}

CToneGenerator::~CToneGenerator (void)
{
	for (CToneGenerator *&rpTG : s_pTG) if (rpTG == this) rpTG = 0;
}

bool CToneGenerator::IsWaveUsed (const CWave *pWave)
{
	bool bUsed = false;
	for (CToneGenerator *pTG : s_pTG)
	{
		if (pTG != 0) pTG->Locked ([&]
		{
			if (pTG->m_pWave == pWave) bUsed = true;
			for (unsigned i = 0; i < MaxVoices; i++)
			{
				if (pTG->Sounds (i) && (pTG->m_Pad[i].Source[0].pWave == pWave || pTG->m_Pad[i].Source[1].pWave == pWave)) bUsed = true;
			}
		});
	}
	return bUsed;
}

void CToneGenerator::ClearWaves (void)
{
	for (CToneGenerator *pTG : s_pTG)
	{
		if (pTG == 0) continue;
		pTG->ClearSound ();
		pTG->SetVoiceParam (ParamWave, 0);
	}
}

void CToneGenerator::OnVoiceParam (unsigned n, float fValue)
{
	m_Param[n] = fValue;
	if (n == ParamWave) m_pWave = CWave::Get ((unsigned) Param (ParamWave, 0, CWave::MaxWaves));
	else if (n >= ParamAttack && n <= ParamRelease) UpdateTimes (EnvLevel);
	else if (n >= ParamFilterAttack && n <= ParamFilterRelease) UpdateTimes (EnvFilter);
	else if (n >= ParamPitchAttack && n <= ParamPitchRelease) UpdateTimes (EnvPitch);
}

// 0..99 as 1 ms to 30 s; the decay's and release's to 1/1000 (-60 dB)
void CToneGenerator::UpdateTimes (unsigned nEnv)
{
	static const unsigned First[Envs] = { ParamAttack, ParamFilterAttack, ParamPitchAttack };
	const unsigned n = First[nEnv];
	auto Blocks = [this] (float f) { return m_fSampleRate * 0.001f * powf (30000.0f, f * (1.0f / 99.0f)) / BlockFrames; };
	TTimes &rTimes = m_Times[nEnv];
	rTimes.fAttack = 1.0f / Blocks (Param (n, 0, 99));
	rTimes.fDecay = expf (-6.9f / Blocks (Param (n + 1, 0, 99)));
	const float f = Param (n + 2, 0, 99) * (1.0f / 99.0f);
	rTimes.fSustain = nEnv == EnvLevel ? f * f : f;
	rTimes.fRelease = expf (-6.9f / Blocks (Param (n + 3, 0, 99)));
}

// A block on
inline float CToneGenerator::MoveEnv (TEnv &rEnv, const TTimes &rTimes, bool bReleased)
{
	if (bReleased) rEnv.bAttack = false;
	if (rEnv.bAttack)
	{
		rEnv.f += rTimes.fAttack;
		if (rEnv.f >= 1.0f) rEnv.f = 1.0f, rEnv.bAttack = false;
	}
	else if (bReleased)	rEnv.f *= rTimes.fRelease;
	else			rEnv.f = rTimes.fSustain + (rEnv.f - rTimes.fSustain) * rTimes.fDecay;
	return rEnv.f;
}

void CToneGenerator::SetPhases (TSource &rSource)
{
	for (uint32_t &rPhase : rSource.nPhase)
	{
		m_nRandom ^= m_nRandom << 13, m_nRandom ^= m_nRandom >> 17, m_nRandom ^= m_nRandom << 5;
		rPhase = m_nRandom;
	}
	rSource.nPhase[1] = rSource.nPhase[0] + 0x40000000u + (rSource.nPhase[1] >> 1);		// (far from the other)
}

void CToneGenerator::StartNote (unsigned i, bool bIdle)
{
	TPad &rPad = m_Pad[i];
	const float f = m_Note[i].uchVelocity * (1.0f / 127.0f);
	rPad.fVelocity = f;
	rPad.bReleased = false;
	if (!Sounds (i))
	{
		m_nSounds |= 1u << i;
		rPad.Source[0].pWave = rPad.Source[1].pWave = 0;
		rPad.fFade = 1;
		rPad.fGainNow = 0;
		rPad.fPitch = 60;		// (it may be stopped before it is rendered)
		rPad.bFilter = false;
		SetPhases (rPad.Source[0]);
		rPad.fLFO = rPad.Source[0].nPhase[0] * (1.0f / 4294967296.0f);
		for (TEnv &rEnv : rPad.Env) rEnv.f = 0;
	}
	for (TEnv &rEnv : rPad.Env) rEnv.bAttack = true;	// (from where they are)
}

void CToneGenerator::ReleaseNote (unsigned i)	{ m_Pad[i].bReleased = true; }

// (it fades over a block, not a click: RenderNote)
void CToneGenerator::StopNote (unsigned i)
{
	for (TEnv &rEnv : m_Pad[i].Env) rEnv.f = 0;
	m_Pad[i].bReleased = true;
}

void CToneGenerator::ClearSound (void)
{
	Locked ([&]
	{
		m_nSounds = 0;
		for (unsigned i = 0; i < MaxVoices; i++) End (i);
		for (CHalfBand &rDown : m_Down) rDown.Clear ();
	});
}

float CToneGenerator::GetLevel (unsigned i)
{
	return Sounds (i) ? m_Pad[i].fGainNow * (1.0f / NoteLevel) : 0;
}

// nFrames of a table at a pitch, both sides; between its samples a cubic B-spline of the four nearest.
// What that takes from the top is in the table already (CMaker::Phase), and its images are the softest
// that four samples can give: 46 dB down at 20 kHz, 76 dB at 10 kHz
void CToneGenerator::ReadTable (TSource &rSource, float fHz, V2 *pOut, unsigned nFrames)
{
	const CWave *pWave = rSource.pWave;
	const int16_t *pTable = pWave->GetTable (rSource.nTable);
	const unsigned nShift = pWave->GetPhaseShift ();
	float fStep = fHz / (2.0f * m_fSampleRate * pWave->GetCycles (rSource.nTable));	// (of the whole table)
	if (!(fStep < 0.1f)) fStep = 0.1f;
	const uint32_t nStep = (uint32_t) (fStep * 4294967296.0f), nMask = (1u << nShift) - 1;
	const float fPart = 1.0f / (1u << nShift);
	uint32_t nPhase[2] = { rSource.nPhase[0], rSource.nPhase[1] };
	for (unsigned c = 0; c < 2; c++) rSource.nPhase[c] += nFrames * nStep;
	const U4 Steps = { 0, nStep, 2 * nStep, 3 * nStep };
	for (unsigned k = 0; k < nFrames; k += 4)	// (pOut has room for a few more)
	{
		V4 y[2];
		for (unsigned c = 0; c < 2; c++)
		{
			const uint32_t n = nPhase[c];
			nPhase[c] = n + 4 * nStep;
			const V4 t = __builtin_convertvector ((I4) ((n + Steps) & nMask), V4) * fPart;
			V4 a, b, d, e;
			Four (pTable + (n >> nShift) - 1, pTable + ((n + nStep) >> nShift) - 1, pTable + ((n + 2 * nStep) >> nShift) - 1,
			      pTable + ((n + 3 * nStep) >> nShift) - 1, a, b, d, e);
			const V4 fSum = a + d;
			const V4 c0 = (1.0f / 6) * fSum + (2.0f / 3) * b, c1 = 0.5f * (d - a), c2 = 0.5f * fSum - b,
				 c3 = (1.0f / 6) * (e - a) + 0.5f * (b - d);
			y[c] = ((c3 * t + c2) * t + c1) * t + c0;
		}
		const V4 z[2] = { __builtin_shuffle (y[0], y[1], (I4) { 0, 4, 1, 5 }), __builtin_shuffle (y[0], y[1], (I4) { 2, 6, 3, 7 }) };
		memcpy (pOut + k, z, sizeof z);
	}
}

// Andrew Simper's state variable filter, one or two of it, its numbers going to the new
// ones over the block
void CToneGenerator::Filter (TPad &rPad, V2 *pSound, unsigned nFrames, float fCutoff)
{
	const unsigned nType = (unsigned) (Param (ParamFilterType, 0, FilterTypes - 1) + 0.5f);
	if (nType == FilterOff)
	{
		rPad.bFilter = false;
		return;
	}
	float fHz = Hz (fCutoff < 0 ? 0 : fCutoff > 136 ? 136 : fCutoff);
	const float fMost = 0.9f * m_fSampleRate;		// (of twice that)
	if (fHz > fMost) fHz = fMost;
	const float g = tanf ((float) Pi * 0.5f * fHz / m_fSampleRate);
	const unsigned nStages = nType == FilterLow24 ? 2 : 1;
	// The resonance: 0 as flat as it can be, 99 a peak of 24 dB; and less of all the rest, so
	// that it does not get much louder
	const float fFlat = nType == FilterLow24 ? 0.7654f : 1.4142f;
	const float fResonance = Param (ParamResonance, 0, 99) * (1.0f / 99.0f);
	const float fDamping = fFlat * powf (0.0631f / fFlat, fResonance);
	const float fScale = powf (fDamping / fFlat, 0.4f) * (nType == FilterBand ? fDamping * 1.4f : 1);
	float Now[2][3], Step[2][3];
	float Damping[2];
	Damping[nStages - 1] = fDamping;
	if (nStages == 2) Damping[0] = 1.8478f;
	if (!rPad.bFilter) memset (rPad.z, 0, sizeof rPad.z);
	for (unsigned s = 0; s < nStages; s++)
	{
		const float a1 = 1 / (1 + g * (g + Damping[s]));
		const float To[3] = { a1, g * a1, g * g * a1 };
		for (unsigned n = 0; n < 3; n++)
		{
			Now[s][n] = rPad.bFilter ? rPad.fCoeff[s][n] : To[n];
			Step[s][n] = (To[n] - Now[s][n]) / nFrames;
			rPad.fCoeff[s][n] = To[n];
		}
	}
	if (nStages == 1) memcpy (rPad.fCoeff[1], rPad.fCoeff[0], sizeof rPad.fCoeff[0]);	// (the type may change)
	rPad.bFilter = true;

	// Both stages at once, left and right: the second takes what the first gave a sample ago
	V4 a[3], d[3];
	for (unsigned n = 0; n < 3; n++)
	{
		const unsigned s = nStages - 1;
		a[n] = (V4) { Now[0][n], Now[0][n], Now[s][n], Now[s][n] };
		d[n] = (V4) { Step[0][n], Step[0][n], Step[s][n], Step[s][n] };
	}
	V4 z1 = rPad.z[0], z2 = rPad.z[1], fLow = rPad.z[2];
	if (nStages == 2)
	{
		for (unsigned k = 0; k < nFrames; k++)
		{
			for (unsigned n = 0; n < 3; n++) a[n] += d[n];
			V4 x;
			memcpy (&x, pSound + k, sizeof x);		// (the next one, too)
			x = __builtin_shuffle (x * fScale, fLow, (I4) { 0, 1, 4, 5 });
			const V4 v3 = x - z2;
			const V4 v1 = a[0] * z1 + a[1] * v3;
			fLow = z2 + a[1] * z1 + a[2] * v3;
			z1 = v1 + v1 - z1;
			z2 = fLow + fLow - z2;
			const V4 y = __builtin_shuffle (fLow, fLow, (I4) { 2, 3, 2, 3 });
			memcpy (pSound + k, &y, sizeof pSound[k]);
		}
	}
	else
	{
		// (what comes out: the input, the band and the low, each times one of these)
		const float m0 = nType == FilterHigh ? 1 : 0, m1 = nType == FilterHigh ? -fDamping : nType == FilterBand ? 1 : 0,
			    m2 = nType == FilterHigh ? -1 : nType == FilterBand ? 0 : 1;
		for (unsigned k = 0; k < nFrames; k++)
		{
			for (unsigned n = 0; n < 3; n++) a[n] += d[n];
			const V4 x = { pSound[k][0] * fScale, pSound[k][1] * fScale, 0, 0 }, v3 = x - z2;
			const V4 v1 = a[0] * z1 + a[1] * v3;
			fLow = z2 + a[1] * z1 + a[2] * v3;
			z1 = v1 + v1 - z1;
			z2 = fLow + fLow - z2;
			const V4 y = m0 * x + m1 * v1 + m2 * fLow;
			pSound[k][0] = y[0], pSound[k][1] = y[1];
		}
	}
	rPad.z[0] = z1, rPad.z[1] = z2, rPad.z[2] = fLow;
}

// Adds note i to pWork, nFrames of twice the rate. fShared: the semitones that all have
void CToneGenerator::RenderNote (unsigned i, V2 *pWork, unsigned nFrames, float fShared)
{
	TPad &rPad = m_Pad[i];
	const TNote &rNote = m_Note[i];
	const bool bOn = IsOn (i);			// (else it was stopped, and fades over this block)
	float Env[Envs];
	for (unsigned n = 0; n < Envs; n++) Env[n] = MoveEnv (rPad.Env[n], m_Times[n], rPad.bReleased);
	float fPhase = m_fLFO + rPad.fLFO;
	fPhase -= floorf (fPhase);
	const float fLFO = 4 * fabsf (fPhase - 0.5f) - 1;
	if (bOn)
	{
		rPad.fPitch =   NotePitch (i, fShared, nFrames / 2)
			      + fLFO * (Param (ParamLFOPitch, 0, 1200) * 0.01f + Sourced (SourcePitch) * WheelSemitones)
			      + Env[EnvPitch] * Param (ParamPitchDepth, -48, 48);
	}
	const float fHz = Hz (rPad.fPitch < -40 ? -40 : rPad.fPitch > 150 ? 150 : rPad.fPitch);

	// Another wave, or its table for another pitch: from the one to the other
	TSource &rNow = rPad.Source[0], &rWas = rPad.Source[1];
	if (rPad.fFade >= 1)
	{
		rWas.pWave = 0;
		const int nTable = m_pWave->ChooseTable (fHz, rNow.pWave != 0 ? rNow.nTable : -1);
		if (rNow.pWave != m_pWave || rNow.nTable != nTable)
		{
			if (rNow.pWave != 0)
			{
				rWas = rNow;
				rPad.fFade = 0;
				SetPhases (rNow);
			}
			rNow.pWave = m_pWave;
			rNow.nTable = nTable;
		}
	}
	V2 Sound[2 * BlockFrames + 4];
	ReadTable (rNow, fHz, Sound, nFrames);
	if (rPad.fFade < 1)
	{
		V2 Before[2 * BlockFrames + 4];
		ReadTable (rWas, fHz, Before, nFrames);
		const float fTo = rPad.fFade + nFrames / (2 * m_fSampleRate * FadeSeconds), f1 = fTo < 1 ? fTo : 1;
		// (nothing in the one is like the other: as loud all the way)
		const float a0 = sinf (rPad.fFade * HalfPi), a1 = sinf (f1 * HalfPi),
			    b0 = cosf (rPad.fFade * HalfPi), b1 = cosf (f1 * HalfPi);
		const float da = (a1 - a0) / nFrames, db = (b1 - b0) / nFrames;
		float a = a0, b = b0;
		for (unsigned k = 0; k < nFrames; k++)
		{
			a += da, b += db;
			Sound[k] = Sound[k] * a + Before[k] * b;
		}
		rPad.fFade = f1;
	}

	Filter (rPad, Sound, nFrames,
		  Param (ParamCutoff, 0, 136) + (rPad.fPitch - 60) * Param (ParamTrack, 0, 100) * 0.01f
		+ Env[EnvFilter] * Param (ParamFilterDepth, -120, 120)
		+ (rPad.fVelocity - 1) * Param (ParamFilterVelocity, 0, 99) * (72.0f / 99.0f)
		+ fLFO * Param (ParamLFOCutoff, 0, 120) + Sourced (SourceEGBias) * WheelCutoff);

	float fGain = 0;
	if (bOn)
	{
		const float fVelocity = powf (rPad.fVelocity, Param (ParamVelocity, 0, 99) * (2.0f / 99.0f));
		const float fTremolo = 1.0f - 0.5f * (1.0f - fLFO) * Param (ParamLFOLevel, 0, 99) * (1.0f / 99.0f);
		fGain = NoteLevel * Env[EnvLevel] * fVelocity * fTremolo * rNote.fGain;
	}
	const float fStep = (fGain - rPad.fGainNow) * (1.0f / 32768.0f) / nFrames;
	float f = rPad.fGainNow * (1.0f / 32768.0f);
	for (unsigned k = 0; k < nFrames; k++)
	{
		f += fStep;
		pWork[k] += Sound[k] * f;
	}
	rPad.fGainNow = fGain;
	if (!bOn) m_nSounds &= ~(1u << i);
	else if (!rPad.Env[EnvLevel].bAttack && Env[EnvLevel] < Silent)	// (let go, or it has died away)
	{
		m_nSounds &= ~(1u << i);
		End (i);
	}
}

bool CToneGenerator::Render (float *pBuffer, unsigned nFrames)
{
	m_SpinLock.Acquire ();
	Take ();
	RenderEvents (nFrames, [&] (unsigned nPos, unsigned nCount)
	{
		for (unsigned nEnd = nPos + nCount; nPos < nEnd; nPos += BlockFrames)
		{
			const unsigned n = nEnd - nPos < BlockFrames ? nEnd - nPos : BlockFrames;
			float *pLeft = pBuffer + nPos, *pRight = pLeft + nFrames;
			m_fLFO += Param (ParamLFORate, 0, 100) * n / m_fSampleRate;
			m_fLFO -= floorf (m_fLFO);

			if (m_nSounds == 0 && ++m_nQuiet > 16)	// (what the filters down still had is out)
			{
				memset (pLeft, 0, n * sizeof *pLeft);
				memset (pRight, 0, n * sizeof *pRight);
				continue;
			}
			if (m_nSounds != 0) m_nQuiet = 0;

			const float fShared = SharedPitch () + Param (ParamCoarse, -48, 48) + Param (ParamFine, -100, 100) * 0.01f;
			V2 Work[2 * BlockFrames];
			memset (Work, 0, sizeof Work);
			for (unsigned i = 0; i < MaxVoices; i++) if (Sounds (i)) RenderNote (i, Work, 2 * n, fShared);

			// The width. The sides have nothing in common: as loud, whatever it is
			const float fGain = powf (10.0f, Param (ParamLevel, -96, 24) * 0.05f);
			const float fWidth = Param (ParamWidth, 0, 100) * 0.01f;
			const float fSide = 0.5f * fWidth * fGain, fMid = 0.5f * sqrtf (2 - fWidth * fWidth) * fGain;
			const float fSideStep = (fSide - m_fSideNow) / (2 * n), fMidStep = (fMid - m_fMidNow) / (2 * n);
			float Left[2 * BlockFrames], Right[2 * BlockFrames];
			for (unsigned k = 0; k < 2 * n; k++)
			{
				m_fSideNow += fSideStep;
				m_fMidNow += fMidStep;
				const float m = (Work[k][0] + Work[k][1]) * m_fMidNow, s = (Work[k][0] - Work[k][1]) * m_fSideNow;
				Left[k] = m + s;
				Right[k] = m - s;
			}
			m_fSideNow = fSide;
			m_fMidNow = fMid;
			m_Down[0].Process (Left, pLeft, n);
			m_Down[1].Process (Right, pRight, n);
		}
	});
	m_SpinLock.Release ();
	ApplyGain (pBuffer, nFrames);
	return false;
}

unsigned CToneGenerator::Dump (char *pBuffer, unsigned nSize)
{
	const CWave *pWave = m_pWave;		// (core 0's own to change)
	return snprintf (pBuffer, nSize, "pad wave %u of %.2f Hz, cutoff %g", (unsigned) Param (ParamWave, 0, CWave::MaxWaves),
			 (double) pWave->GetPitch (), (double) m_Param[ParamCutoff]);
}
