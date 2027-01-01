//
// wavsamples.h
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
// A sample as a WAV file has it, in 16 bits, for the synths that play files. The file's head is src/lua/wavhead.lua's
//
#ifndef _wavsamples_h
#define _wavsamples_h

#include <stdint.h>
#include <string.h>

// nFormat: the bytes of a sample, 1 to 4; 5: a float
static inline unsigned WavBytes (unsigned nFormat)	{ return nFormat == 5 ? 4 : nFormat; }
static inline int16_t WavSample (const uint8_t *p, unsigned nFormat)
{
	switch (nFormat)
	{
	case 1:	return (int16_t) ((p[0] - 128) * 256);	// (8 bits have no sign)
	case 2:	return (int16_t) (p[0] | p[1] << 8);
	case 3:	return (int16_t) (p[1] | p[2] << 8);
	case 4:	return (int16_t) (p[2] | p[3] << 8);
	}
	float f;
	memcpy (&f, p, sizeof f);
	return (int16_t) (f > -1.0f ? (f < 1.0f ? f * 32767.0f : 32767.0f) : -32767.0f);	// (no number: -32767)
}

#endif
