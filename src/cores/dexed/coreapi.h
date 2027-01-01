//
// coreapi.h (the core dexed)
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

// The DX7 engine's natives, for Lua (lua_support/luaapi.h: X (return type, name,
// (parameters)), and its rules): coreapi.cpp, coretest.cpp. TGs count from 1.
//
#ifndef _dexed_coreapi_h
#define _dexed_coreapi_h

#define DEXED_FUNCTIONS(X)							\
	X (void, md_tg_op_mask, (unsigned nTG, unsigned nMask)) \
	/* The voice (156 bytes; lua/dx7voice.lua does the voice SysEx and the */ \
	/* parameters): md_tg_voice_get reads it, md_tg_voice_load loads a whole one */ \
	/* (all operators on), md_tg_voice_write changes nSize bytes from nOffset */ \
	X (void, md_tg_voice_get, (unsigned nTG, uint8_t *pVoice)) \
	X (void, md_tg_voice_load, (unsigned nTG, const uint8_t *pVoice)) \
	X (void, md_tg_voice_write, (unsigned nTG, unsigned nOffset, const uint8_t *pData, unsigned nSize)) \
	/* The largest value of a voice byte (0..155; 0 past them): the engine */ \
	/* holds every byte loaded or written to it (lua/voices.lua's Max) */ \
	X (unsigned, md_voice_byte_max, (unsigned nOffset)) \
	/* An operator's extension past the DX7 voice (nOp 1..6 is OP1..OP6; */ \
	/* 13 bytes: wave, p1, p2, amount velocity, frequency system, TX81Z */ \
	/* coarse, fine, range, EG shift, key curve; OP1's: random pitch, */ \
	/* pitch EG range and velocity; notes/waves.md): each byte */ \
	/* held to md_op_ext_max (0 past them). md_tg_voice_load sets it to 0s. */ \
	X (void, md_tg_op_ext_set, (unsigned nTG, unsigned nOp, const uint8_t *pExt)) \
	X (void, md_tg_op_ext_get, (unsigned nTG, unsigned nOp, uint8_t *pExt)) \
	X (unsigned, md_op_ext_max, (unsigned nField)) \
	/* Key curve nCurve (1-16; an operator's key_curve): an output level */ \
	/* offset (-127..127) for each of the 128 notes, every TG's; 0: none */ \
	X (void, md_key_curve_set, (unsigned nCurve, const int8_t *pCurve)) \
	/* Algorithm n (33-128) of a script's, a program (lua/algorithms.lua, */ \
	/* FmCore::set_extended): nBytes = 1 + 18 * steps: steps, then each */ \
	/* step's n, loop, its loop's level (0-7; 8: the voice's feedback) and */ \
	/* trim + 8, out, fresh, ops[6] (0: OP6), in[6]; NULL: as algorithm 1 */ \
	/* again. 1, or 0 if n or the program is not valid (nothing changed). */ \
	X (int, md_algorithm_set, (unsigned n, const uint8_t *pProgram, unsigned nBytes)) \
	/* The frequency an extension's TX81Z system gives (the engine's tables): */ \
	/* the ratio (system 1), Hz (2), 0 for the DX7's own (lua/tx81z.lua) */ \
	X (double, md_tx81z_freq, (const uint8_t *pExt)) \
	/* Added to an operator's amount (-99..99) in every note, as it plays */ \
	X (void, md_tg_op_amount_offset, (unsigned nTG, unsigned nOp, int nOffset)) \
	/* Added to an operator's level (-99..99, 0.75 dB steps) in every note */ \
	X (void, md_tg_op_gain, (unsigned nTG, unsigned nOp, int nGain)) \
	/* Added to an operator's pitch (-48..48 semitones) in every note */ \
	X (void, md_tg_op_pitch, (unsigned nTG, unsigned nOp, float fSemitones)) \
	/* The harmonic tables (lua/waves.lua keeps the cache): md_wave_table */ \
	/* builds slot nSlot (1..md_wave_table_slots ()) from nCount */ \
	/* harmonics (pAmps, pPhases in radians; NULL: 0), peak 1; 0 if it */ \
	/* cannot, or an operator plays that slot. md_tg_op_tables_set sets the */ \
	/* nCount (at most 8; up to the first slot there is not) an operator plays when */ \
	/* its wave is a table wave (16 and up); 0: none, the sine, as */ \
	/* md_tg_voice_load leaves it. With 2 or more it morphs from the first */ \
	/* through them to the last by its amount (0..99). md_tg_op_tables_get: */ \
	/* how many, and their slots (pSlots: 8; may be NULL); md_tg_op_table_get: the first (0: none). */ \
	X (int, md_wave_table, (int nSlot, const float *pAmps, const float *pPhases, unsigned nCount)) \
	X (unsigned, md_wave_table_slots, (void)) \
	X (void, md_tg_op_tables_set, (unsigned nTG, unsigned nOp, const int8_t *pSlots, unsigned nCount)) \
	X (unsigned, md_tg_op_tables_get, (unsigned nTG, unsigned nOp, int8_t *pSlots)) \
	X (int, md_tg_op_table_get, (unsigned nTG, unsigned nOp))

// (Lua has these apart, as native.test)
#define DEXED_TEST_FUNCTIONS(X)							\
	/* For the tests: one block (64 samples) of an operator's kernel (msfa: */ \
	/* FmOpKernel), wave nWave (0: the sine) at nAmount and nWidth (the */ \
	/* noise wave's), with table nSlot (0: none), from nPhase by nFreq */ \
	/* (1 << 24 a cycle) at gain nGain (1 << 24: full), modulated by pIn */ \
	/* (64 values; NULL: none), into pOut. The noise goes on from call to */ \
	/* call (one state, seeded at boot). */ \
	X (void, md_test_op_kernel, (unsigned nWave, unsigned nAmount, unsigned nWidth, int nSlot, const int32_t *pIn, int nPhase, int nFreq, int nGain, int32_t *pOut)) \
	/* ... and of its feedback kernel, at a cycle a block and full gain, from */ \
	/* feedback state pFb (2 samples) with shift nShift */ \
	X (void, md_test_op_kernel_fb, (unsigned nWave, unsigned nAmount, unsigned nWidth, int nSlot, int nShift, int32_t *pFb, int32_t *pOut)) \
	/* The synth's cost (tests/hw/synthbench.lua): an engine of its own */ \
	/* (Dexed, nEngine: 0 msfa, 1 mki, 2 opl) playing voice pVoice (156 */ \
	/* bytes) as nNotes notes from 36, nBlocks blocks of 64 frames after a */ \
	/* warm-up. Returns the microseconds; *pHash: the output's hash. nRate */ \
	/* must be the system's sample rate: Dexed sets the EGs' and LFOs' */ \
	/* rates for every engine (0: none run). nOver: its oversampling (0: */ \
	/* the system's) */ \
	X (unsigned, md_test_synth_bench, (const uint8_t *pVoice, unsigned nNotes, unsigned nEngine, unsigned nBlocks, unsigned nRate, unsigned nOver, uint32_t *pHash)) \
	/* The quick path for the DX7's algorithms (fm_fast.h) against the */ \
	/* engine's own render: a random voice, notes and changes made from nSeed */ \
	/* (algorithm nSeed % 32 + 1; nSeed / 32: what else moves, and from 4 */ \
	/* on waves too), nCalls calls of 1-4 blocks, played both */ \
	/* ways. Returns how many calls' samples differ (0: none; ~0: not run); */ \
	/* *pHash: the output's hash */ \
	X (unsigned, md_test_quick_notes, (unsigned nSeed, unsigned nCalls, unsigned nRate, unsigned nOver, uint32_t *pHash)) \
	/* The TG filters (tgfilter.h), mode nSeed % 3, driven if nSeed / 3 is odd: */ \
	/* the two sides together against each alone, and no drive against one too */ \
	/* small to tell. Returns how many of nCalls calls differ (~0: not run) */ \
	X (unsigned, md_test_filters, (unsigned nSeed, unsigned nCalls, uint32_t *pHash)) \
	/* The classic's arctangent against atanf, each nStep-th float (its bits */ \
	/* nFrom to nTo) and its negative: how many differ */ \
	X (unsigned, md_test_arctan, (uint32_t nFrom, uint32_t nTo, uint32_t nStep)) \
	/* The TG filter's cost (tests/hw/filterbench.lua): a filter of its own */ \
	/* (Synth_Dexed's PluginFx) in mode nMode (0 classic, 1 svf, 2 ladder; */ \
	/* 3: the overdrive alone, at nDrive dB, 0-60) */ \
	/* at cutoff and resonance 0-99 (cutoff 99: the classic's bypass), drive */ \
	/* 0-99, output or poles nOut, over nBlocks blocks of 64 frames of noise. */ \
	/* Returns the microseconds; *pHash: the output's hash */ \
	X (unsigned, md_test_filter_bench, (unsigned nMode, unsigned nCutoff, unsigned nReso, unsigned nDrive, unsigned nOut, unsigned nBlocks, uint32_t *pHash))

#endif
