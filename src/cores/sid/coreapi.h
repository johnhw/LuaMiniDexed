//
// coreapi.h (the core sid)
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
// Its natives, for Lua and the patch editor's JavaScript (lua_support/luaapi.h: X (return type, name,
// (parameters)), and its rules): coreapi.cpp.
//
#ifndef _sid_coreapi_h
#define _sid_coreapi_h

#define SID_FUNCTIONS(X)							\
	/* The frequency, in Hz, that the filter's cutoff nCutoff (0 to 2047) is */ \
	/* on a chip (0: the 6581, 1: the 8580), by reSID's own table: what the */ \
	/* patch editor draws the filter by (editor/code.js) */ \
	X (float, md_sid_cutoff, (unsigned nChip, unsigned nCutoff))

#endif
