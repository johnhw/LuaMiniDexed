//
// trace.h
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
// Trace lines for equivalence tests: "trace: <category> <text>" in the log.
// Categories are switched on from Lua (lua/trace.lua) or the serial console
// ("trace synth on"). When a category is off, TRACE() costs one test.
//
#ifndef _trace_h
#define _trace_h

enum TTraceCategory
{
	TraceSynth	= 1 << 0,	// calls into the synthesizer (CSynthEngine)
	TraceMIDI	= 1 << 1,	// MIDI messages received
	TraceLCD	= 1 << 2,	// display output
	TraceMenu	= 1 << 3,	// menu events
	TraceEvent	= 1 << 4,	// events drained by Lua
	TraceDisplay	= 1 << 5,	// bytes written to the display device
	TraceNet	= 1 << 6,	// the network as it starts
	TraceGPIO	= 1 << 7	// GPIO writes, the MIDI LED
};

extern volatile unsigned g_nTraceMask;		// SHARED: core 0 sets it, any core reads; guard: atomic

// Writes "trace: <category name> <formatted text>" to the log
void TraceWrite (unsigned nCategory, const char *pFormat, ...)
	__attribute__ ((format (printf, 2, 3)));

#define TRACE(category, ...)					\
	do							\
	{							\
		if (g_nTraceMask & (category))			\
		{						\
			TraceWrite ((category), __VA_ARGS__);	\
		}						\
	} while (0)

#endif
