//
// coreapi.h (the core pad)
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
// The waves' natives, for Lua (lua_support/luaapi.h: X (return type, name,
// (parameters)), and its rules): coreapi.cpp. lua/samples.lua uses them.
//
#ifndef _pad_coreapi_h
#define _pad_coreapi_h

#define PAD_FUNCTIONS(X)							\
	/* A wave to be made of a WAV file (0 or "": of a shape), and pSpec's */ \
	/* nSpec numbers, as samples.lua's Fields: its number (from 1); -1: it */ \
	/* cannot be (md_wave_error), -2: there is no memory, or too many */ \
	/* (nAt on: of the file, what wavhead.lua read of it: as md_clip_open's) */ \
	X (int, md_wave_open, (const char *pPath, const float *pSpec, unsigned nSpec, uint32_t nAt, uint32_t nFrames, unsigned nFormat, \
				unsigned nChannels, float fRate)) \
	/* Steps on for about nMicros: how much is done, 0 to 1 (1: ready to */ \
	/* play); -1: it cannot be (md_wave_error), -2: there is no memory */	\
	X (float, md_wave_step, (int nWave, unsigned nMicros))		\
	/* Its memory given back: 1; 0: a TG has it, or a note still sounds with it */ \
	X (int, md_wave_close, (int nWave)) \
	X (const char *, md_wave_error, (void)) \
	/* Every TG silent and with the kernel's own, and every other closed */ \
	X (void, md_wave_clear, (void))

#define PAD_TEST_FUNCTIONS(X)							\
	/* For the tests: the memory for waves and recordings that is free */ \
	X (double, md_test_wave_memory, (void))

#endif
