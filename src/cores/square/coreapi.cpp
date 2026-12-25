//
// coreapi.cpp (the core square)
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
// Its natives (coreapi.h). Invalid arguments are ignored.
//
#include "luaapi.h"
#include "minidexed.h"

// Lua's TG nTG (from 1), or 0: not an active one
static CToneGenerator *TG (unsigned nTG)
{
	CMiniDexed *pSynth = CLuaAPI::GetSynthesizer ();
	return pSynth != 0 ? pSynth->GetEngine ()->GetTG (nTG - 1) : 0;
}

void md_tg_pulse_set (unsigned nTG, unsigned nField, int nValue)
{
	CToneGenerator *pTG = TG (nTG);
	if (pTG) pTG->SetVoice (nField, nValue);
}

int md_tg_pulse_get (unsigned nTG, unsigned nField)
{
	CToneGenerator *pTG = TG (nTG);
	return pTG ? pTG->GetVoice (nField) : 0;
}
