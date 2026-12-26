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
#include <math.h>
#include <stdint.h>

// What a synth core's CToneGenerator derives from (cores/README.md): the event queue,
// the voice's parameters, and what a core may leave out, doing nothing. No call here is
// virtual: a core's member of the same name takes its place.
//
// The parameters are numbered in the core's own order, nVoiceParams of them, and the
// core has only their names (VoiceParamName): what they are is said by its
// lua/core.lua, and Lua matches the two by name as it starts (lua/synthcore.lua). For
// each the core is told, under the lock, the value it sounds at:
//	void OnVoiceParam (unsigned n, float fValue);
// The value is finite, but the core keeps it to what is safe for it: one from a file
// or a curve may be anything.
template <class TCore, unsigned nBlockFrames, unsigned nVoiceParams = 0>
class CTGBase : public CTGEvents<TCore, nBlockFrames>
{
public:
	static const unsigned VoiceParams = nVoiceParams;
	// What Render makes: 1, or 2, left and right, each nFrames, the right after the
	// left. A core that is stereo says so with a Channels of its own
	static const unsigned Channels = 1;
	static constexpr const char *const *VoiceParamName = nullptr;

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
			m_Param[n].fMoved = isfinite (fValue) ? fValue : NAN;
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
		return n < nVoiceParams ? bMoved ? m_Param[n].Now () : m_Param[n].fSet : 0.0f;
	}

	// What a core may leave out: curve targets that are no parameter of a voice (0 is
	// the voice's own), responses, a note's own gain and pitch, tunings, a second
	// part of a chunk, what a bad sample could stay in
	struct TCurveTarget { const char *pName; float fMin, fMax; };
	static const unsigned CurveTargets = 0;
	static constexpr const TCurveTarget *CurveTarget = nullptr;
	void ApplyCurveTarget (unsigned n, float fValue) {}
	float GetCurveTarget (unsigned n)		{ return 0.0f; }
	unsigned GetOversampling (void) const		{ return 1; }
	void SetResponse (unsigned nSource, const uint8_t *pTable) {}
	void SetNoteGain (uint8_t uchKey, float fGain) {}
	void SetNotePitch (uint8_t uchKey, float fSemitones) {}
	void SetTuning (const int32_t *pLogFreq) {}
	void FinishChunk (float *pBuffer, unsigned nFrames) {}
	static void FinishFour (TCore *const pTG[4], float *const pBuffer[4], unsigned nFrames) {}
	void ClearSound (void) {}
	void OnVoiceParam (unsigned n, float fValue) {}
	unsigned GetModulation (void) const		{ return 0; }
	unsigned Dump (char *pBuffer, unsigned nSize)
	{
		if (nSize > 0) pBuffer[0] = 0;
		return 0;
	}

protected:
	CTGBase (void) : m_pNext (s_pFirst)	{ s_pFirst = this; }
	~CTGBase (void)
	{
		CTGBase **pp = &s_pFirst;
		while (*pp != this) pp = &(*pp)->m_pNext;
		*pp = m_pNext;
	}
	CTGBase (const CTGBase &) = delete;

private:
	static CTGBase *s_pFirst;
	CTGBase *m_pNext;

	void Set (unsigned n, float fValue)
	{
		if (!isfinite (fValue)) return;
		m_Param[n].fSet = fValue;
		Apply (n);
	}
	void Apply (unsigned n)		{ static_cast<TCore *> (this)->OnVoiceParam (n, m_Param[n].Now ()); }

	struct TParam
	{
		float fSet = 0.0f, fMoved = NAN;
		float Now (void) const	{ return isnan (fMoved) ? fSet : fMoved; }
	};
	TParam m_Param[nVoiceParams > 0 ? nVoiceParams : 1];
};

template <class TCore, unsigned nBlockFrames, unsigned nVoiceParams>
CTGBase<TCore, nBlockFrames, nVoiceParams> *CTGBase<TCore, nBlockFrames, nVoiceParams>::s_pFirst = 0;

#endif
