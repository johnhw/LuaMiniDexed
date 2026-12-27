//
// beats.h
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
// The lengths that keep to the tempo, by name: a note's part of a whole note, dotted (d: half as long again)
// or of a triplet (t: three in the time of two), and more. The delay has those to "1/1", the notes' LFOs
// (notemod.h, lua/notemod.lua's Syncs) all. Performances have the names: add at the end, do not change.
//
#ifndef _beats_h
#define _beats_h

#define DELAY_BEAT_NAMES "off,1/32,1/16t,1/16,1/8t,1/16d,1/8,1/4t,1/8d,1/4,1/2t,1/4d,1/2,1/2d,1/1"
static const unsigned DelayBeats = 15;

// In quarter notes
static const float Beats[] =
{
	0.0f, 1.0f / 8.0f, 1.0f / 6.0f, 1.0f / 4.0f, 1.0f / 3.0f, 3.0f / 8.0f, 1.0f / 2.0f, 2.0f / 3.0f, 3.0f / 4.0f,
	1.0f, 4.0f / 3.0f, 3.0f / 2.0f, 2.0f, 3.0f, 4.0f, 8.0f, 16.0f, 32.0f
};

#endif
