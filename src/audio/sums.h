//
// sums.h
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
// What several synths reckon with: decibels, random numbers, and four numbers at once.
//
#ifndef _sums_h
#define _sums_h

#include <math.h>
#include <stdint.h>
#ifdef __ARM_NEON
#include <arm_neon.h>
#endif

// As a factor (0 is usual)
static inline float FromDecibels (float f)	{ return f == 0 ? 1 : exp2f (f * (1 / 6.0206f)); }

// The next of a row of random numbers, which r, not 0, keeps
static inline uint32_t NextRandom (uint32_t &r)
{
	r ^= r << 13, r ^= r >> 17, r ^= r << 5;
	return r;
}

typedef float V4 __attribute__ ((vector_size (16)));
typedef int32_t I4 __attribute__ ((vector_size (16)));
typedef uint32_t U4 __attribute__ ((vector_size (16)));
static inline V4 All (float f)			{ return (V4) { f, f, f, f }; }
// 2^32 parts of one, their last bits 0 (not more of them than a float has)
static inline V4 Parts (U4 n)
{
#ifdef __aarch64__
	return vcvtq_n_f32_u32 (n, 32);
#else
	return __builtin_convertvector ((I4) (n >> 8), V4) * (1.0f / (1 << 24));
#endif
}

#endif
