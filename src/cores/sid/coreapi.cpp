//
// coreapi.cpp (the core sid)
//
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
#include "luaapi.h"
#include "upstream/src/sid.h"
#include "upstream/src/spline.h"

// (as reSID fills its own tables: filter.cc)
float md_sid_cutoff (unsigned nChip, unsigned nCutoff)
{
	static sound_sample Hz[2][2048];
	static bool bMade = false;
	if (nChip > 1 || nCutoff > 2047) return 0;
	if (!bMade)
	{
		bMade = true;
		for (unsigned n = 0; n < 2; n++)
		{
			SID Chip;
			Chip.set_chip_model (n == 0 ? MOS6581 : MOS8580);
			const fc_point *pPoints;
			int nPoints;
			Chip.fc_default (pPoints, nPoints);
			interpolate (pPoints, pPoints + nPoints - 1, PointPlotter<sound_sample> (Hz[n]), 1.0);
		}
	}
	return (float) Hz[nChip][nCutoff];
}
