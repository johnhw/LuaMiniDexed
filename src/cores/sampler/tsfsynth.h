//
// tsfsynth.h (the core sampler)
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
// TinySoundFont, as this core has it: all of it static, in each of the two files that
// include this (font.cpp, tonegenerator.cpp; the header of the class does not). Our
// changes to it are cores/sampler/patches/tsf-*.diff (notes/upstream_patches.md).
//
#ifndef _tsfsynth_h
#define _tsfsynth_h

#include <stddef.h>
#include <string.h>
#include <math.h>

// A font's memory (font.cpp)
namespace sampler { void *FontAllocate (size_t nBytes); void FontFree (void *p); }

#define TSF_STATIC
#define TSF_NO_STDIO
#define TSF_SHORT_SAMPLES
#define TSF_MALLOC(n)		sampler::FontAllocate (n)
#define TSF_FREE(p)		sampler::FontFree (p)
#define TSF_REALLOC(p, n)	((void *) 0)		// (its own voices: not used here)
#define TSF_MEMCPY		memcpy
#define TSF_MEMSET		memset
#define TSF_IMPLEMENTATION
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wunused-function"
#include "upstream/tsf.h"
#pragma GCC diagnostic pop

#endif
