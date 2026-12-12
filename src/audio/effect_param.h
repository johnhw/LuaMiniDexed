//
// effect_param.h
//
// How an effect describes its parameters, for the generic controls built
// on them (src/core/effects.cpp, lua/synth.lua: the settings, performances,
// menus, MIDI learn and curves). Each effect class has a table of these,
// one per parameter, in its TParameter order, and clamps to it.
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
#ifndef _effect_param_h
#define _effect_param_h

struct TEffectParameter
{
	const char *pName;	// Lua's name, e.g. "time_left"
	float fMin;
	float fMax;
	float fDefault;
	float fStep;		// a menu step (FlagLog: a ratio)
	const char *pUnit;	// shown after the value: "ms", "Hz", "dB" or ""
	const char *pChoices;	// names of the values 0, 1, ... ("plate,dattorro"),
				// or 0; "off,on" is a switch
	unsigned nFlags;

	static const unsigned FlagHidden = 1;	// set by another parameter: not
						// shown, not in the settings
	static const unsigned FlagLog = 2;	// steps multiply (frequencies, times)
};

#endif
