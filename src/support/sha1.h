//
// sha1.h: SHA-1 (FIPS 180-4), to compare files with a manifest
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
#ifndef _sha1_h
#define _sha1_h

#include <stdint.h>
#include <stddef.h>

class CSHA1
{
public:
	CSHA1 (void);
	void Update (const void *pData, size_t nLength);
	void Final (uint8_t Digest[20]);

	// The digest of a file as 40 lowercase hex digits (pHex: 41 bytes);
	// false if it cannot be read
	static bool File (const char *pPath, char *pHex);

private:
	void Block (const uint8_t *p);

	uint32_t m_H[5];
	uint8_t m_Buffer[64];
	unsigned m_nBuffered;
	uint64_t m_nLength;	// bytes
};

#endif
