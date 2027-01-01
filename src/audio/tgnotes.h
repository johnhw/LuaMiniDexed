//
// tgnotes.h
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
#ifndef _tgnotes_h
#define _tgnotes_h

#include "tgbase.h"
#include "tgparam.h"
#include "halfband.h"
#include "overdrive.h"
#include "tgtone.h"
#include "notemod.h"
#include "tap.h"
#include <stdio.h>
#include <type_traits>

// What a synth core whose TG plays a number of notes, each by itself, may derive its
// CToneGenerator from in place of CTGBase (cores/api.md): which note a key takes, the
// pedals, mono and its held keys, glides, the bend, detune, tunings, each note's own
// gain and pitch, what the wheel, foot, breath and pressure give, and all that is asked
// about the notes. The core has the sound:
//
//	void RenderBlock (float *pOut, unsigned nStride, unsigned nFrames)
//							adds the notes to pOut, which is silent, a block
//							of BlockFrames at the most, times the oversampling;
//							if it is stereo, the right side at pOut + nStride
//	void StartNote (unsigned i, bool bIdle)		note i starts (bIdle: it was silent)
//	float GetLevel (unsigned i)			how loud it is now, 1 the most
//	void ReleaseNote (unsigned i)			if it is to know: its key and pedals let it go
//	void LegatoNote (unsigned i)			if more than its pitch is to change: it goes on at another key
//	void StopNote (unsigned i)			the same: it is given up (below)
//	void OnClear (void)				if it has more than its notes to forget, a filter
//							after them: every note has ended (ClearSound)
//	void OnPanic (void)				if it sounds with no note: that ends too, without a click
//	bool HasFile (const void *p, bool bPlayed)	if it plays files: whether it has this one, or, if the TG is played, a
//							note that still sounds has (IsFileUsed, ClearFiles)
//	bool IsSounding (void)				if it may sound with no note there: it does
//
// each called under the lock, and public. RenderBlock goes through the notes with IsOn (i),
// reads m_Note[i], and says End (i) once one is silent.
//
// **Nothing clicks, if the core ramps each note over its block to m_Note[i].fGain.** A note given up
// (a panic, fewer voices) has a gain of 0 and one block more, NoteEnding, and is then ended here.
//
// **Oversampling (engine.oversampling) is done here,** as the DX7's is: a core makes its sound at m_fSampleRate, which is
// that many times the audio rate, and this brings it down (halfband.h). What moves once a block goes on doing so, as often
// as with none (GetBlockRate). A core that needs at least twice the rate, or can do no more than some, gives the
// constructor another number than it was given.
//
// **The TG's overdrive, filter and compressor are done here too,** on all of its notes together: the overdrive,
// the volume, then the other two (tgtone.h), as the DX7 has them. A core has nothing to do for it. One that is to
// have no filter and no compressor says so twice: bTone false, and tone = false in its description.
//
// With bNoteMod the voice has envelopes, LFOs and routes for each note too (notemod.h), and
// RenderBlock reads a note's parameters from NoteParams (i). With CDX7Notes for CMod these are a DX7's (dx7notes.h).
template <class TCore, unsigned nBlockFrames, unsigned nVoiceParams, unsigned nMaxNotes, bool bNoteMod = false, bool bTone = true, class CMod = CNoteMod>
class CTGNotes : public CTGBase<TCore, nBlockFrames, nVoiceParams + (bNoteMod ? CMod::Params : 0)>
{
	typedef CTGBase<TCore, nBlockFrames, nVoiceParams + (bNoteMod ? CMod::Params : 0)> CBase;
	friend CTGEvents<TCore, nBlockFrames>;

public:
	static const unsigned MaxVoices = nMaxNotes;
	static const unsigned OwnParams = nVoiceParams;
	static const bool HasTone = bTone;
	static const char *GetModName (unsigned n)	{ return CMod::Name (n); }	// (its parameters after the core's own)
	// The most frames that RenderBlock is given
	static const unsigned MaxFrames = nBlockFrames * CDownsample::Most;

	bool Render (float *pBuffer, unsigned nFrames)
	{
		memset (pBuffer, 0, TCore::Channels * nFrames * sizeof *pBuffer);
		this->m_SpinLock.Acquire ();
		m_nPlayed = CTap::Chunk ();
		this->Take ();
		if (bNoteMod) m_Mod.BeginChunk ();
		this->RenderEvents (nFrames, [&] (unsigned nPos, unsigned nCount)
		{
			for (unsigned nEnd = nPos + nCount; nPos < nEnd; nPos += nBlockFrames)
			{
				const unsigned n = nEnd - nPos < nBlockFrames ? nEnd - nPos : nBlockFrames;
				m_nVibrato += (uint32_t) (5.5f / m_fSampleRate * (n * m_nTimes) * 4294967296.0f);
				if (m_nTimes == 1) Synth ()->RenderBlock (pBuffer + nPos, nFrames, n);
				else RenderOver (pBuffer + nPos, nFrames, n);
				if (bNoteMod) m_Mod.Step ();
				if (!m_bEnding) continue;
				m_bEnding = false;
				for (unsigned i = 0; i < nMaxNotes; i++) if (m_Note[i].State == NoteEnding) End (i);
			}
		});
		for (unsigned c = 0; c < TCore::Channels; c++)
		{
			if (m_Drive[c].active ()) m_Drive[c].process (pBuffer + c * nFrames, nFrames);
		}
		if (CTap::IsWanted (this->m_nNumber)) CTap::Give (this->m_nNumber, pBuffer, TCore::Channels == 2 ? pBuffer + nFrames : 0, 0, nFrames);
		ApplyGain (pBuffer, nFrames);
		m_Tone.Process (pBuffer, TCore::Channels == 2 ? pBuffer + nFrames : 0, nFrames);
		this->m_SpinLock.Release ();
		return false;
	}

	// Core 0, for a core that plays files (HasFile): whether any TG has this one, or a note of it that still sounds; and
	// every TG silent and with none, whose number is the voice's parameter nParam (Lua starts again)
	// CRITICAL (race): the file's memory given back under a note that plays it; held by: every TG asked under its lock, a synth just come to counted as played (ClearSound); CloseFile asks here first
	static bool IsFileUsed (const void *pFile)
	{
		bool bUsed = false;
		CBase::ForEach ([&] (TCore &rTG) { rTG.Locked ([&] { bUsed = bUsed || rTG.HasFile (pFile, rTG.IsPlayed ()); }); });
		return bUsed;
	}
	// (TFile: what the core has of a file, by number: IsReady, Get, Close)
	template <class TFile> static bool CloseFile (unsigned n)	// false: one is used
	{
		if (TFile::IsReady (n) && IsFileUsed (TFile::Get (n))) return false;
		TFile::Close (n);
		return true;
	}
	template <class TFile> static void CloseFiles (unsigned nParam, unsigned nMost)
	{
		ClearFiles (nParam);
		for (unsigned n = 1; n <= nMost; n++) TFile::Close (n);
	}
	static void ClearFiles (unsigned nParam)
	{
		CBase::ForEach ([&] (TCore &rTG)
		{
			rTG.SetVoiceParam (nParam, 0);		// (first: a key that comes between has none that is to go)
			rTG.ClearSound ();
		});
	}

	void SetGain (float fGain)			{ m_fGain = fGain; }
	// (these two and ApplyParam under the lock: a block has all of a change, or none of it)
	void SetTuning (const int32_t *pLogFreq)	{ this->Locked ([&] { m_pTuning = pLogFreq; }); }
	void SetResponse (unsigned nSource, const uint8_t *pTable)
	{
		if (nSource < Sources) this->Locked ([&] { m_pResponse[nSource] = pTable; });
	}

	// The playing parameters (core/tgparam.h). A core with parameters of its own there
	// has an ApplyParam too, and calls this one
	void ApplyParam (unsigned nParam, const float *pApplied)
	{
		const float f = ReadShared (pApplied[nParam]);
		this->Locked ([&] { if (!m_Tone.ApplyParam (nParam, f)) Playing (nParam, f); });
	}

	// The most notes at once, whichever they are. Fewer than sound: some are given up (Least)
	void SetVoices (uint8_t nVoices)
	{
		this->Locked ([&]
		{
			m_nVoices = nVoices < 1 ? 1 : nVoices > nMaxNotes ? nMaxNotes : nVoices;
			while (Sounding () > m_nVoices) Stop (Least ());
		});
	}

	unsigned GetVoiceCount (unsigned &rDown, unsigned &rPedals)
	{
		uint8_t Down[128] = { 0 };
		unsigned nSounding = 0;
		this->Locked ([&]
		{
			for (const TNote &rN : m_Note)
			{
				if (!Sounds (rN)) continue;
				nSounding++;
				if (rN.bDown) Down[rN.uchKey]++;
			}
			for (unsigned i = 0; i < m_nHeld; i++) Down[m_uchHeld[i]] = 1;
			rPedals = (m_bPedal[0] ? 1 : 0) | (m_bPedal[1] ? 2 : 0) | (m_bPedal[2] ? 4 : 0);
			this->ReplayWaiting (Down, rPedals);
		});
		rDown = 0;
		for (unsigned i = 0; i < 128; i++) rDown += Down[i];
		return nSounding;
	}
	// Of the notes that sound, one after another; then none, up to the most there may be
	bool GetVoiceInfo (unsigned nVoice, int &rKey, bool &rDown, bool &rSustained,
			   bool &rSounding, float &rLevel, float &rGain, float &rPitch)
	{
		if (nVoice >= m_nVoices) return false;
		this->Locked ([&]
		{
			unsigned i = 0;
			for (unsigned n = nVoice; i < nMaxNotes; i++) if (Sounds (m_Note[i]) && n-- == 0) break;
			rSounding = i < nMaxNotes;
			rKey = rSounding ? m_Note[i].uchKey : -1;
			rDown = rSounding && m_Note[i].bDown;
			rSustained = rSounding && IsHeld (m_Note[i]);
			rLevel = rSounding ? LogLevel (i) : 0;
			rGain = rSounding ? m_Note[i].fGain : 1;
			rPitch = rSounding ? m_Note[i].fOffset : 0;
		});
		return true;
	}
	void GetNotes (uint8_t *pState, uint8_t *pLevel)
	{
		this->Locked ([&]
		{
			for (unsigned i = 0; i < nMaxNotes; i++)
			{
				const TNote &rN = m_Note[i];
				if (!Sounds (rN)) continue;
				const uint8_t uchState = rN.bDown ? 3 : IsHeld (rN) ? 2 : 1;
				if (uchState > pState[rN.uchKey]) pState[rN.uchKey] = uchState;
				const float fLevel = LogLevel (i) * 16.0f;
				const uint8_t uchLevel = fLevel < 255.0f ? (uint8_t) fLevel : 255;	// (a note's gain may be over 1)
				if (pLevel != 0 && uchLevel > pLevel[rN.uchKey]) pLevel[rN.uchKey] = uchLevel;
			}
		});
	}
	// Whether the engine still has this one rendered: a synth that its TG has left keeps the notes that it had, which nobody
	// hears, and the files they played are free (it begins with none: CSynthEngine::SetCore). Under the lock
	bool IsPlayed (void) const	{ return CTap::Chunk () - m_nPlayed < 3; }
	// Silence, now: a sample that was no number came out, or the TG comes back to this synth
	void ClearSound (void)
	{
		this->Locked ([&]
		{
			m_nPlayed = CTap::Chunk ();	// (a TG that has just come to it is played from now on, before its first chunk)
			for (unsigned i = 0; i < nMaxNotes; i++) End (i);
			for (CDownsample &rDown : m_Down) rDown.Clear ();
			for (COverdrive &rDrive : m_Drive) rDrive.stop ();
			m_Tone.Clear ();
			Synth ()->OnClear ();
		});
	}
	// What a core may leave out
	void LegatoNote (unsigned i) {}
	void ReleaseNote (unsigned i) {}
	void StopNote (unsigned i) {}
	void OnClear (void) {}
	void OnPanic (void) {}
	bool IsSounding (void) { return false; }

	// How much the sources move the pitch, in 1/127ths, as the DX7's
	unsigned GetModulation (void) const	{ return (unsigned) (Sourced (SourcePitch) * 127.0f + 0.5f) << 16; }

protected:
	// A pitch in semitones, and with it a coarse (semitones) and a fine tuning (cents) of p's
	static float Tuned (float fPitch, const float *p, unsigned nCoarse, unsigned nFine)
	{
		return fPitch + Limit (p[nCoarse], -96, 96) + Limit (p[nFine], -1200, 1200) * 0.01f;
	}

	// For the constructor: a voice until Lua gives it one, as the description's defaults (params.h) have it
	void LoadDefaults (void)
	{
		float f[CBase::VoiceParams] = { 0 };
		for (unsigned n = 0; n < nVoiceParams; n++) f[n] = TCore::VoiceParamDefault[n];
		if (bNoteMod) CMod::Init (f + nVoiceParams);
		this->LoadVoiceParams (f);
	}

	// The most notes, the audio rate and the oversampling, as the constructor has them
	CTGNotes (unsigned nNotes, unsigned nSampleRate, unsigned nOversampling)
	:	m_nTimes (CDownsample::Times (nOversampling)),
		m_fSampleRate ((float) nSampleRate * m_nTimes),
		m_nVoices (nNotes < 1 ? 1 : nNotes < nMaxNotes ? nNotes : nMaxNotes),
		m_Tone ((float) nSampleRate),
		m_Mod (nVoiceParams, nBlockFrames, nSampleRate)
	{
		for (COverdrive &rDrive : m_Drive) rDrive.init (nSampleRate);
	}
	void OnNoteMod (unsigned n, float fValue)	{ m_Mod.Set (n, fValue); }
	friend CBase;

	enum TState : uint8_t { NoteOff, NoteOn, NoteReleased, NoteEnding };	// (Ending: its last block)
	struct TPlayed				// what its key gives a note: as it went down, and since
	{
		uint8_t uchVelocity = 0, uchPressure = 0;
		bool bSostenuto = false;	// that pedal holds it: it was down as the pedal went down
		float fKeyGain = 1, fOwn = 1;	// the gain it went down with; its own (SetNoteGain)
		float fOffset = 0;		// its own pitch, semitones (SetNotePitch)

		void Set (unsigned nWhat, float f)
		{
			if (nWhat == CBase::OwnGain) fOwn = f;
			else if (nWhat == CBase::OwnPitch) fOffset = f;
			else uchPressure = (uint8_t) f;
		}
	};
	struct TNote : TPlayed
	{
		TState State = NoteOff;
		uint8_t uchKey = 0;
		bool bDown = false;		// its key is down
		uint32_t nAge = 0;
		float fGain = 1;		// fKeyGain and fOwn together: start at it, and ramp it
		float fPitch = 0;		// semitones, as it glides
	};
	TNote m_Note[nMaxNotes];

	// Rendering, under the lock. Whether note i is to be rendered; and that it has ended
	bool IsOn (unsigned i) const	{ return m_Note[i].State != NoteOff; }
	void End (unsigned i)		{ m_Note[i].State = NoteOff; m_Note[i].bDown = false; }

	// How many blocks there are a second (an envelope that moves once in each)
	float GetBlockRate (void) const	{ return m_fSampleRate / (m_nTimes * nBlockFrames); }

	// Whether no note has sounded for so many blocks before this one (what the core has after the
	// notes, a filter, is quiet by then): once a block. (Not with oversampling: this class asks then)
	bool IsQuiet (unsigned nBlocks)
	{
		if (Synth ()->IsSounding ()) { m_nQuiet = 0; return false; }
		for (unsigned i = 0; i < nMaxNotes; i++) if (IsOn (i)) { m_nQuiet = 0; return false; }
		if (m_nQuiet >= nBlocks) return true;
		m_nQuiet++;
		return false;
	}

	// The tuning is log2 (Hz) * (1 << 24); note 0 is 8.1758 Hz
	float KeyPitch (uint8_t uchKey) const
	{
		const int32_t *p = m_pTuning;
		return p != 0 ? (ReadShared (p[uchKey]) / 16777216.0f - 3.0313597f) * 12.0f : (float) uchKey;
	}

	// Each block: what bend and detune add to every note, in semitones; and note i's
	// pitch in semitones (69: A4), fShared added, nFrames on in its glide
	float SharedPitch (void) const
	{
		float f = m_fBend * m_fBendRange;
		if (m_fBendStep > 0)		// (the wheel's travel in equal parts: one for none, one for each step)
		{
			const float fSteps = floorf (m_fBendRange / m_fBendStep);
			const float fPart = truncf (m_fBend * (8192.0f / 8191.0f) * (fSteps + 1));	// (its most is 8191)
			f = (fPart > fSteps ? fSteps : fPart < -fSteps ? -fSteps : fPart) * m_fBendStep;
		}
		return f + m_fDetune;
	}
	float NotePitch (unsigned i, float fShared, unsigned nFrames)
	{
		TNote &rN = m_Note[i];
		const float fTo = KeyPitch (rN.uchKey);
		float f = fTo;
		if (rN.fPitch != fTo)			// (a time constant of 2 ms to 2 s)
		{
			const float fTime = 0.002f * powf (1000.0f, m_fGlideTime / 99.0f);
			rN.fPitch += (fTo - rN.fPitch) * (1.0f - expf (-(float) nFrames / (m_fSampleRate * fTime)));
			if (fabsf (fTo - rN.fPitch) < 0.01f || m_fGlideTime == 0) rN.fPitch = fTo;
			f = m_bGlissando ? fTo + roundf (rN.fPitch - fTo) : rN.fPitch;
		}
		return f + rN.fOffset + fShared;
	}
	// The core's parameters as note i has them for this block, by number: m_fParam's, and what the
	// voice's routes add. Once a block for each note, after NotePitch; good until the next call.
	// They may be past any range, as m_fParam's may
	const float *NoteParams (unsigned i)
	{
		if (!bNoteMod || !m_Mod.IsUsed ()) return this->m_fParam;
		const TNote &rN = m_Note[i];
		typename CMod::TPlayed Played = { rN.State != NoteOn, rN.uchVelocity * (1.0f / 127.0f), rN.fPitch, { 0 } };
		for (unsigned n = 0; n < Sources; n++) Played.fController[n] = Controller (n, n == 3 ? rN.uchPressure : 0);
		memcpy (m_fNoteParam, this->m_fParam, sizeof m_fNoteParam);
		m_Mod.Add (m_NoteMod[i], Played, m_fNoteParam);
		return m_fNoteParam;
	}
	// A value from there, or parameter n as all the TG's notes have it, kept to what is safe
	static float Limit (float f, float fMin, float fMax)	{ return f < fMin ? fMin : f > fMax ? fMax : f; }
	float Param (unsigned n, float fMin, float fMax) const	{ return Limit (this->m_fParam[n], fMin, fMax); }

	// The vibrato that the wheel, foot, breath and pressure ask for (SourcePitch), in semitones, half a one at the
	// most: once a block for note i, with its pitch. By the voice's LFO 1; without notemod.h, by a sine that all share.
	// With dx7notes.h, all that the voice's pitch envelope and LFO 1 do
	float Vibrato (unsigned i)
	{
		const float f = Sourced (SourcePitch);
		if (bNoteMod) return m_Mod.Vibrato (m_NoteMod[i], f);
		return f > 0 ? sinf (m_nVibrato * (6.2831853f / 4294967296.0f)) * f * 0.5f : 0;
	}
	// With dx7notes.h alone: note i's level by its envelope, key and velocity, about 1 at the most, once a block; and
	// whether it is silent for good, and so to End
	float EnvelopeLevel (unsigned i)	{ return m_Mod.Level (m_NoteMod[i], Sourced (SourceAmplitude)); }
	bool IsNoteOver (unsigned i) const	{ return m_Mod.IsOver (m_NoteMod[i]); }

	static float Hz (float fPitch)	{ return 8.1757989f * exp2f (fPitch * (1.0f / 12.0f)); }

	// What the wheel, foot, breath and pressure together give of one of the three things
	// that they may move, 0 to 1 (the description's controllers: which the core has)
	enum { SourcePitch = 1, SourceAmplitude, SourceEGBias };
	float Sourced (unsigned nWhat) const
	{
		float f = 0;
		for (unsigned i = 0; i < Sources; i++)
		{
			if (m_fSource[i][nWhat] < 0.5f) continue;
			f += Controller (i) * m_fSource[i][0] * (1.0f / 99.0f);
		}
		return f > 1.0f ? 1.0f : f;
	}

	// A chunk whose sum is in pBuffer, both sides of a stereo one: the volume, ramped (a
	// fader's steps do not click)
	void ApplyGain (float *pBuffer, unsigned nFrames)
	{
		const float fTo = m_fGain, fStep = (fTo - m_fGainNow) / nFrames;
		float f = m_fGainNow;
		for (unsigned i = 0; i < nFrames; i++)
		{
			f += fStep;
			for (unsigned c = 0; c < TCore::Channels; c++) pBuffer[c * nFrames + i] *= f;
		}
		m_fGainNow = fTo;
	}

	const unsigned m_nTimes;		// oversampling: 1, 2, 4 ... 32
	const float m_fSampleRate;		// RenderBlock's: the audio rate, so many times
	unsigned m_nVoices;			// the most now

	// CTGEvents'
	void OnNoteOwn (unsigned nWhat, uint8_t uchKey, float f)
	{
		if (uchKey > 127) return;
		if (m_bMono) m_Key[uchKey].Set (nWhat, f);	// (it may come back to this key)
		for (TNote &rN : m_Note)
		{
			if (!Sounds (rN) || rN.uchKey != uchKey) continue;
			rN.Set (nWhat, f);
			rN.fGain = rN.fKeyGain * rN.fOwn;
		}
	}
	void OnKeyDown (uint8_t uchKey, uint8_t uchVelocity, float fGain)
	{
		if (uchKey > 127) return;
		if (uchVelocity == 0) { OnKeyUp (uchKey); return; }
		TPlayed Played;
		Played.uchVelocity = uchVelocity;
		Played.fKeyGain = fGain;
		if (m_bMono)
		{
			Unhold (uchKey);
			m_uchHeld[m_nHeld++] = uchKey;
			m_Key[uchKey] = Played;
			// (one that does not take the note from the key held waits till that is up)
			if (m_Note[0].bDown && uchKey != m_Note[0].uchKey && !Takes (uchKey, m_Note[0].uchKey)) return;
			Start (0, uchKey, Played, m_Note[0].bDown);
			return;
		}
		// a note at rest, or in its last block; if there are as many as there may be, another's place
		unsigned n = 0;
		if (Sounding () >= m_nVoices) n = Least ();
		else
		{
			while (n < nMaxNotes && m_Note[n].State != NoteOff) n++;
			if (n == nMaxNotes) for (n = 0; m_Note[n].State != NoteEnding;) n++;
		}
		Start (n, uchKey, Played, false);
	}

	void OnKeyUp (uint8_t uchKey)
	{
		if (m_bMono)
		{
			Unhold (uchKey);
			if (m_Note[0].bDown && m_Note[0].uchKey == uchKey)
			{
				if (m_nHeld > 0)		// back to one still held: the last, or as the priority says
				{
					uint8_t uchBack = m_uchHeld[0];
					for (unsigned i = 1; i < m_nHeld; i++) if (Takes (m_uchHeld[i], uchBack)) uchBack = m_uchHeld[i];
					Start (0, uchBack, m_Key[uchBack], true);
					return;
				}
				m_Note[0].bDown = false;
			}
		}
		else
		{
			TNote *pOldest = 0;		// (one of them, if the key went down twice)
			for (TNote &rN : m_Note)
			{
				if (   Sounds (rN) && rN.bDown && rN.uchKey == uchKey
				    && (pOldest == 0 || (int32_t) (rN.nAge - pOldest->nAge) < 0))
				{
					pOldest = &rN;
				}
			}
			if (pOldest != 0) pOldest->bDown = false;
		}
		LetGo ();
	}

	void OnControl (uint8_t uchControl, uint8_t uchValue)
	{
		switch (uchControl)
		{
		case CBase::ControlSustain: case CBase::ControlHold:
			m_bPedal[uchControl] = uchValue != 0;
			LetGo ();
			break;
		case CBase::ControlSostenuto:
			if ((uchValue != 0) != m_bPedal[uchControl])
			{
				m_bPedal[uchControl] = uchValue != 0;
				for (TNote &rN : m_Note) rN.bSostenuto = uchValue != 0 && Sounds (rN) && rN.bDown;
				for (unsigned i = 0; i < m_nHeld; i++) m_Key[m_uchHeld[i]].bSostenuto = uchValue != 0;
				LetGo ();
			}
			break;
		case CBase::ControlPanic: case CBase::ControlNotesOff:
			if (uchValue != 0) break;
			m_nHeld = 0;
			for (unsigned i = 0; i < nMaxNotes; i++)
			{
				m_Note[i].bDown = false;
				if (uchControl == CBase::ControlPanic) Stop (i);
				else if (m_Note[i].State == NoteOn) Release (i);	// (whatever the pedals, which stay as they are)
			}
			if (uchControl == CBase::ControlPanic)
			{
				m_bPedal[0] = m_bPedal[1] = m_bPedal[2] = false;
				Synth ()->OnPanic ();
				m_Tone.Calm ();
			}
			break;
		case CBase::ControlModWheel:	m_uchSource[0] = uchValue;	break;
		case CBase::ControlFoot:	m_uchSource[1] = uchValue;	break;
		case CBase::ControlBreath:	m_uchSource[2] = uchValue;	break;
		case CBase::ControlAftertouch:	m_uchSource[3] = uchValue;	break;
		case CBase::ControlRefresh:	break;		// (they are heard as they come)
		}
	}

private:
	// ApplyParam's, under the lock
	void Playing (unsigned nParam, float f)
	{
		switch (nParam)
		{
		case TGParamDetune:		m_fDetune = f / 100.0f;		break;
		case TGParamPitchBend:		m_fBend = f / 8192.0f;		break;
		case TGParamPitchBendRange:	m_fBendRange = f;		break;
		case TGParamPitchBendStep:	m_fBendStep = f;		break;
		case TGParamPortaMode:		m_bGlideAlways = f >= 0.5f;	break;
		case TGParamPortaGliss:		m_bGlissando = f >= 0.5f;	break;
		case TGParamPortaTime:		m_fGlideTime = f;		break;
		case TGParamPortaSwitch:	m_bGlideOn = f >= 0.5f;		break;
		case TGParamMonoPriority:	m_nPriority = (unsigned) f;	break;
		case TGParamOverdrive:		m_Drive[0].Want = m_Drive[1].Want = f;	break;
		case TGParamMono:
			if (m_bMono != (f >= 0.5f))
			{
				m_bMono = f >= 0.5f;		// (its notes end, as the DX7's do)
				m_nHeld = 0;
				for (unsigned i = 0; i < nMaxNotes; i++)
				{
					m_Note[i].bDown = false;
					if (m_Note[i].State == NoteOn) Release (i);
				}
			}
			break;
		default:			// a source's range, then its three switches
			if (nParam >= TGParamMWRange && nParam < TGParamMWRange + 4 * Sources)
			{
				const unsigned n = nParam - TGParamMWRange;
				m_fSource[n / 4][n % 4] = f;
			}
			break;
		}
	}

	TCore *Synth (void)	{ return static_cast<TCore *> (this); }

	// A block of nFrames, made at m_nTimes the audio rate, and brought down
	void RenderOver (float *pOut, unsigned nStride, unsigned nFrames)
	{
		if (IsQuiet (16)) return;		// (what the filters down still had is out)
		const unsigned nWork = nFrames * m_nTimes;
		float Work[TCore::Channels * MaxFrames] __attribute__ ((aligned (16)));
		memset (Work, 0, TCore::Channels * nWork * sizeof *Work);
		Synth ()->RenderBlock (Work, nWork, nWork);
		const unsigned r = TCore::Channels - 1;
		if (r == 0) m_Down[0].Process (Work, pOut, nFrames, m_nTimes);
		else CDownsample::ProcessTwo (m_Down[0], m_Down[r], Work, Work + r * nWork, pOut, pOut + r * nStride, nFrames, m_nTimes);
	}

	// A controller, 0 to 1, by its response; or uchOwn, if that is more
	float Controller (unsigned i, uint8_t uchOwn = 0) const
	{
		const uint8_t *p = m_pResponse[i];
		const unsigned n = (m_uchSource[i] > uchOwn ? m_uchSource[i] : uchOwn) & 127;
		return (p != 0 ? ReadShared (p[n]) : n) * (1.0f / 127.0f);	// (the host may write the table meanwhile)
	}

	static bool IsHeld (const TNote &rN)	{ return rN.State == NoteOn && !rN.bDown; }
	static bool Sounds (const TNote &rN)	{ return rN.State == NoteOn || rN.State == NoteReleased; }
	unsigned Sounding (void) const
	{
		unsigned n = 0;
		for (const TNote &rN : m_Note) n += Sounds (rN);
		return n;
	}

	// The note to go when there are too many, of those that sound: one let go, the softest; else the
	// oldest that a pedal holds; else the oldest of all (not the softest: that may be one just struck)
	unsigned Least (void)
	{
		unsigned nLeast = 0, nRank = 3;
		float fLevel = 0;
		for (unsigned i = 0; i < nMaxNotes; i++)
		{
			const TNote &rN = m_Note[i];
			if (!Sounds (rN)) continue;
			const unsigned n = rN.State == NoteReleased ? 0 : rN.bDown ? 2 : 1;
			const float f = n == 0 ? Synth ()->GetLevel (i) : 0;
			if (   n < nRank
			    || (n == nRank && (n == 0 ? f < fLevel : (int32_t) (rN.nAge - m_Note[nLeast].nAge) < 0)))
			{
				nLeast = i, nRank = n, fLevel = f;
			}
		}
		return nLeast;
	}
	// (bLegato: the note goes on, with its velocity, at another key)
	void Start (unsigned i, uint8_t uchKey, const TPlayed &rPlayed, bool bLegato)
	{
		TNote &rN = m_Note[i];
		const float fTo = KeyPitch (uchKey);
		const bool bGlide =    m_bGlideOn && m_fGlideTime > 0 && m_fLastPitch >= 0
				    && (bLegato || m_bGlideAlways || !m_bMono);
		rN.uchKey = uchKey;
		rN.bDown = true;
		rN.nAge = ++m_nAge;
		if (!bGlide)		rN.fPitch = fTo;
		else if (!bLegato)	rN.fPitch = m_fLastPitch;
		m_fLastPitch = fTo;
		const uint8_t uchVelocity = bLegato ? rN.uchVelocity : rPlayed.uchVelocity;
		static_cast<TPlayed &> (rN) = rPlayed;
		rN.uchVelocity = uchVelocity;
		rN.fGain = rN.fKeyGain * rN.fOwn;
		if (bLegato) { Synth ()->LegatoNote (i); return; }
		const bool bIdle = rN.State == NoteOff;
		rN.State = NoteOn;
		if (bNoteMod) m_Mod.Start (m_NoteMod[i], bIdle, rN.uchKey, rN.uchVelocity);
		Synth ()->StartNote (i, bIdle);
	}
	void Release (unsigned i)
	{
		m_Note[i].State = NoteReleased;
		if (bNoteMod) m_Mod.Release (m_NoteMod[i]);
		Synth ()->ReleaseNote (i);
	}
	void Stop (unsigned i)			// (one block more, to nothing)
	{
		TNote &rN = m_Note[i];
		if (!Sounds (rN)) return;
		rN.State = NoteEnding;
		rN.bDown = false;
		rN.fGain = 0;
		m_bEnding = true;
		Synth ()->StopNote (i);
	}
	void LetGo (void)			// the notes no key and no pedal holds
	{
		if (m_bPedal[CBase::ControlSustain] || m_bPedal[CBase::ControlHold]) return;
		for (unsigned i = 0; i < nMaxNotes; i++) if (IsHeld (m_Note[i]) && !m_Note[i].bSostenuto) Release (i);
	}
	// Mono: does the key sound in place of the one held before it
	bool Takes (uint8_t uchKey, uint8_t uchNow) const
	{
		return m_nPriority == PriorityHighest ? uchKey > uchNow : m_nPriority == PriorityLowest ? uchKey < uchNow : true;
	}
	void Unhold (uint8_t uchKey)
	{
		unsigned n = 0;
		for (unsigned i = 0; i < m_nHeld; i++) if (m_uchHeld[i] != uchKey) m_uchHeld[n++] = m_uchHeld[i];
		m_nHeld = n;
	}
	float LogLevel (unsigned i)		// log2: 1 is 6 dB, 0 silent
	{
		const float f = Synth ()->GetLevel (i);
		return f > 6.2e-5f ? 14.0f + log2f (f) : 0.0f;
	}

	uint32_t m_nAge = 0;
	bool m_bEnding = false;			// a note is
	uint32_t m_nPlayed = 0;			// the chunk that it was last rendered in
	unsigned m_nQuiet = 0;			// blocks with none
	uint32_t m_nVibrato = 0;		// Vibrato's sine: its place, 5.5 Hz

	// SHARED: core 0 or 1 sets it, the rendering core ramps to it; guard: atomic
	volatile float m_fGain = 1.0f;

	float m_fGainNow = 0;			// as last rendered
	// SHARED: core 0 sets, and core 1 for a curve, the rendering core plays by them; guard: lock m_SpinLock
	const int32_t *m_pTuning = 0;
	float m_fDetune = 0, m_fBend = 0;	// semitones; the wheel -1..1
	float m_fBendRange = 2, m_fBendStep = 0;
	bool m_bMono = false, m_bGlideAlways = false, m_bGlideOn = true, m_bGlissando = false;
	unsigned m_nPriority = PriorityOfSynth;	// (TMonoPriority: the last, if it is the synth's)
	float m_fGlideTime = 0;			// 0..99
	float m_fLastPitch = -1;		// the last note's, to glide from

	bool m_bPedal[3] = { false, false, false };	// sustain, sostenuto, hold
	uint8_t m_uchHeld[129];			// mono: the keys down, the last last
	unsigned m_nHeld = 0;
	TPlayed m_Key[128];			// mono: what each was given

	// the wheel, foot, breath, pressure: 0..127; their responses; and the range (0..99)
	// and three switches of each
	static const unsigned Sources = 4;
	uint8_t m_uchSource[Sources] = { 0, 0, 0, 0 };
	const uint8_t *m_pResponse[Sources] = { 0, 0, 0, 0 };
	float m_fSource[Sources][4] = { { 0 } };

	CDownsample m_Down[2];			// left, right
	COverdrive m_Drive[2];
	typename std::conditional<bTone, CTGTone, CNoTone>::type m_Tone;	// the filter, the compressor

	CMod m_Mod;
	typename CMod::TNote m_NoteMod[bNoteMod ? nMaxNotes : 1];
	float m_fNoteParam[nVoiceParams > 0 ? nVoiceParams : 1];
};

static_assert (   TGParamMWPitch == TGParamMWRange + 1 && TGParamMWEGBias == TGParamMWRange + 3
	       && TGParamFCRange == TGParamMWRange + 4 && TGParamBCRange == TGParamMWRange + 8
	       && TGParamATRange == TGParamMWRange + 12, "tgparam.h: the sources are in another order");

#endif
