//
// inflate.h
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
#ifndef _inflate_h
#define _inflate_h

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

// Decompresses raw deflate data (RFC 1951, no zlib or gzip header) into
// pOut. Returns the number of bytes written, or a negative number if the
// input is corrupt or truncated, or does not fit into nOutSize bytes.
long Inflate (void *pOut, size_t nOutSize, const void *pIn, size_t nInSize);

#ifdef __cplusplus
}
#endif

#endif
