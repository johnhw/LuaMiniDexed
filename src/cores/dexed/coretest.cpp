//
// coretest.cpp (the core dexed)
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

// For tests and benches (coreapi.h, CORE_TEST_FUNCTIONS): the operator kernels, a
// synth and the filters alone.
//
#include "luaapi.h"
#include "minidexed.h"
#include "tonegenerator.h"
#include "fm_op_kernel.h"
#include "fm_core.h"
#include "arctan.h"
#include <circle/timer.h>
#include <math.h>
#include <string.h>

// The synth's engine, or 0 before there is one
static CSynthEngine *Engine (void)
{
	CMiniDexed *pSynth = CLuaAPI::GetSynthesizer ();
	return pSynth != 0 ? pSynth->GetEngine () : 0;
}

// The test kernels' noise state (one, as one note's operator)
static FmNoise *TestNoise (void)
{
	static FmNoise Noise;
	static bool bSeeded = false;
	if (!bSeeded)
	{
		FmOpKernel::seed_noise (&Noise, 1);
		bSeeded = true;
	}
	return &Noise;
}

static uint8_t Byte (unsigned n) { return (uint8_t) (n < 256 ? n : 255); }

void md_test_op_kernel (unsigned nWave, unsigned nAmount, unsigned nWidth, int nSlot, const int32_t *pIn,
			int nPhase, int nFreq, int nGain, int32_t *pOut)
{
	if (pOut == 0) return;
	FmOpTables Tables = { FmOpKernel::table (nSlot - 1), 0, -1 };
	FmOpKernel::compute_wave (Byte (nWave), Byte (nAmount), &Tables, pOut, pIn,
				  nPhase, nFreq, nGain, nGain, false, TestNoise (), Byte (nWidth));
}

// One block of the feedback kernel (FmOpKernel::compute_fb_wave), at a
// cycle a block and full gain, from feedback state pFb (2 samples)
void md_test_op_kernel_fb (unsigned nWave, unsigned nAmount, unsigned nWidth, int nSlot, int nShift,
			   int32_t *pFb, int32_t *pOut)
{
	if (pFb == 0 || pOut == 0) return;
	FmOpTables Tables = { FmOpKernel::table (nSlot - 1), 0, -1 };
	FmOpKernel::compute_fb_wave (Byte (nWave), Byte (nAmount), &Tables,
				     pOut, 0, (1 << 24) / 64,
				     1 << 24, 1 << 24, pFb, nShift, false, TestNoise (), Byte (nWidth));
}

// (Dexed's render is CToneGenerator's to call)
class CBenchDexed final : public Dexed
{
public:
	CBenchDexed (uint8_t nNotes, int nRate, unsigned nOver)	// (0: as the engine)
	: Dexed (nNotes, nRate, nOver != 0 ? nOver : Engine ()->GetOversampling ()) {}
	using Dexed::getSamples;
	using Dexed::use_quick;
	void SeedNoise (void)
	{
		for (unsigned i = 0; i < max_notes; i++) voices[i].dx7_note->seedNoise ((uint64_t) (i + 1) << 32);
	}
};

unsigned md_test_synth_bench (const uint8_t *pVoice, unsigned nNotes, unsigned nEngine,
			      unsigned nBlocks, unsigned nRate, unsigned nOver, uint32_t *pHash)
{
	if (pVoice == 0 || nNotes == 0 || nNotes > CConfig::MaxNotes || nEngine > 2 || nRate == 0) return 0;
	// (only the engine's rate: Dexed's constructor sets the rate tables
	// every TG shares, which another left wrong until a reboot: E6)
	if (Engine () == 0 || nRate != Engine ()->GetSampleRate ()) return 0;
	CBenchDexed *pDexed = new CBenchDexed ((uint8_t) nNotes, nRate, nOver);
	if (pDexed == 0) return 0;
	uint8_t Voice[NUM_VOICE_PARAMETERS];
	memcpy (Voice, pVoice, sizeof Voice);
	pDexed->setEngineType ((uint8_t) nEngine);
	pDexed->seedPhase (1);
	pDexed->setMWController (99, 1, 0);	// the controllers set (no EG bias: else quiet)
	pDexed->setFCController (99, 0, 0);
	pDexed->setBCController (99, 0, 0);
	pDexed->setATController (99, 0, 0);
	pDexed->resetControllers ();
	pDexed->loadVoiceParameters (Voice);
	float Buffer[128];
	pDexed->getSamples (Buffer, 64);		// the load's refresh done (CToneGenerator)
	for (unsigned i = 0; i < nNotes; i++)
		pDexed->keydown ((uint8_t) (36 + i), 100);
	for (unsigned i = 0; i < 8; i++)		// the attacks begun, the caches warm
		pDexed->getSamples (Buffer, 64);
	uint32_t nHash = 2166136261u;
	unsigned nTotal = 0;
	// (two blocks a call where it can, as a chunk of the audio's: the same
	// samples as one at a time)
	for (unsigned i = 0; i < nBlocks; )
	{
		unsigned nFrames = i + 1 < nBlocks ? 128 : 64;
		unsigned nStart = CTimer::GetClockTicks ();
		pDexed->getSamples (Buffer, (uint16_t) nFrames);
		nTotal += CTimer::GetClockTicks () - nStart;
		i += nFrames / 64;
		for (unsigned j = 0; j < nFrames; j++)
		{
			uint32_t nBits;
			memcpy (&nBits, &Buffer[j], sizeof nBits);
			nHash = (nHash ^ nBits) * 16777619u;
		}
	}
	delete pDexed;
	if (pHash) *pHash = nHash;
	return nTotal;
}

// Tables for a test in the last slots, as they were again after it
struct TTestTables
{
	static const int Count = 4, First = FmOpKernel::TableSlots - Count;
	static const size_t Size = FmOpKernel::TableSize * 2 * sizeof (int32_t);
	uint8_t *pKept = new uint8_t[Count * Size];
	TTestTables (void)
	{
		if (pKept == 0) return;
		for (int i = 0; i < Count; i++)
		{
			memcpy (pKept + i * Size, FmOpKernel::table (First + i), Size);
			const float Amps[4] = { 1.0f, 0.2f * i, 0.5f - 0.1f * i, 0.3f };
			FmOpKernel::build_table (First + i, Amps, 0, 4);
		}
	}
	~TTestTables (void)
	{
		for (int i = 0; pKept != 0 && i < Count; i++)
			memcpy (const_cast<int32_t *> (FmOpKernel::table (First + i)), pKept + i * Size, Size);
		delete [] pKept;
	}
};

// The two engines of md_test_quick_notes get the same calls
static uint32_t Random (uint32_t *pState)
{
	uint32_t x = *pState;
	x ^= x << 13; x ^= x >> 17; x ^= x << 5;
	return *pState = x;
}

unsigned md_test_quick_notes (unsigned nSeed, unsigned nCalls, unsigned nRate, unsigned nOver,
			      uint32_t *pHash)
{
	if (nCalls == 0 || nRate == 0) return ~0u;
	if (Engine () == 0 || nRate != Engine ()->GetSampleRate ()) return ~0u;	// (as md_test_synth_bench)
	uint32_t nState = nSeed * 2654435761u + 12345;
	if (nState == 0) nState = 1;
	for (unsigned i = 0; i < 8; i++) Random (&nState);

	uint8_t Voice[NUM_VOICE_PARAMETERS] = { 0 };
	for (unsigned op = 0; op < 6; op++)
	{
		for (unsigned i = 0; i < 21; i++) Voice[op * 21 + i] = Random (&nState) % (dexed::CToneGenerator::VoiceByteMax (i) + 1u);
		// (loud enough to be heard, most of them; the rest of any level)
		if (Random (&nState) % 6) Voice[op * 21 + 16] = 75 + Random (&nState) % 25;
		if (Random (&nState) % 3) Voice[op * 21 + 14] = 0;
		if (Random (&nState) % 2) Voice[op * 21 + 4] = Voice[op * 21 + 5] = 99;
	}
	for (unsigned i = 0; i < 19; i++) Voice[126 + i] = Random (&nState) % (dexed::CToneGenerator::VoiceByteMax (126 + i) + 1u);
	if (Random (&nState) % 2) memset (Voice + 130, 50, 4);		// (no pitch EG)
	Voice[134] = nSeed % 32;
	Voice[NUM_VOICE_PARAMETERS - 1] = 0x3f;

	const uint8_t nNotes = 1 + Random (&nState) % 12;
	CBenchDexed *pDexed[2];
	for (unsigned k = 0; k < 2; k++)
	{
		CBenchDexed *p = pDexed[k] = new CBenchDexed (nNotes, nRate, nOver);
		if (p == 0) { if (k) delete pDexed[0]; return ~0u; }
		p->use_quick = k == 0;
		p->setEngineType (0);
		p->seedPhase (1);
		p->setMWController (99, 1, 0);
		p->setFCController (99, 0, 0);
		p->setBCController (99, 0, 0);
		p->setATController (99, 0, 0);
		p->resetControllers ();
		p->loadVoiceParameters (Voice);
	}
	#define BOTH(call) (pDexed[0]->call, pDexed[1]->call)
	// (waves on some operators, or all: each wave there is, tables, glides and lists)
	TTestTables *pTables = 0;
	if (nSeed / 128 % 2)
	{
		pTables = new TTestTables;
		if (pTables == 0 || pTables->pKept == 0) { delete pTables; for (CBenchDexed *p : pDexed) delete p; return ~0u; }
		const unsigned nSines = Random (&nState) % 4;	// (of 4 operators)
		for (unsigned op = 0; op < 6; op++)
		{
			if (Random (&nState) % 4 < nSines) continue;
			uint8_t Ext[OP_EXT_SIZE] = { 0 };
			const unsigned w = 1 + Random (&nState) % 15;
			Ext[OP_EXT_WAVE] = w < 12 ? w : FmOpKernel::FirstTableWave;
			Ext[OP_EXT_P1] = Random (&nState) % 100;
			Ext[OP_EXT_P2] = Random (&nState) % 100;
			Ext[OP_EXT_AMOUNT_VEL] = Random (&nState) % 8;
			BOTH (setOpExt (op, Ext));
			const int8_t f = TTestTables::First, Slots[4] = { f, (int8_t) (f + 1), (int8_t) (f + 2), (int8_t) (f + 3) };
			if (w >= 12) BOTH (setOpTables (op, Slots, w - 11));
		}
		BOTH (SeedNoise ());
	}
	static float Buffer[2][256];
	for (unsigned i = 0; i < 2; i++) pDexed[i]->getSamples (Buffer[i], 64);
	for (unsigned i = 0; i < nNotes; i++) BOTH (keydown (36 + 3 * i, 30 + 97 * i / nNotes));
	const unsigned nChange = nSeed / 32 % 4;		// (what else moves, by the seed)
	unsigned nDiffer = 0;
	uint32_t nHash = 2166136261u;
	for (unsigned c = 0; c < nCalls; c++)
	{
		uint32_t r = Random (&nState), v = Random (&nState);
		if (r % 4 == 0) BOTH (keydown (20 + v % 90, 1 + (v >> 8) % 127));
		if (r % 5 == 0) BOTH (keyup (20 + v % 90));
		if (nChange == 1 && r % 3 == 0) BOTH (setNoteGain (36 + 3 * (v % nNotes), (v >> 8) % 5 * 0.25f));
		// (oversampled, only down: a gain past full does not fit a float
		// exactly, and the quick path's longer runs then round apart)
		if (nChange == 2 && r % 3 == 0) BOTH (setOpGain (v % 6, (int) (v >> 8) % 40 - (nOver == 1 ? 20 : 39)));
		if (nChange == 3 && r % 3 == 0) { BOTH (setPitchbend ((int16_t) ((int) (v % 16383) - 8192))); BOTH (setModWheel (v >> 24 & 127)); BOTH (ControllersRefresh ()); }
		if (nChange == 3 && r % 5 == 1) BOTH (setOpPitch (v % 6, (int) (v >> 8) % 97 * 0.37f - 18.0f));
		if (nChange == 3 && r % 7 == 0) BOTH (setOPAll (v & 0x3f));
		// (the amounts too: a table's glides)
		if (pTables != 0 && r % 4 == 1) BOTH (setOpAmountOffset (v % 6, (int) (v >> 8) % 199 - 99));
		if (c == nCalls * 3 / 4) for (unsigned i = 0; i < 128; i++) BOTH (keyup (i));
		const unsigned nFrames = 64 * (1 + (r >> 16) % 4);
		for (unsigned k = 0; k < 2; k++) pDexed[k]->getSamples (Buffer[k], nFrames);
		if (memcmp (Buffer[0], Buffer[1], nFrames * sizeof (float)) != 0) nDiffer++;
		for (unsigned j = 0; j < nFrames; j++)
		{
			uint32_t nBits;
			memcpy (&nBits, &Buffer[0][j], sizeof nBits);
			nHash = (nHash ^ nBits) * 16777619u;
		}
	}
	#undef BOTH
	for (unsigned k = 0; k < 2; k++) delete pDexed[k];
	delete pTables;
	if (pHash) *pHash = nHash;
	return nDiffer;
}

unsigned md_test_filters (unsigned nSeed, unsigned nCalls, uint32_t *pHash)
{
	if (Engine () == 0) return ~0u;
	// 0 and 1: a side each, alone; 2 and 3: the two together; 4 to 6: as 0, 2 and 3, by
	// the way for a drive, though one so small that it is lost in the rounding
	enum { Filters = 7 };
	struct TFilters { PluginFx Fx[Filters]; PluginFxNL NL[Filters]; float Buffer[Filters][128]; };
	TFilters *p = new TFilters;
	if (p == 0) return ~0u;
	uint32_t nState = nSeed * 2654435761u + 12345, nHash = 2166136261u;
	const uint8_t nMode = nSeed % 3;
	const float fDrive = nSeed / 3 % 2 ? 0.5f : 0;
	for (unsigned k = 0; k < Filters; k++)
	{
		p->Fx[k].init (Engine ()->GetSampleRate ());
		p->NL[k].init (Engine ()->GetSampleRate ());
		p->Fx[k].Mode = nMode;
		p->NL[k].Drive = k >= 4 && fDrive == 0 ? 1e-15f : fDrive;
	}
	unsigned nDiffer = 0;
	for (unsigned c = 0; c < nCalls; c++)
	{
		if (c % 4 == 0)
		{
			const float fCutoff = Random (&nState) % 99 / 99.0f, fReso = Random (&nState) % 100 / 99.0f;
			const uint8_t nOut = Random (&nState) % 4;
			for (unsigned k = 0; k < Filters; k++)
			{
				p->Fx[k].Cutoff = fCutoff;
				p->Fx[k].Reso = fReso;
				p->NL[k].Output = nOut;
				p->NL[k].Poles = nOut + 1;
			}
		}
		const unsigned nFrames = c % 3 ? 128 : 64;
		// (from soft to far past what the classic's arctangent does in line)
		const float fLevel = nMode == 0 && c % 7 == 6 ? 200.0f : 1.0f;
		for (unsigned j = 0; j < nFrames; j++)
		{
			p->Buffer[0][j] = p->Buffer[2][j] = p->Buffer[4][j] = p->Buffer[5][j] = (int32_t) Random (&nState) * (fLevel / 2147483648.0f);
			p->Buffer[1][j] = p->Buffer[3][j] = p->Buffer[6][j] = (int32_t) Random (&nState) * (0.5f / 2147483648.0f);
		}
		for (unsigned k : { 0, 1, 4 })
		{
			p->Fx[k].process (p->Buffer[k], nFrames);
			if (nMode != 0) p->NL[k].process (p->Fx[k], p->Buffer[k], nFrames);
		}
		for (unsigned k : { 2, 5 })
		{
			PluginFx::processTwo (p->Fx[k], p->Fx[k + 1], p->Buffer[k], p->Buffer[k + 1], nFrames);
			if (nMode != 0) PluginFxNL::processTwo (p->NL[k], p->NL[k + 1], p->Fx[k], p->Buffer[k], p->Buffer[k + 1], nFrames);
		}
		const size_t nSize = nFrames * sizeof (float);
		bool bSame =    memcmp (p->Buffer[0], p->Buffer[4], nSize) == 0 && memcmp (p->Buffer[2], p->Buffer[5], nSize) == 0
			     && memcmp (p->Buffer[3], p->Buffer[6], nSize) == 0;
		// (the two sides together: the classic's the same bits; the others' sums are fused otherwise)
		for (unsigned j = 0; j < nFrames; j++)
			for (unsigned k = 0; k < 2; k++)
			{
				const float fApart = fabsf (p->Buffer[k][j] - p->Buffer[k + 2][j]);
				if (!(fApart <= (nMode == 0 ? 0 : 1e-5f))) bSame = false;
			}
		if (!bSame) nDiffer++;
		for (unsigned j = 0; j < nFrames; j++)
		{
			uint32_t nBits;
			memcpy (&nBits, &p->Buffer[0][j], sizeof nBits);
			nHash = (nHash ^ nBits) * 16777619u;
		}
	}
	delete p;
	if (pHash) *pHash = nHash;
	return nDiffer;
}

unsigned md_test_arctan (uint32_t nFrom, uint32_t nTo, uint32_t nStep)
{
	unsigned nDiffer = 0;
	for (uint64_t n = nFrom; nStep != 0 && n < nTo; n += nStep)
		for (uint32_t nBits : { (uint32_t) n, (uint32_t) n | 0x80000000u })
		{
			float x, a;
			memcpy (&x, &nBits, sizeof x);
			a = atanf (x);
			const float b = arctan (x);
			if (memcmp (&a, &b, sizeof a) != 0) nDiffer++;
		}
	return nDiffer;
}

unsigned md_test_filter_bench (unsigned nMode, unsigned nCutoff, unsigned nReso, unsigned nDrive,
			       unsigned nOut, unsigned nBlocks, uint32_t *pHash)
{
	if (nMode > 3 || Engine () == 0) return 0;
	PluginFx *pFx = new PluginFx;
	PluginFxNL *pNL = new PluginFxNL;
	COverdrive *pDrive = new COverdrive;
	if (pFx == 0 || pNL == 0 || pDrive == 0) { delete pFx; delete pNL; delete pDrive; return 0; }
	pDrive->init (Engine ()->GetSampleRate ());
	pDrive->Want = nDrive;
	pFx->init (Engine ()->GetSampleRate ());
	pNL->init (Engine ()->GetSampleRate ());
	pFx->Cutoff = nCutoff >= 99 ? 1.0f : nCutoff / 99.0f;
	pFx->Reso = nReso / 99.0f;
	pFx->Mode = (uint8_t) nMode;			// (as Dexed::setFilterMode)
	pNL->Drive = nDrive / 99.0f;
	pNL->Output = (uint8_t) (nOut & 3);
	pNL->Poles = (uint8_t) (nOut < 1 ? 1 : nOut > 4 ? 4 : nOut);
	float Buffer[128];
	uint32_t nNoise = 1, nHash = 2166136261u;
	unsigned nTotal = 0;
	for (unsigned i = 0; i < nBlocks; )		// (two blocks a call, as the TGs have them)
	{
		unsigned nFrames = i + 1 < nBlocks ? 128 : 64;
		for (unsigned j = 0; j < nFrames; j++)
		{
			nNoise = nNoise * 1664525u + 1013904223u;
			Buffer[j] = (int32_t) nNoise * (0.5f / 2147483648.0f);
		}
		unsigned nStart = CTimer::GetClockTicks ();
		if (nMode == 3)					// (as Dexed::getSamples)
		{
			if (pDrive->active ()) pDrive->process (Buffer, (uint16_t) nFrames);
		}
		else
		{
			pFx->process (Buffer, (uint16_t) nFrames);
			if (pFx->Mode != 0) pNL->process (*pFx, Buffer, (uint16_t) nFrames);
		}
		nTotal += CTimer::GetClockTicks () - nStart;
		i += nFrames / 64;
		for (unsigned j = 0; j < nFrames; j++)
		{
			uint32_t nBits;
			memcpy (&nBits, &Buffer[j], sizeof nBits);
			nHash = (nHash ^ nBits) * 16777619u;
		}
	}
	delete pFx;
	delete pNL;
	delete pDrive;
	if (pHash) *pHash = nHash;
	return nTotal;
}
