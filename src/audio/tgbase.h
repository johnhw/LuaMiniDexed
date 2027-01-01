//
// tgbase.h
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

#ifndef _tgbase_h
#define _tgbase_h

#include "tgevents.h"
#include "shared.h"
#include <math.h>
#include <stdint.h>

// What a synth core's CToneGenerator derives from (cores/api.md): the event queue,
// the voice's parameters, and what a core may leave out, doing nothing. The host calls it as
// a CTG (tg.h); here a core's member of the same name takes the place of the one below.
//
// The parameters are numbered in the order of the core's lua/NAME.lua, which says what
// they are, nVoiceParams of them; the C++ has only their numbers and names, made from it
// (params.h), and Lua matches the two by name as it starts (lua/synthcore.lua). For
// each the core is told, under the lock, the value it sounds at:
//	void OnVoiceParam (unsigned n, float fValue);
// The value is finite, but the core keeps it to what is safe for it: one from a file
// or a curve may be anything.
template <class TCore, unsigned nBlockFrames, unsigned nVoiceParams = 0>
class CTGBase : public CTGEvents<TCore, nBlockFrames>
{
public:
	static const unsigned VoiceParams = nVoiceParams;
	// Those that VoiceParamName has: fewer, if the host adds its own after them (notemod.h)
	static const unsigned OwnParams = nVoiceParams;
	// What Render makes: 1, or 2, left and right, each nFrames, the right after the
	// left. A core that is stereo says so with a Channels of its own
	static const unsigned Channels = 1;
	// Whether it has the TG's filter and compressor of core/tgparam.h: as its description says (tone)
	static const bool HasTone = false;
	static int GetTGDefault (unsigned nParam, int nDefault)	{ return nDefault; }	// (a TG parameter's; a core may have its own)
	static constexpr const char *const *VoiceParamName = nullptr;
	static constexpr const float *VoiceParamDefault = nullptr;	// (where nVoiceParams is not 0: both are params.h's)
	static const char *GetModName (unsigned)		{ return 0; }	// (the host's own)
	static const char *GetParamName (unsigned n)	// 0: there is no such parameter
	{
		return n >= nVoiceParams ? 0 : n < TCore::OwnParams ? TCore::VoiceParamName[n] : TCore::GetModName (n - TCore::OwnParams);
	}

	// Core 0: a whole voice, VoiceParams values, at once: no note is rendered with
	// half of it. And one parameter
	void LoadVoiceParams (const float *pValues)
	{
		this->Locked ([&] { for (unsigned n = 0; n < nVoiceParams; n++) Set (n, pValues[n]); });
	}
	void SetVoiceParam (unsigned n, float fValue)
	{
		if (n < nVoiceParams) this->Locked ([&] { Set (n, fValue); });
	}

	// The audio loop (a curve, a modulation route): what it sounds at for now, in
	// the parameter's own units; not a number: what is set, again. What is set is kept
	// apart, and is what GetVoiceParam gives, unless bMoved
	void MoveVoiceParam (unsigned n, float fValue)
	{
		if (n >= nVoiceParams) return;
		this->Locked ([&]
		{
			m_fMoved[n] = isfinite (fValue) ? fValue : NAN;
			Apply (n);
		});
	}
	// Core 0: every TG there is, whatever their number: which of them has a file, say
	template <typename F> static void ForEach (F Do)
	{
		for (CTGBase *p = s_pFirst; p != 0; p = p->m_pNext) Do (*static_cast<TCore *> (p));
	}

	float GetVoiceParam (unsigned n, bool bMoved = false) const
	{
		return n < nVoiceParams ? bMoved ? ReadShared (m_fParam[n]) : m_fSet[n] : 0.0f;
	}

	// What a core may leave out: curve targets that are no parameter of a voice (0 is
	// the voice's own), responses, a note's own gain and pitch, tunings, a second
	// part of a chunk, what a bad sample could stay in
	static const unsigned CurveTargets = 0;
	static constexpr const TCurveTarget *CurveTarget = nullptr;
	void ApplyCurveTarget (unsigned n, float fValue) {}
	float GetCurveTarget (unsigned n)		{ return 0.0f; }
	void SetResponse (unsigned nSource, const uint8_t *pTable) {}
	void OnNoteOwn (unsigned nWhat, uint8_t uchKey, float fValue) {}
	void SetTuning (const int32_t *pLogFreq) {}
	void FinishChunk (float *pBuffer, unsigned nFrames) {}
	static void FinishFour (TCore *const pTG[4], float *const pBuffer[4], unsigned nFrames) {}
	void ClearSound (void) {}
	void OnVoiceParam (unsigned n, float fValue) {}
	void OnNoteMod (unsigned n, float fValue) {}
	unsigned GetModulation (void) const		{ return 0; }
	unsigned Dump (char *pBuffer, unsigned nSize)
	{
		if (nSize > 0) pBuffer[0] = 0;
		return 0;
	}

protected:
	CTGBase (void) : m_pNext (s_pFirst)
	{
		s_pFirst = this;
		for (float &f : m_fMoved) f = NAN;
	}
	~CTGBase (void)
	{
		CTGBase **pp = &s_pFirst;
		while (*pp != this) pp = &(*pp)->m_pNext;
		*pp = m_pNext;
	}
	CTGBase (const CTGBase &) = delete;

	// What each parameter sounds at, as OnVoiceParam was told: as it came, so it is limited as it is used
	static const unsigned Room = nVoiceParams > 0 ? nVoiceParams : 1;
	// SHARED: written under the lock, core 0 asks without; guard: atomic
	float m_fParam[Room] = { 0 };

private:
	static CTGBase *s_pFirst;
	CTGBase *m_pNext;

	void Set (unsigned n, float fValue)
	{
		if (!isfinite (fValue)) return;
		m_fSet[n] = fValue;
		m_fMoved[n] = NAN;	// (a move that has ended gives way, as a TG's own settings have it; one that goes on moves it again)
		Apply (n);
	}
	void Apply (unsigned n)
	{
		TCore *pCore = static_cast<TCore *> (this);
		WriteShared (m_fParam[n], isnan (m_fMoved[n]) ? m_fSet[n] : m_fMoved[n]);	// (GetVoiceParam has no lock)
		if (n < TCore::OwnParams) pCore->OnVoiceParam (n, m_fParam[n]);
		else if (nVoiceParams > TCore::OwnParams) pCore->OnNoteMod (n - TCore::OwnParams, m_fParam[n]);
	}

	float m_fSet[Room] = { 0 }, m_fMoved[Room];
};

template <class TCore, unsigned nBlockFrames, unsigned nVoiceParams>
CTGBase<TCore, nBlockFrames, nVoiceParams> *CTGBase<TCore, nBlockFrames, nVoiceParams>::s_pFirst = 0;

#endif
