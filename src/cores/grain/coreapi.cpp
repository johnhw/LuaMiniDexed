//
// coreapi.cpp (the core grain)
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
#include "minidexed.h"
#include "tonegenerator.h"
#include "clip.h"

using namespace grain;

namespace grain { extern const TCoreInfo Info; }

static CToneGenerator *TG (unsigned nTG)
{
	CMiniDexed *pSynth = CLuaAPI::GetSynthesizer ();
	CSynthEngine *pEngine = pSynth != 0 ? pSynth->GetEngine () : 0;
	return pEngine != 0 ? static_cast<CToneGenerator *> (pEngine->GetTG (nTG - 1, Info)) : 0;
}

static int Opened (unsigned n)	{ return n > 0 ? (int) n : CClip::NoMemory () ? -2 : -1; }

int md_clip_open (const char *pPath, unsigned nAt, unsigned nFrames, unsigned nFormat, unsigned nChannels, float fRate, unsigned nRoot)
{
	return pPath != 0 && nRoot < 128 ? Opened (CClip::Open (pPath, nAt, nFrames, nFormat, nChannels, fRate, nRoot)) : -1;
}

int md_clip_shape (unsigned nShape)
{
	return nShape < Shapes ? Opened (CClip::Open ((TShape) nShape)) : -1;
}

int md_clip_ring (float fSeconds)
{
	if (!(fSeconds >= 1 && fSeconds <= 120)) return -1;
	return Opened (CClip::OpenRing (CLuaAPI::GetSynthesizer ()->GetEngine ()->GetSampleRate (), fSeconds));
}

float md_clip_step (int nClip, unsigned nBytes)
{
	return CClip::Step ((unsigned) nClip, nBytes);
}

int md_clip_close (int nClip)
{
	const unsigned n = (unsigned) nClip;
	if (CClip::IsReady (n) && CToneGenerator::IsClipUsed (CClip::Get (n))) return 0;
	CClip::Close (n);
	return 1;
}

const char *md_clip_error (void)
{
	return CClip::GetError ();
}

void md_clip_clear (void)
{
	CToneGenerator::ClearClips ();
	for (unsigned n = 1; n <= CClip::MaxClips; n++) CClip::Close (n);
}

int md_grain_play (unsigned nTG, const float *p)
{
	CToneGenerator *pTG = TG (nTG);
	if (pTG == 0 || p == 0) return 0;
	for (unsigned i = 0; i < 8; i++) if (!(p[i] > -1e6f && p[i] < 1e6f)) return 0;
	const float fDelay = p[0] < 0 ? 0 : p[0] < 10000 ? p[0] : 10000;
	return pTG->Ask ({ (unsigned) (fDelay * 0.001f * CLuaAPI::GetSynthesizer ()->GetEngine ()->GetSampleRate ()),
			   p[1], p[2] * 0.001f, p[3], p[4], p[5], p[6], p[7] != 0 }) ? 1 : 0;
}

unsigned md_test_grains (unsigned nTG)
{
	CToneGenerator *pTG = TG (nTG);
	return pTG != 0 ? pTG->GetGrains () : 0;
}
