//
// coreparams.h (the core dexed)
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

// The DX7 engine's own TG parameters, rows of core/tgparam.h's table: applied
// by CToneGenerator::ApplyParam. Their settings: lua/dexed.lua's tg.
//
#ifndef _coreparams_h
#define _coreparams_h

#define CORE_TG_PARAMETERS(X)							\
	/* the phase a note's oscillators start at: 0 random (zero if the */ \
	/* voice has key sync on), 1 zero (Dexed::setPhaseMode) */	\
	X (Phase,	"phase",	0,	1,	0,	1)

#endif
