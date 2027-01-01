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
// The parameters of a tone generator (TG): one row each. CSynthEngine::
// SetTGParam clamps a value to the row's range, traces it ("<name> tg=N
// v=V"), stores it and applies it (CSynthEngine::ApplyTGParam: the volume, pan, sends, delay
// and polyphony itself, the rest to the TG's synth, CTG::ApplyParam).
// A name is the setting's path in a performance file (lua/perffile.lua), so
// Lua (md_tg_param_info) binds each setting to its row by name: a setting
// with no row of its name is bound by hand in lua/synth.lua. The range is
// what the engine takes and the default the TG's state until Lua sets it
// (CSynthEngine applies every default at its start): a setting's row in
// perffile.lua has the same range and default (synth.lua checks at boot). A synth core
// that begins with another default says so in its class (GetTGDefault, audio/tgbase.h).
//
// X (Id, name, min, max, default, setting)
//   setting	1: a setting (synth.lua keeps it, the menus show it);
//		0: a controller that MIDI moves (not kept)
//
// A curve moves any of them but mono and polyphony, which end the notes at
// each change (CCurves::TargetTGParam), in the row's units: ApplyTGParam
// takes a value between the steps.
//
#ifndef _tgparam_h
#define _tgparam_h

#include "cores/cores.h"	// (CORE_TG_PARAMETERS)

#define TG_CONTROLLER(X, id, name, pitch)						\
	X (id##Range,	name ".range",	   0, 99, 99,	 1)	\
	X (id##Pitch,	name ".pitch",	   0, 1,  pitch, 1)	\
	X (id##Amplitude, name ".amplitude", 0, 1,  0,	 1)	\
	X (id##EGBias,	name ".eg_bias",   0, 1,  0,	 1)

#define TG_PARAMETERS(X)							\
	X (Volume,	"volume",	0,	127,	100,	1)	\
	X (Expression,	"expression",	0,	127,	127,	0)	\
	X (Pan,		"pan",		0,	127,	64,	1)	\
	X (ReverbSend,	"reverb_send",	0,	99,	50,	1)	\
	X (Detune,	"detune",	-99,	99,	0,	1)	\
	X (PitchBend,	"pitch_bend",	-8192,	8191,	0,	0) \
	X (Mono,	"mono",		0,	1,	0,	1)	\
	X (PitchBendRange, "pitch_bend.range",	0,	12,	2,	1)	\
	X (PitchBendStep, "pitch_bend.step",	0,	12,	0,	1)	\
	X (PortaMode,	"portamento.mode",	0,	1,	0,	1)	\
	X (PortaGliss,	"portamento.glissando",	0,	1,	0,	1)	\
	X (PortaTime,	"portamento.time",	0,	99,	0,	1)	\
	/* the modulation sources: a range 0..99, and what it moves: */	\
	/* pitch, amplitude, EG bias (each 0 or 1; in this order) */	\
	TG_CONTROLLER (X, MW, "mod_wheel",		1)				\
	TG_CONTROLLER (X, FC, "foot_control",	0)				\
	TG_CONTROLLER (X, BC, "breath_control",	0)				\
	TG_CONTROLLER (X, AT, "aftertouch",	0)				\
	/* hundredths of a ms the TG's sound is late, to the nearest sample (a */ \
	/* delay line on its output: a layered TG behind another, or a */	\
	/* slapback); the setting delay_ms (lua/synth.lua) is in ms */	\
	X (Delay,	"delay",	0,	20000,	0,	1)	\
	X (DelaySend,	"delay_send",	0,	99,	50,	1)	\
	/* the most notes the TG plays at once; 0: engine.polyphony */	\
	X (Polyphony,	"polyphony",	0,	64,	0,	1)	\
	/* the portamento switch (CC 65): off, no glide whatever the time; */ \
	/* on again at Reset All Controllers */				\
	X (PortaSwitch,	"portamento.switch",	0,	1,	1,	0)	\
	/* the filter and the compressor of a TG's notes together, after the volume (audio/tgtone.h; lua/tone.lua): */ \
	/* the filter's cutoff (99, the classic's: open) and resonance; its mode: */ \
	/* 0 classic, 1 the nonlinear SVF, 2 the ladder; its drive (0: linear); */ \
	/* the SVF's output (lowpass, bandpass, highpass, notch); the ladder's */ \
	/* poles (-6 dB an octave each) */				\
	X (Cutoff,	"cutoff",	0,	99,	99,	1)	\
	X (Resonance,	"resonance",	0,	99,	0,	1)	\
	X (FilterMode,	"filter.mode",	0,	2,	0,	1)	\
	X (FilterDrive,	"filter.drive",	0,	99,	0,	1)	\
	X (FilterOutput, "filter.output", 0,	3,	0,	1)	\
	X (FilterPoles,	"filter.poles",	1,	4,	4,	1)	\
	/* the compressor (the master's, audio/effect_compressor.h, has the */ \
	/* same in finer steps): dB before it, the threshold in dBFS, the ratio */ \
	/* (1: none), the attack and release in ms */			\
	X (Compressor,	"compressor.enabled", 0,	1,	0,	1)	\
	X (CompressorPreGain,	"compressor.pre_gain",	-24,	24,	0,	1) \
	X (CompressorThreshold,	"compressor.threshold",	-60,	0,	-20,	1) \
	X (CompressorRatio,	"compressor.ratio",	1,	20,	5,	1)	\
	X (CompressorAttack,	"compressor.attack",	1,	1000,	5,	1)	\
	X (CompressorRelease,	"compressor.release",	10,	5000,	200,	1) \
	/* a synth core's own (its coreparams.h) */			\
	CORE_TG_PARAMETERS (X)							\
	/* the overdrive on the TG's notes together, before the volume (and */ \
	/* the DX7's filter), in dB (0: off) */				\
	X (Overdrive,	"overdrive",	0,	60,	0,	1)			\
	/* of several keys held in mono, the one that sounds (TMonoPriority) */	\
	X (MonoPriority, "mono_priority", 0,	3,	0,	1)	\
	/* the notes played go on until they are played again (CSynthEngine::KeyDown) */ \
	X (Drone,	"drone",	0,	1,	0,	1)	\
	/* how far the top of its sound is lifted, at the same level (audio/tgtone.h): what "brighter" moves, */ \
	/* beside the voice, in every synth but the DX7 (lua/corevoice.lua) */	\
	X (Lift,	"lift",		0,	99,	0,	0)

enum TTGParam
{
#define TG_PARAM_ID(id, name, min, max, def, setting)	TGParam##id,
	TG_PARAMETERS (TG_PARAM_ID)
#undef TG_PARAM_ID
	TGParamCount
};

// TGParamMonoPriority: as the synth has it (the DX7: the highest; the others: the last)
enum TMonoPriority { PriorityOfSynth, PriorityLast, PriorityHighest, PriorityLowest };

struct TTGParamInfo
{
	const char *pName;
	int nMin;
	int nMax;
	int nDefault;
	int bSetting;
};

extern const TTGParamInfo TGParamInfo[TGParamCount];

#endif
