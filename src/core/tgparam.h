//
// tgparam.h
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
// The parameters of a tone generator (TG): one row each. CMiniDexed::
// SetTGParam clamps a value to the row's range, traces it ("<name> tg=N
// v=V"), stores it and applies it to the engine (CMiniDexed::ApplyTGParam).
// A name is the setting's path in a performance file (lua/perffile.lua), so
// Lua (md_tg_param_info) binds each setting to its row by name: a setting
// with no row of its name is bound by hand in lua/synth.lua. The range is
// what the engine takes and the default the TG's state until Lua sets it:
// a setting's own range and default are perffile.lua's, which synth.lua checks
// are in this range.
//
// X (Id, name, min, max, default, setting, curve target, curve scale)
//   setting	1: a setting (synth.lua keeps it, the menus show it);
//		0: a controller that MIDI moves (not kept)
//   curve	the CCurves target that drives it (TargetNone: none); the
//		curve's value times the scale is the parameter's value
//
#ifndef _tgparam_h
#define _tgparam_h

#include "curves.h"

#define TG_CONTROLLER(X, id, name, pitch)						\
	X (id##Range,	name ".range",	   0, 99, 99,	 1, TargetNone, 0.0f)	\
	X (id##Pitch,	name ".pitch",	   0, 1,  pitch, 1, TargetNone, 0.0f)	\
	X (id##Amplitude, name ".amplitude", 0, 1,  0,	 1, TargetNone, 0.0f)	\
	X (id##EGBias,	name ".eg_bias",   0, 1,  0,	 1, TargetNone, 0.0f)

#define TG_PARAMETERS(X)							\
	X (Volume,	"volume",	0,	127,	100,	1, TargetVolume,	127.0f)	\
	X (Expression,	"expression",	0,	127,	127,	0, TargetNone,		0.0f)	\
	X (Pan,		"pan",		0,	127,	64,	1, TargetPan,		127.0f)	\
	X (ReverbSend,	"reverb_send",	0,	99,	50,	1, TargetReverbSend,	99.0f)	\
	X (Detune,	"detune",	-99,	99,	0,	1, TargetDetune,	1.0f)	\
	X (Cutoff,	"cutoff",	0,	99,	99,	1, TargetCutoff,	99.0f)	\
	X (Resonance,	"resonance",	0,	99,	0,	1, TargetResonance,	99.0f)	\
	X (PitchBend,	"pitch_bend",	-8192,	8191,	0,	0, TargetPitchBend,	8191.0f) \
	X (Mono,	"mono",		0,	1,	0,	1, TargetNone,		0.0f)	\
	X (PitchBendRange, "pitch_bend.range",	0,	12,	2,	1, TargetNone,		0.0f)	\
	X (PitchBendStep, "pitch_bend.step",	0,	12,	0,	1, TargetNone,		0.0f)	\
	X (PortaMode,	"portamento.mode",	0,	1,	0,	1, TargetNone,		0.0f)	\
	X (PortaGliss,	"portamento.glissando",	0,	1,	0,	1, TargetNone,		0.0f)	\
	X (PortaTime,	"portamento.time",	0,	99,	0,	1, TargetNone,		0.0f)	\
	/* the modulation sources: a range 0..99, and what it moves: */	\
	/* pitch, amplitude, EG bias (each 0 or 1; in this order) */	\
	TG_CONTROLLER (X, MW, "mod_wheel",		1)				\
	TG_CONTROLLER (X, FC, "foot_control",	0)				\
	TG_CONTROLLER (X, BC, "breath_control",	0)				\
	TG_CONTROLLER (X, AT, "aftertouch",	0)				\
	/* hundredths of a ms the TG's sound is late, to the nearest sample (a */ \
	/* delay line on its output: a layered TG behind another, or a */	\
	/* slapback); the setting delay_ms (lua/synth.lua) is in ms */	\
	X (Delay,	"delay",	0,	20000,	0,	1, TargetNone,		0.0f)	\
	X (DelaySend,	"delay_send",	0,	99,	50,	1, TargetDelaySend,	99.0f)	\
	X (Compressor,	"compressor",	0,	1,	1,	1, TargetNone,		0.0f)	\
	/* the most notes the TG plays at once; 0: engine.polyphony */	\
	X (Polyphony,	"polyphony",	0,	64,	0,	1, TargetNone,		0.0f)

enum TTGParam
{
#define TG_PARAM_ID(id, name, min, max, def, setting, curve, scale)	TGParam##id,
	TG_PARAMETERS (TG_PARAM_ID)
#undef TG_PARAM_ID
	TGParamCount
};

struct TTGParamInfo
{
	const char *pName;
	int nMin;
	int nMax;
	int nDefault;
	int bSetting;
	unsigned nCurve;	// CCurves::TTarget
	float fCurveScale;
};

extern const TTGParamInfo TGParamInfo[TGParamCount];

#endif
