// What a synth core has of the DX7 (dx7notes.h) against the DX7's own engine (dx7notes-test.sh)
#include <algorithm>
#include <cstring>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#define private public
#include "dx7note.cpp"
#include "sin.h"
#include "lfo.h"
#undef private
#include "dx7notes.h"
#include <string>

static uint32_t s_nRandom = 1;
static int Random (int nMost)	{ s_nRandom = s_nRandom * 1664525 + 1013904223; return (s_nRandom >> 8) % (nMost + 1); }
static int s_nFailed = 0;
static void Check (bool bOK, const char *pWhat, double fGot = 0)
{
	printf ("%s: %s (%g)\n", bOK ? "ok" : "FAILED", pWhat, fGot);
	s_nFailed += !bOK;
}

// The parameters, and where operator 6 of a DX7's voice has them
static const struct { const char *pName; int nPlace, nMost; } Rows[] =
{
	{ "env.rate1", 0, 99 }, { "env.rate2", 1, 99 }, { "env.rate3", 2, 99 }, { "env.rate4", 3, 99 },
	{ "env.level1", 4, 99 }, { "env.level2", 5, 99 }, { "env.level3", 6, 99 }, { "env.level4", 7, 99 },
	{ "env.output_level", 16, 99 }, { "env.breakpoint", 8, 99 }, { "env.left_depth", 9, 99 }, { "env.right_depth", 10, 99 }, { "env.left_curve", 11, 3 }, { "env.right_curve", 12, 3 },
	{ "env.rate_scaling", 13, 7 }, { "env.amp_mod_sens", 14, 3 }, { "env.velocity_sens", 15, 7 },
	{ "pitch_eg.rate1", 126, 99 }, { "pitch_eg.rate2", 127, 99 }, { "pitch_eg.rate3", 128, 99 }, { "pitch_eg.rate4", 129, 99 },
	{ "pitch_eg.level1", 130, 99 }, { "pitch_eg.level2", 131, 99 }, { "pitch_eg.level3", 132, 99 }, { "pitch_eg.level4", 133, 99 },
	{ "lfo1.speed", 137, 99 }, { "lfo1.delay", 138, 99 }, { "lfo1.pitch_depth", 139, 99 }, { "lfo1.amp_depth", 140, 99 },
	{ "lfo1.sync", 141, 1 }, { "lfo1.wave", 142, 5 }, { "lfo1.pitch_mod_sens", 143, 7 },
};

// A voice, as both have it
struct TVoice
{
	uint8_t Patch[156];
	void Any (void)
	{
		memset (Patch, 0, sizeof Patch);
		for (const auto &r : Rows) Patch[r.nPlace] = Random (r.nMost);
		if (Random (2)) Patch[16] = 99;
		if (Random (1)) for (int n = 0; n < 4; n++) Patch[n] = 60 + Random (39);	// (fast ones, to come through)
	}
	void Change (void)	{ const auto &r = Rows[Random (16)]; Patch[r.nPlace] = Random (r.nMost); }
	void Give (CDX7Notes &rTo) const
	{
		for (unsigned n = 0; n < CDX7Notes::Params; n++) for (const auto &r : Rows) if (!strcmp (r.pName, CDX7Notes::Name (n))) rTo.Set (n, Patch[r.nPlace]);
	}
};

int main (void)
{
	Sin::init ();
	unsigned nBlocks = 0, nOff = 0, nPitchOff = 0, nOutOff = 0, nStages = 0;
	double fLevel = 0, fPitch = 0, fLFO = 0;
	for (int nRun = 0; nRun < 3000; nRun++)
	{
		const unsigned nRate = nRun % 3 == 0 ? 44100 : nRun % 3 == 1 ? 48000 : 96000;
		Env::init_sr (nRate), PitchEnv::init (nRate), Lfo::init (nRate), Freqlut::init (nRate);
		TVoice Voice;
		Voice.Any ();
		static Controllers Ctrl;
		memset ((void *) &Ctrl, 0, sizeof Ctrl);
		memset (Ctrl.amp_key_, 0xFF, sizeof Ctrl.amp_key_);
		Ctrl.values_[kControllerPitch] = 0x2000;
		Ctrl.opSwitch = 0x3f;
		const int nWheel = Random (2) ? 0 : Random (127);
		Ctrl.pitch_mod = Ctrl.amp_mod = nWheel;
		Ctrl.eg_mod = 127;

		CDX7Notes Mod (4, _N_, nRate);
		CDX7Notes::TNote Note;
		Voice.Give (Mod);
		Lfo LFO;
		LFO.reset (Voice.Patch + 137);
		Dx7Note DX7;
		const int nKey = Random (127), nVelocity = Random (127), nUp = Random (300);
		LFO.keydown ();
		DX7.init (Voice.Patch, nKey, nVelocity, nKey, -1, &Ctrl);
		Mod.Start (Note, true, nKey, nVelocity);
		const bool bEdited = nRun % 4 == 3;
		for (int n = 0; n < 1000; n++)
		{
			if (n == nUp) DX7.keyup (), Mod.Release (Note);
			if (bEdited && n < nUp && Random (60) == 0)
			{
				Voice.Change ();
				Voice.Give (Mod);
				DX7.update (Voice.Patch, nKey, nVelocity, -1, &Ctrl);
			}
			const int32_t nLFO = LFO.getsample (), nDelay = LFO.getdelay ();
			BlockMod Block (nLFO, nDelay, &Ctrl);
			DX7.preparePitch (Block, &Ctrl);
			DX7.prepareLevels (Block, &Ctrl);
			if (n > 0) Mod.Step ();			// (its first came with the note)
			const float fSemitones = Mod.Vibrato (Note, nWheel / 127.0f), f = Mod.Level (Note, nWheel / 127.0f);
			nBlocks++;
			nOutOff += Note.nOutLevel != DX7.env_cold_[0].outlevel_ || Note.nRates != DX7.env_cold_[0].rate_scaling_;
			nOff += Note.Amp.nLevel != DX7.env_[0].level_ || (n < nUp || !bEdited ? Note.Amp.nStage != DX7.env_[0].ix_ : false);
			nPitchOff += Note.Pitch.nLevel != DX7.pitchenv_.level_;
			nStages |= 1 << Note.Amp.nStage;
			const double fDB = DX7.params_[0].level_in / 16777216. * 6.0206;
			if (fDB > 12) fLevel = fmax (fLevel, fabs (20 * log10 (f) + 15 * 6.0206 - fDB));	// (at the DX7's very least: its own rounding)
			fPitch = fmax (fPitch, fabs (fSemitones - (DX7.pitchenv_.level_ + Block.pitch_mod) * 12 / 16777216.));
			fLFO = fmax (fLFO, fabs (Mod.GetLFO (Note, 0) - (nLFO / 8388608. - 1) * nDelay / 16777216.));
		}
	}
	Check (nBlocks == 3000000 && nStages == 31, "blocks compared, of every stage", nBlocks);
	Check (nOutOff == 0, "the level by the key and the velocity, the rates by the key: blocks that differ", nOutOff);
	Check (nOff == 0, "the envelope: blocks that differ", nOff);
	Check (nPitchOff == 0, "the pitch envelope", nPitchOff);
	Check (fLevel < 0.05, "its level by LFO 1 and the wheel, dB off", fLevel);
	Check (fPitch < 0.02, "the pitch by all of it, semitones off", fPitch);
	Check (fLFO < 0.01, "LFO 1", fLFO);

	// What the DX7 has not: the EGs of the routes; and when a note is over
	auto Named = [] (const char *pName) { unsigned n = 0; while (strcmp (CDX7Notes::Name (n), pName)) n++; return n; };
	CDX7Notes Mod (4, 64, 48000);
	CDX7Notes::TNote Note;
	auto Set = [&] (std::string Group, const int (&Values)[8])
	{
		for (int n = 0; n < 8; n++) Mod.Set (Named ((Group + (n < 4 ? ".rate" : ".level") + char ('1' + n % 4)).c_str ()), Values[n]);
	};
	auto Run = [&] (float fSeconds)
	{
		float f = 0;
		const CDX7Notes::TPlayed Played = { false, 1, 60, { 0 } };
		for (int n = 0; n < fSeconds * 750; n++)
		{
			float Param[4] = { 0 };
			f = Mod.Level (Note, 0);
			Mod.Add (Note, Played, Param);
			f = Param[2];
		}
		return f;
	};
	Set ("eg2", { 99, 70, 60, 70, 80, 20, 50, 10 });
	Mod.Set (Named ("route3.source"), CNoteMod::SourceEG + 1);
	Mod.Set (Named ("route3.target"), 3);
	Mod.Set (Named ("route3.depth"), 99);
	Mod.Start (Note, true, 60, 100);
	const float f1 = Run (0.01f), f3 = Run (5);
	Check (f1 > 70 && f1 <= 80.01f, "EG 2 near its first level, as it is, 0 to 99", f1);
	Check (fabs (f3 - 50) < 0.01, "held at its third", f3);
	Mod.Release (Note);
	Check (fabs (Run (5) - 10) < 0.01, "and at its fourth, let go", Run (0.01f));

	struct { int Env[8]; bool bHeld, bLetGo; } static const Over[] =
	{
		{ { 99, 99, 99, 99, 99, 99, 99, 0 }, false, true },	// (an organ's)
		{ { 90, 80, 80, 80, 99, 0, 0, 0 }, true, true },	// dies away while held
		{ { 90, 80, 80, 80, 99, 0, 0, 50 }, false, false },	// that comes back as the key goes up
		{ { 50, 99, 99, 90, 0, 99, 99, 0 }, false, true },	// silent at first
		{ { 90, 90, 90, 90, 99, 90, 80, 60 }, false, false },	// sounds on
	};
	for (const auto &r : Over)
	{
		Set ("env", r.Env);
		Mod.Start (Note, true, 60, 100);
		bool bEver = false;
		auto Last = [&] (float fSeconds) { for (int n = 0; n < fSeconds * 750; n++) Mod.Level (Note, 0), bEver |= Mod.IsOver (Note); return Mod.IsOver (Note); };
		bool bHeld = Last (4);
		const bool bEarly = bEver && !r.bHeld;
		Mod.Release (Note);
		const bool bLetGo = Last (4);
		Check (bHeld == r.bHeld && !bEarly && bLetGo == r.bLetGo, "a note is over when it is silent for good", r.Env[7]);
	}
	// (one that sounds on, and the voice then has a last level of 0)
	Mod.Set (Named ("env.level4"), 0);
	for (int n = 0; n < 1500; n++) Mod.Level (Note, 0);
	Check (Mod.IsOver (Note), "another voice, without a last level: it ends");
	return s_nFailed != 0;
}
