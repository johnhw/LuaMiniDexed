//
// coreapi.cpp (the core dexed)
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

// The DX7 engine's natives (coreapi.h). Invalid arguments are ignored.
//
#include "luaapi.h"
#include "minidexed.h"
#include "fm_op_kernel.h"
#include "fm_core.h"
#include "tonegenerator.h"
#include <string.h>

using namespace dexed;

static CSynthEngine *Engine (void)
{
	CMiniDexed *pSynth = CLuaAPI::GetSynthesizer ();
	return pSynth != 0 ? pSynth->GetEngine () : 0;
}

// Lua's TG nTG (from 1), or 0: not an active one, or it plays another core
static CToneGenerator *TG (unsigned nTG)
{
	return Engine () != 0 ? static_cast<CToneGenerator *> (Engine ()->GetTG (nTG - 1, Info)) : 0;
}

// (1 to 6: OP1 to OP6)
static bool Op (unsigned nOp)	{ return nOp - 1 < 6; }

void md_tg_op_mask (unsigned nTG, unsigned nMask)
{
	CToneGenerator *pTG = TG (nTG);
	if (pTG) pTG->SetOPMask ((uint8_t) nMask);
}

void md_tg_voice_get (unsigned nTG, uint8_t *pVoice)
{
	CToneGenerator *pTG = TG (nTG);
	if (pTG && pVoice != 0) pTG->GetVoice (pVoice);
}

void md_tg_voice_load (unsigned nTG, const uint8_t *pVoice)
{
	CToneGenerator *pTG = TG (nTG);
	if (pTG && pVoice != 0) pTG->LoadVoice (pVoice);
}

void md_tg_voice_write (unsigned nTG, unsigned nOffset, const uint8_t *pData, unsigned nSize)
{
	CToneGenerator *pTG = TG (nTG);
	if (pTG && pData != 0) pTG->WriteVoice (nOffset, pData, nSize);
}

unsigned md_voice_byte_max (unsigned nOffset)
{
	return CToneGenerator::VoiceByteMax (nOffset);
}

// nOp counts from 1 as the TGs do (OP1..OP6)
void md_tg_op_ext_set (unsigned nTG, unsigned nOp, const uint8_t *pExt)
{
	CToneGenerator *pTG = TG (nTG);
	if (pTG && Op (nOp) && pExt != 0) pTG->setOpExt (nOp - 1, pExt);
}

void md_tg_op_ext_get (unsigned nTG, unsigned nOp, uint8_t *pExt)
{
	CToneGenerator *pTG = TG (nTG);
	if (pExt == 0) return;
	memset (pExt, 0, OP_EXT_SIZE);
	if (pTG && Op (nOp)) pTG->getOpExt (nOp - 1, pExt);
}

unsigned md_op_ext_max (unsigned nField)
{
	return Dexed::getOpExtMax ((uint8_t) (nField < 256 ? nField : 255));
}

int md_algorithm_set (unsigned n, const uint8_t *pProgram, unsigned nBytes)
{
	if (n < 33 || n > FmCore::Algorithms) return 0;
	if (pProgram == 0) return FmCore::set_extended ((int) n - 1, 0) ? 1 : 0;
	if (nBytes < 1) return 0;
	FmCore::ExtAlgorithm a;
	memset (&a, 0, sizeof a);
	a.steps = pProgram[0];
	if (a.steps < 1 || a.steps > 6 || nBytes != 1 + 18u * a.steps) return 0;
	for (unsigned i = 0; i < a.steps; i++)
	{
		const uint8_t *p = pProgram + 1 + 18 * i;
		FmCore::ExtStep &st = a.step[i];
		st.n = p[0], st.loop = p[1], st.level = p[2];
		st.trim = (int8_t) ((int) p[3] - 8);
		st.out = p[4], st.fresh = p[5];
		memcpy (st.ops, p + 6, 6);
		memcpy (st.in, p + 12, 6);
	}
	return FmCore::set_extended ((int) n - 1, &a) ? 1 : 0;
}

void md_key_curve_set (unsigned nCurve, const int8_t *pCurve)
{
	// (read at note on, on the audio cores: a curve half set plays a
	// note or two of both, as a voice edited while it plays)
	dx7_key_curve_set ((int) (nCurve <= DX7_KEY_CURVES ? nCurve : 0), pCurve);
}

double md_tx81z_freq (const uint8_t *pExt)
{
	return pExt != 0 ? tx81z_freq_value (pExt) : 0.0;
}

// Table slots count from 1, as Lua counts; 0 is none (the engine's -1)
int md_wave_table (int nSlot, const float *pAmps, const float *pPhases, unsigned nCount)
{
	if (Engine () == 0 || pAmps == 0 || nSlot < 1 || nSlot > (int) FmOpKernel::TableSlots)
	{
		return 0;
	}
	return CToneGenerator::BuildWaveTable (Engine (), nSlot - 1, pAmps, pPhases, nCount) ? 1 : 0;
}

unsigned md_wave_table_slots (void)
{
	return FmOpKernel::TableSlots;
}

void md_tg_op_tables_set (unsigned nTG, unsigned nOp, const int8_t *pSlots, unsigned nCount)
{
	CToneGenerator *pTG = TG (nTG);
	if (pTG == 0 || !Op (nOp))
	{
		return;
	}
	int8_t Slots[FmTableSeq::Most];
	unsigned n = pSlots == 0 ? 0 : nCount < sizeof Slots ? nCount : sizeof Slots;
	for (unsigned i = 0; i < n; i++)
	{
		Slots[i] = pSlots[i] > 0 ? pSlots[i] - 1 : -1;	// (-1: none, the list ends there)
	}
	pTG->setOpTables (nOp - 1, Slots, (int) n);
}

unsigned md_tg_op_tables_get (unsigned nTG, unsigned nOp, int8_t *pSlots)
{
	CToneGenerator *pTG = TG (nTG);
	if (pTG == 0 || !Op (nOp))
	{
		return 0;
	}
	const FmTableSeq *pSeq = pTG->getOpTables (nOp - 1);
	for (int i = 0; pSlots != 0 && i < pSeq->n; i++)
	{
		pSlots[i] = pSeq->slots[i] + 1;
	}
	return pSeq->n;
}

int md_tg_op_table_get (unsigned nTG, unsigned nOp)
{
	CToneGenerator *pTG = TG (nTG);
	return pTG && Op (nOp) ? pTG->getOpTable (nOp - 1) + 1 : 0;
}

void md_tg_op_amount_offset (unsigned nTG, unsigned nOp, int nOffset)
{
	CToneGenerator *pTG = TG (nTG);
	if (pTG && Op (nOp)) pTG->setOpAmountOffset (nOp - 1, nOffset);	// (held to -99..99)
}

void md_tg_op_gain (unsigned nTG, unsigned nOp, int nGain)
{
	CToneGenerator *pTG = TG (nTG);
	if (pTG && Op (nOp)) pTG->setOpGain (nOp - 1, nGain);		// (held to -99..99)
}

void md_tg_op_pitch (unsigned nTG, unsigned nOp, float fSemitones)
{
	CToneGenerator *pTG = TG (nTG);
	if (pTG && Op (nOp)) pTG->setOpPitch (nOp - 1, fSemitones);	// (held to -48..48)
}

