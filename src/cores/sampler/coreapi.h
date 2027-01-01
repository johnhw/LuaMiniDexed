//
// coreapi.h (the core sampler)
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
// The soundfonts' natives, for Lua (lua_support/luaapi.h: X (return type, name,
// (parameters)), and its rules): coreapi.cpp. lua/fonts.lua uses them.
//
#ifndef _sampler_coreapi_h
#define _sampler_coreapi_h

#define SAMPLER_FUNCTIONS(X)							\
	/* A soundfont opened: its number (from 1); -1: it cannot be */ \
	/* (md_font_error), -2: there is no memory, or too many */ \
	X (int, md_font_open, (const char *pPath)) \
	/* A step on, of a few ms: its tables, then about nBytes of its samples: */ \
	/* how much of them is there, 0 to 1 (1: ready to play); -1: it cannot */ \
	/* be (md_font_error), -2: there is no memory */ \
	X (float, md_font_step, (int nFont, unsigned nBytes)) \
	/* Or one made of WAV files (font.h, New): an empty one, its number as above; */ \
	/* the soundfont's file without its samples: 1, or -1, -2; a part of them: */ \
	/* 1, or -1, and then md_font_step, to 1 (the part's); and that it is ready */ \
	X (int, md_font_new, (void)) \
	X (int, md_font_image, (int nFont, const char *pImage, unsigned nSize, unsigned nHoleAt, unsigned nHole)) \
	X (int, md_font_part, (int nFont, const char *pPath, unsigned nAt, unsigned nFrames, unsigned nFormat, unsigned nChannels, int nTo, int nToRight, int bReversed)) \
	X (int, md_font_made, (int nFont)) \
	/* Its memory given back: 1; 0: a TG has it, or a note still sounds with it */ \
	X (int, md_font_close, (int nFont)) \
	X (const char *, md_font_error, (void)) \
	/* Every TG silent and with the kernel's own, and every other closed */ \
	X (void, md_font_clear, (void))

#define SAMPLER_TEST_FUNCTIONS(X)							\
	/* For the tests: the memory for soundfonts and recordings that is free */ \
	X (double, md_test_font_memory, (void))

#endif
