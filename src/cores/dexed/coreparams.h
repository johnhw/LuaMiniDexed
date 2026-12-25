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
// by CToneGenerator::ApplyParam. Their settings: lua/core.lua's TGRows.
//
#ifndef _coreparams_h
#define _coreparams_h

#define CORE_TG_PARAMETERS(X)							\
	X (Cutoff,	"cutoff",	0,	99,	99,	1)	\
	X (Resonance,	"resonance",	0,	99,	0,	1)	\
	X (Compressor,	"compressor.enabled", 0,	1,	1,	1)	\
	/* the phase a note's oscillators start at: 0 random (zero if the */ \
	/* voice has key sync on), 1 zero (Dexed::setPhaseMode) */		\
	X (Phase,	"phase",	0,	1,	0,	1)	\
	/* the compressor's settings (Synth_Dexed's Compressor; the master */ \
	/* compressor, audio/effect_compressor.h, has the same in finer */	\
	/* steps): dB before it, the threshold in dBFS, the ratio (1: none), */ \
	/* the attack and release in ms */					\
	X (CompressorPreGain,	"compressor.pre_gain",	-24,	24,	0,	1) \
	X (CompressorThreshold,	"compressor.threshold",	-60,	0,	-20,	1) \
	X (CompressorRatio,	"compressor.ratio",	1,	20,	5,	1)	\
	X (CompressorAttack,	"compressor.attack",	1,	1000,	5,	1)	\
	X (CompressorRelease,	"compressor.release",	10,	5000,	200,	1) \
	/* the filter's mode: 0 classic, 1 the nonlinear SVF, 2 the ladder; */ \
	/* its drive (0: linear); the SVF's output (lowpass, bandpass, */	\
	/* highpass, notch); the ladder's poles (-6 dB an octave each) */	\
	X (FilterMode,	"filter.mode",	0,	2,	0,	1)	\
	X (FilterDrive,	"filter.drive",	0,	99,	0,	1)	\
	X (FilterOutput, "filter.output", 0,	3,	0,	1)	\
	X (FilterPoles,	"filter.poles",	1,	4,	4,	1)	\
	/* the overdrive on the TG's notes, before the volume and the */	\
	/* filter, in dB (0: off) */						\
	X (Overdrive,	"overdrive",	0,	60,	0,	1)

#endif
