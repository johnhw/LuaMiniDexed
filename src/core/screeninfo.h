//
// screeninfo.h
//
// The HDMI console's types that Lua shares (md_screen_stats, md_screen_layout:
// lua_support/luaapi.h): apart from the rest of the Lua API, so that the
// console (and the Circle app shell that holds it) need not include it.
// SCREENINFO_TYPES both defines them for C++ and gives their text to
// ffi.cdef () (luaapi.cpp).
//
// MiniDexed - Dexed FM synthesizer for bare metal Raspberry Pi
// Copyright (C) 2026  The MiniDexed Team
// (written for MiniDexed's Lua version: the HDMI console, notes/hdmi.md)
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
#ifndef _screeninfo_h
#define _screeninfo_h

#include <stdint.h>

#define SCREENINFO_TYPES						\
	/* The HDMI console (md_screen_stats; notes/hdmi.md): its sizes and */ \
	/* rate, then its counts since the last reset (from frames on) */ \
	typedef struct md_screen_info					\
	{								\
		uint32_t available;	/* 1: the console runs */	\
		uint32_t width, height;	/* pixels */			\
		uint32_t columns, rows;	/* cells */			\
		uint32_t fps, budget_us; /* screen.fps, screen.budget_us */ \
		uint32_t frames;	/* frames drawn */		\
		uint32_t late;		/* frames that came a period late */ \
		uint32_t skipped;	/* frame times missed */	\
		uint32_t copy_waits;	/* frames that waited for the last copy */ \
		uint32_t over_budget;	/* frames that left cells to the next */ \
		uint32_t worst_us;	/* the longest frame's work (core 0) */ \
		uint32_t total_us;	/* all frames' work */		\
		uint32_t copies;	/* frames sent out (DMA) */	\
		uint32_t copy_worst_us;	/* the longest copy (the DMA's time) */ \
		uint32_t cells;		/* cells drawn */		\
		uint32_t scrolls;	/* pane scrolls (each moving its pixels) */ \
		uint32_t redraws;	/* log panes written again from the */ \
					/* history (a layout, paging, a flood) */ \
		uint32_t lines;		/* lines taken in: the log's and printed */ \
		uint32_t lines_dropped;	/* log lines lost (more than a frame holds) */ \
		uint32_t copies_lost;	/* copies whose IRQ never came (cancelled) */ \
	} md_screen_info;						\
									\
	/* A pane of the HDMI console's layout (md_screen_layout): its */ \
	/* cells, which no other pane's may overlap */			\
	typedef struct md_pane_spec					\
	{								\
		uint16_t x, y, w, h;	/* cells, from 0 */		\
		uint16_t attr;		/* its colours: fg | bg << 8 */	\
		uint8_t kind;		/* 1 text, 2 log */		\
		uint8_t level;		/* log: the log's lines up to this */ \
					/* severity (0 none, 1 errors .. */ \
					/* 4 debug); printed lines always */ \
		uint8_t wrap;		/* log: 1 long lines wrap, 0 cut */ \
		uint8_t source_width;	/* log: the source's column, its */ \
					/* ": " in it (longer cut; 0: each as */ \
					/* long as it is); wrapped rows start */ \
					/* under the text */		\
		char source[24];	/* log: the sources taken, "a,b" */ \
					/* ("": every one) */		\
	} md_pane_spec;

extern "C"
{
	SCREENINFO_TYPES
}

#endif
