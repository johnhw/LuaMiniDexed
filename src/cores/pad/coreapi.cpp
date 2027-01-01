//
// coreapi.cpp (the core pad)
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
#include "wave.h"
#include "arena.h"

using namespace pad;

static const unsigned SpecFields = 9;		// (TWaveSpec's)

int md_wave_open (const char *pPath, const float *pSpec, unsigned nSpec,
		  uint32_t nAt, uint32_t nFrames, unsigned nFormat, unsigned nChannels, float fRate)
{
	if (pSpec == 0 || nSpec != SpecFields) return -1;
	for (unsigned i = 0; i < nSpec; i++) if (!(pSpec[i] > -1e6f && pSpec[i] < 1e6f)) return -1;
	TWaveSpec Spec;
	Spec.nShape = (int) pSpec[0];
	Spec.fPlace = pSpec[1];
	Spec.nRoot = (int) pSpec[2];
	Spec.fBandwidth = pSpec[3];
	Spec.fSpread = pSpec[4];
	Spec.fStretch = pSpec[5];
	Spec.fTilt = pSpec[6];
	Spec.fOdd = pSpec[7];
	Spec.fFormants = pSpec[8];
	const TWaveFile File = { pPath, nAt, nFrames, nFormat, nChannels, fRate };
	const unsigned n = CWave::Open (pPath != 0 && pPath[0] != 0 ? &File : 0, Spec);
	return n > 0 ? (int) n : CWave::NoMemory () ? -2 : -1;
}

float md_wave_step (int nWave, unsigned nMicros)
{
	const double fStart = md_clock_us ();
	float f;
	do f = CWave::Step ((unsigned) nWave);
	while (f >= 0 && f < 1 && md_clock_us () - fStart < nMicros);
	return f >= 0 ? f : CWave::NoMemory () ? -2 : -1;
}

int md_wave_close (int nWave)
{
	const unsigned n = (unsigned) nWave;
	if (CWave::IsReady (n) && CToneGenerator::IsWaveUsed (CWave::Get (n))) return 0;
	CWave::Close (n);
	return 1;
}

const char *md_wave_error (void)
{
	return CWave::GetError ();
}

void md_wave_clear (void)
{
	// The kernel's own made now, as Lua starts: 11 ms, which notes would wait for if a TG's first pad did it
	CWave::SetRate (2.0f * CLuaAPI::GetSynthesizer ()->GetEngine ()->GetSampleRate ());
	CWave::Get (0);
	CToneGenerator::ClearWaves ();
	for (unsigned n = 1; n <= CWave::MaxWaves; n++) CWave::Close (n);
}

double md_test_wave_memory (void)
{
	return CArena::Large ().GetFree ();
}
