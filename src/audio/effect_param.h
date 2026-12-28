//
// effect_param.h
//
// How an effect describes its parameters, for the generic controls built
// on them (src/core/effects.cpp, lua/fx.lua: the settings, performances,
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

	static const unsigned FlagNone = 0;
	static const unsigned FlagHidden = 1;	// set by another parameter: not
						// shown, not in the settings
	static const unsigned FlagLog = 2;	// steps multiply (frequencies, times)
	static const unsigned FlagWhole = 4;	// whole steps from fMin only: a value between goes to the
						// nearest (half way: up)
};

// An effect's rows, once, in its header (CHORUS_PARAMETERS): its enum and its table are made of them,
// and Lua's settings, with doc (for people; not in the kernel): tools/generate.lua
#define EFFECT_ENUM(id, ...)	Parameter##id,
#define EFFECT_ROW(id, name, least, most, def, step, unit, choices, flags, doc) \
	{ name, least, most, def, step, unit, choices, TEffectParameter::flags },

// What the effects have in common, for core/effects.h: their own parameters by number (each
// class's TParameter, in its Parameters)
class CEffect
{
public:
	virtual ~CEffect (void) {}
	virtual void SetParameter (unsigned nParam, float fValue) = 0;	// (held to its range)
	virtual float GetParameter (unsigned nParam) const = 0;
	virtual void Clear (void) = 0;				// from silence, and as set
	virtual bool ClearSome (void)	{ Clear (); return true; }	// a part of it, if it is much: true once all is done
	virtual bool IsOff (void) const	{ return false; }	// it need not be processed
	virtual bool IsChanging (void) const { return false; }	// it waits to be silent and cleared (the reverb's type)
	virtual bool IsSet (void) const	{ return true; }	// its settings do something
};

// One that is given a send's sound, and makes what is added to a bus. Both are for core/effects.h
class CReturn : public CEffect
{
public:
	virtual void Process (const float *pInL, const float *pInR, float *pOutL, float *pOutR, unsigned nFrames) = 0;
	virtual void ApplyLevel (float *pOutL, float *pOutR, unsigned nFrames) {}	// (after it was faded in or out)
};

// One that changes a bus's sound in place
class CInsert : public CEffect
{
public:
	virtual void Process (float *pL, float *pR, unsigned nFrames) = 0;
};

#endif
