//
// baudrate.h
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
#ifndef _baudrate_h
#define _baudrate_h

// What Circle's serial.cpp asserts of a rate: a divisor of 1 to 65535 with a
// fraction of 0 to 63 sixty-fourths (which, rounded, can come to 64)
constexpr bool IsBaudRate (unsigned nRate, unsigned nClock)
{
	if (nRate < 300 || nRate > 4000000)
	{
		return false;
	}
	unsigned nDivisor = nClock / (nRate * 16);
	unsigned nFraction = (nClock % (nRate * 16)) * 8 / nRate;
	return 1 <= nDivisor && nDivisor <= 0xFFFF && nFraction / 2 + nFraction % 2 <= 0x3F;
}

// The rate nearest to nRate that a UART with this clock (Hz) can make
constexpr unsigned NearestBaudRate (unsigned nRate, unsigned nClock)
{
	if (nRate < 300)
	{
		nRate = 300;
	}
	if (nRate > nClock / 16)
	{
		nRate = nClock / 16;
	}
	for (unsigned n = 0; n < nRate; n++)
	{
		if (IsBaudRate (nRate - n, nClock))
		{
			return nRate - n;
		}
		if (IsBaudRate (nRate + n, nClock))
		{
			return nRate + n;
		}
	}
	return 31250;
}

#endif
