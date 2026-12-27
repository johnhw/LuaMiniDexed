//
// coreapi.cpp (the core sampler)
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
#include "luaapi.h"
#include "tonegenerator.h"
#include "font.h"
#include "arena.h"

using namespace sampler;

int md_font_open (const char *pPath)
{
	const unsigned n = pPath != 0 ? CFont::Open (pPath) : 0;
	return n > 0 ? (int) n : CFont::NoMemory () ? -2 : -1;
}

float md_font_step (int nFont, unsigned nBytes)
{
	const float f = CFont::Step ((unsigned) nFont, nBytes);
	return f >= 0 ? f : CFont::NoMemory () ? -2 : -1;
}

int md_font_close (int nFont)
{
	const unsigned n = (unsigned) nFont;
	if (CFont::IsReady (n) && CToneGenerator::IsFontUsed (CFont::Get (n))) return 0;
	CFont::Close (n);
	return 1;
}

const char *md_font_error (void)
{
	return CFont::GetError ();
}

void md_font_clear (void)
{
	CToneGenerator::ClearFonts ();
	for (unsigned n = 1; n <= CFont::MaxFonts; n++) CFont::Close (n);
}

double md_test_font_memory (void)
{
	return CArena::Large ().GetFree ();
}
