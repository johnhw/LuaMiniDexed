// effects-test.cpp: the effects as the engine has them (effects-test.sh)
#include <stdio.h>
#include <string.h>
#include <math.h>
#include <vector>
#include "synthengine.h"
#include "cores/dexed/tonegenerator.h"

volatile unsigned g_nTraceMask = 0;
void TraceWrite (unsigned, const char *, ...) {}

static int s_nFailed = 0;
static void Check (bool bOK, const char *pWhat, double fGot)
{
	printf ("%s: %s (%g)\n", bOK ? "ok" : "FAILED", pWhat, fGot);
	if (!bOK) s_nFailed++;
}

static const unsigned Frames = 128, Rate = 48000;

struct TRig
{
	CSynthEngine &rE;
	std::vector<float> Sound;		// the left

	// Two TGs with a sine each, by the DX7's algorithm 32
	TRig (void)
	:	rE (*new CSynthEngine (2, 16, Rate, Frames, 0))
	{
		rE.SetMasterVolume (1.0f);
		uint8_t Voice[156] = { 0 };
		for (unsigned o = 0; o < 6; o++)
		{
			uint8_t *p = Voice + 21 * o;
			memset (p, 99, 7);
			p[16] = o == 5 ? 99 : 0;
			p[18] = 1;
			p[20] = 7;
		}
		for (unsigned i = 0; i < 4; i++) Voice[126 + i] = 99, Voice[130 + i] = 50;
		Voice[134] = 31, Voice[144] = 24, Voice[155] = 63;
		for (unsigned t = 0; t < 2; t++)
		{
			static_cast<dexed::CToneGenerator *> (rE.GetTG (t))->loadVoiceParameters (Voice);
			rE.SetTGParam (TGParamDelaySend, 99, t);
			rE.SetTGParam (TGParamReverbSend, 99, t);
		}
		Run (0.05);
	}

	void Set (const char *pSection, const char *pName, float fValue)
	{
		CEffects *p = rE.GetEffects ();
		for (unsigned e = 0; e < CEffects::EffectUnknown; e++)
		{
			for (unsigned i = 0; !strcmp (CEffects::GetSection (e), pSection) && i < p->GetParameterCount (e); i++)
			{
				if (!strcmp (p->GetParameterInfo (e, i)->pName, pName)) { p->SetParameter (e, i, fValue); return; }
			}
		}
		Check (false, pName, 0);
	}

	// The peak of what it adds
	float Run (double fSeconds)
	{
		float Out[2 * Frames], fPeak = 0;
		for (unsigned n = 0; n < fSeconds * Rate; n += Frames)
		{
			rE.BeginChunk (Frames);
			rE.BeginMix (Frames);
			rE.RenderShare (Frames, true);
			rE.MixReady (true);
			rE.FinishStereo (Out, Frames, false);
			for (unsigned i = 0; i < Frames; i++) Sound.push_back (Out[2 * i]), fPeak = fmaxf (fPeak, fabsf (Out[2 * i]));
		}
		return fPeak;
	}

	// The largest second difference between samples since nFrom: a click has it, a low sine next to none
	float Click (size_t nFrom)
	{
		float f = 0;
		for (size_t i = nFrom; i < Sound.size (); i++) f = fmaxf (f, fabsf (Sound[i] - 2 * Sound[i - 1] + Sound[i - 2]));
		return f;
	}
};

int main (void)
{
	// What makes each effect heard while its switches are tried, and what keeps it quiet while
	// another's are (0 0: as it is, the compressor's, whose "enabled" is what is tried)
	static const struct { const char *pEffect, *pName; float fOn, fOff; } Heard[] =
	{
		{ "reverb", "level", 1, 1 }, { "delay", "level", 1, 0 }, { "chorus", "level", 1, 0 },
		{ "eq", "low_gain", 12, 0 }, { "stereo", "width", 0, 1 }, { "compressor", 0, 0, 0 },
		{ "drive", "gain", 20, 0 }, { "phaser", "mix", 0.5f, 0 },
	};
	// Turned on, turned off (each effect in the route), and the other switches: nothing clicks
	struct TSwitch { const char *pSection, *pName; float fFrom, fTo; };
	std::vector<TSwitch> Switch;
	for (unsigned e = 0; e < CEffects::EffectUnknown; e++)
	{
		if (!CEffects::IsRouted (e)) continue;
		bool bHeard = false;
		for (const auto &h : Heard) bHeard = bHeard || !strcmp (h.pEffect, CEffects::GetName (e));
		char What[80];
		snprintf (What, sizeof What, "%s: this test knows how to make it heard (Heard)", CEffects::GetName (e));
		Check (bHeard, What, e);
		CEffects Defaults (Rate, Frames);
		const float fOn = Defaults.GetParameter (e, Defaults.GetParameterCount (e) - 1);	// ("enabled" is last)
		Switch.push_back ({ CEffects::GetSection (e), "enabled", fOn, 1 - fOn });
	}
	for (const TSwitch &r : std::initializer_list<TSwitch> {
		{ "reverb", "type", 0, 1 }, { "reverb", "level", 1, 0 }, { "chorus", "level", 1, 0 },
		{ "drive", "gain", 20, 0 }, { "phaser", "type", 0, 1 }, { "phaser", "mix", 0.5f, 0 } })
	{
		Switch.push_back (r);
	}
	for (const auto &r : Switch)
	{
		TRig R;
		for (const auto &h : Heard)
		{
			if (h.pName) R.Set (h.pEffect, h.pName, strcmp (r.pSection, h.pEffect) ? h.fOff : h.fOn);
		}
		R.rE.KeyDown (45, 100, 0);
		R.rE.SetTGParam (TGParamPan, 20, 0);
		R.Run (1.5);
		const size_t nAt = R.Sound.size ();
		for (unsigned i = 0; i < 8; i++)
		{
			R.Set (r.pSection, r.pName, i % 2 ? r.fFrom : r.fTo);
			R.Run (0.15);
		}
		char What[80];
		snprintf (What, sizeof What, "%s.%s does not click", r.pSection, r.pName);
		Check (R.Click (nAt) < 0.003f, What, R.Click (nAt));
	}

	// A panic, with the effects cleared as Lua does it: silence at once, whatever had the sound
	static const struct { const char *pWhat; float fType, fDelay, fFreeze; int nTGDelay; } Panic[] =
	{
		{ "the plate", 0, 0, 0, 0 }, { "the delay at its longest", 0, 1, 0, 0 },
		{ "dattorro, frozen", 1, 0, 1, 0 }, { "a TG 200 ms late", 0, 0, 0, 20000 },
	};
	for (const auto &r : Panic)
	{
		TRig R;
		R.Set ("reverb", "type", r.fType);
		R.Set ("delay", "level", r.fDelay);
		R.Set ("delay", "feedback", 0.95f);
		R.rE.SetTGParam (TGParamDelay, r.nTGDelay, 0);
		for (int nKey : { 48, 55, 60 }) R.rE.KeyDown (nKey, 110, 0);
		const float fBefore = R.Run (2);
		R.Set ("reverb.dattorro", "freeze", r.fFreeze);
		R.Run (0.1);
		R.rE.SetTGControl (0, CTG::ControlPanic, 0);
		R.rE.ClearEffects ();
		R.Run (0.06);
		const float fAfter = R.Run (3);
		char What[80];
		snprintf (What, sizeof What, "a panic ends %s", r.pWhat);
		Check (fBefore > 0.05f && fAfter < (r.nTGDelay > 0 ? 2e-3f : 1e-3f), What, fAfter);	// (-60 dB, a slow bump: a TG's DC filter comes to rest)

		R.Set ("reverb.dattorro", "freeze", 0);
		R.rE.KeyDown (60, 110, 0);
		R.Run (0.5);
		R.rE.KeyUp (60, 0);
		R.Run (0.3);
		Check (R.Run (0.05) > 1e-4f, "and what is played then has its effects", R.Run (0.05));
	}

	// The same for one TG while another plays on: that one is not disturbed
	{
		TRig R;
		R.Set ("compressor", "enabled", 1);
		R.Set ("compressor", "threshold", -40);
		R.Set ("eq", "low_gain", 12);
		R.rE.KeyDown (45, 100, 1);
		R.Run (1.5);
		const size_t nAt = R.Sound.size ();
		const float fBefore = R.Run (0.3);
		R.rE.SetTGControl (0, CTG::ControlPanic, 0);
		R.rE.ClearEffects ();
		R.Run (0.02);
		const float fAfter = R.Run (0.3);
		Check (R.Click (nAt) < 0.003f && fAfter < 1.3f * fBefore && fAfter > 0.5f * fBefore, "another TG plays on through a panic", fAfter / fBefore);
	}

	// Far too loud, but a number: held to +40 dB; past that no sound
	{
		TRig R;
		const unsigned nTG = 0;
		for (float f : { 50.0f, 5000.0f, 5e6f, (float) NAN })
		{
			float *p = R.rE.m_OutputLevel[0];
			for (unsigned i = 0; i < Frames; i++) p[i] = i == 7 ? -f : 0.1f;
			R.rE.FinishTGs (&nTG, 1, Frames, false);
			const float fWant = f == 50 ? 50 : f == 5000 ? 100 : 0;
			Check (p[7] == -fWant && p[8] == (fWant > 0 ? 0.1f : 0) && R.rE.GetTGPeak (0) == fWant, "a TG far too loud is held, or silent", p[7]);
		}
	}

	// An output with a channel for each TG (a quad DAC's 8; one: a Pi 1): its own sound, at the master gain
	{
		TRig R;
		R.rE.SetMasterVolume (0.5f);
		R.rE.KeyDown (60, 100, 0);
		R.rE.KeyDown (67, 100, 1);
		R.Run (0.3);
		bool bOK = true;
		for (unsigned nChannels : { 2, 1 })
		{
			float Out[2 * Frames];
			R.rE.BeginChunk (Frames);
			R.rE.RenderShare (Frames, false);
			std::vector<float> TG[2];
			for (unsigned t = 0; t < 2; t++) TG[t].assign (R.rE.m_OutputLevel[t], R.rE.m_OutputLevel[t] + Frames);
			R.rE.MixEach (Out, nChannels, Frames);
			for (unsigned i = 0; i < nChannels * Frames; i++)
				bOK = bOK && fabsf (Out[i] - TG[i % nChannels][i / nChannels] * R.rE.m_fMasterVolumeApplied) < 1e-6f && (i != 9 || Out[i] != 0);
		}
		Check (bOK && R.rE.m_fMasterVolumeApplied > 0, "each TG on a channel of its own", R.rE.m_fMasterVolumeApplied);
	}

	printf ("%d failed\n", s_nFailed);
	return s_nFailed != 0;
}
