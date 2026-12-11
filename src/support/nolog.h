//
// nolog.h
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
// Included before every C++ source by "make NOLOG=1" (src/Makefile): the
// log lines are compiled out. LOGPANIC is kept: it halts the system.
// Their arguments are not evaluated.
//
#ifndef _nolog_h
#define _nolog_h

#ifdef __cplusplus

#include <circle/logger.h>

#undef LOGERR
#undef LOGWARN
#undef LOGNOTE
#undef LOGDBG

#define LOGERR(...)	((void) From)
#define LOGWARN(...)	((void) From)
#define LOGNOTE(...)	((void) From)
#define LOGDBG(...)	((void) From)

#endif

#endif
