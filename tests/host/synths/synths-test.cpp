// synths-test.cpp: several synth cores in one engine (synths-test.sh)
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <vector>
#include "synthengine.h"
#include "synth_dexed.h"
#include "freqlut.h"
#include "cores/sampler/tonegenerator.h"

// (the pad's files: none is opened here)
#include <fatfs/ff.h>
const uint8_t *ff_file = 0;
uint32_t ff_size = 0, ff_fail_at = 0;
int ff_open_files = 0;
volatile unsigned g_nTraceMask = 0;
void TraceWrite (unsigned, const char *, ...) {}

static int s_nFailed = 0;
static void Check (bool bOK, const char *pWhat)
{
	printf ("%s: %s\n", bOK ? "ok" : "FAILED", pWhat);
	if (!bOK) s_nFailed++;
}

static uint32_t s_nSeed = 1;
static unsigned Random (unsigned n) { s_nSeed = s_nSeed * 1103515245 + 12345; return (s_nSeed >> 8) % n; }

static const unsigned Most = 256, Rate = 48000;
static unsigned Frames = Most;
enum { Dexed_, Square, Pad, Sampler, Analog };		// (as synths-test.sh has them)

// Every parameter of TG nTG's voice at something that sounds
static void Voice (CSynthEngine &rE, unsigned nTG)
{
	CTG *pTG = rE.GetTG (nTG);
	const TCoreInfo *pInfo = pTG->GetInfo ();
	for (unsigned n = 0; n < pInfo->nVoiceParams; n++)
	{
		const char *p = pInfo->GetParamName (n);
		if (!strncmp (p, "env.rate", 8) || !strncmp (p, "env.level", 9) || !strcmp (p, "env.output_level") || !strncmp (p, "pitch_eg.", 9))
		{
			// (a DX7's envelopes: on at once, off soon, the pitch as it is)
			pTG->SetVoiceParam (n, p[0] == 'p' ? strstr (p, "level") ? 50 : 99 : !strcmp (p, "env.level4") ? 0 : !strcmp (p, "env.rate4") ? 60 : 99);
			continue;
		}
		pTG->SetVoiceParam (n, strstr (p, "attack") ? 0 : strstr (p, "release") ? 40 : strstr (p, "cutoff") ? 100
			: strstr (p, "sustain") || strstr (p, "width") ? 60 : 0);
	}
}

static std::vector<float> Run (CSynthEngine &rE, unsigned nChunks, unsigned nTG, float *pPeak = 0)
{
	static float Out[2 * Most];
	std::vector<float> Sound;
	for (unsigned c = 0; c < nChunks; c++)
	{
		rE.BeginChunk (Frames);
		rE.BeginMix (Frames);
		rE.RenderShare (Frames, true);
		rE.MixReady (true);
		rE.FinishStereo (Out, Frames, false);
		const unsigned n = rE.GetTG (nTG)->GetInfo ()->nChannels * Frames;
		Sound.insert (Sound.end (), rE.m_OutputLevel[nTG], rE.m_OutputLevel[nTG] + n);
		for (unsigned i = 0; i < 2 * Frames; i++) if (!isfinite (Out[i])) { Check (false, "a sample that is no number"); exit (1); }
		if (pPeak) for (unsigned t = 0; t < rE.GetToneGenerators (); t++) pPeak[t] = rE.GetTGPeak (t);
	}
	return Sound;
}

// TG 1's sound, held notes and a few new ones, while bOthers: every other TG's synth, notes and settings change
static std::vector<float> Watched (bool bOthers, unsigned nCore)
{
	Freqlut::initDone = false;
	CSynthEngine &rE = *new CSynthEngine (8, 16, Rate, Frames, 0);
	rE.SetMasterVolume (1.0f);
	s_nSeed = 1;
	rE.SetCore (1, nCore);
	Voice (rE, 1);
	std::vector<float> Sound;
	unsigned nChanges = 0;
	for (unsigned i = 0; i < 400; i++)
	{
		if (i % 40 == 0) rE.KeyDown (40 + i / 10, 100, 1, i % 80 ? 1000 : 0);
		if (i % 40 == 30) rE.KeyUp (40 + i / 40 * 4, 1);
		for (unsigned k = 0; bOthers && k < 4; k++)
		{
			unsigned nTG = Random (7);
			nTG += nTG >= 1;
			switch (Random (6))
			{
			case 0: {
				CTG *pWas = rE.GetTG (nTG);
				if (!rE.SetCore (nTG, Random (3))) Check (false, "SetCore");
				nChanges += pWas != rE.GetTG (nTG);
				Voice (rE, nTG);
				} break;
			case 1:	rE.KeyUp (30 + Random (60), nTG);	break;
			case 2:	rE.SetTGParam (Random (TGParamCount), (int) Random (128), nTG);	break;
			case 3:	rE.SetTGControl (nTG, Random (CTG::ControlUnknown), Random (2) * Random (128));	break;
			case 4: {	// (keys of several TGs together: each waits for its frame)
				int16_t Keys[2 * CSynthEngine::KeyFields];
				for (unsigned n = 0; n < 2; n++)
				{
					int16_t *p = Keys + n * CSynthEngine::KeyFields;
					p[0] = nTG + 1, p[1] = 40 + Random (40), p[2] = Random (128), p[3] = CSynthEngine::FullGain;
				}
				rE.KeysTogether (Keys, 2, Random (3) * 3000);
				} break;
			default: rE.KeyDown (30 + Random (60), 1 + Random (127), nTG, Random (3) * 4000);	break;
			}
		}
		std::vector<float> Chunk = Run (rE, 1, 1);
		Sound.insert (Sound.end (), Chunk.begin (), Chunk.end ());
	}
	if (bOthers) Check (nChanges > 50, "the others changed their synths, time after time");
	return Sound;
}

int main (void)
{
	Check (!strcmp (CSynthEngine::GetCoreInfo (0)->pName, "dexed") && !strcmp (CSynthEngine::GetCoreInfo (2)->pName, "pad")
	       && !strcmp (CSynthEngine::GetCoreInfo (3)->pName, "sampler") && !strcmp (CSynthEngine::GetCoreInfo (4)->pName, "analog") && CSynthEngine::GetCoreInfo (5) == 0, "the cores there are");

	for (unsigned nCore : { (unsigned) Square, (unsigned) Pad })
	{
		std::vector<float> A = Watched (false, nCore), B = Watched (true, nCore);
		float fPeak = 0;
		for (float f : A) fPeak = std::max (fPeak, fabsf (f));
		char What[100];
		snprintf (What, sizeof What, "%s: to the bit the same, whatever the other TGs do", CSynthEngine::GetCoreInfo (nCore)->pName);
		Check (fPeak > 0.001f && A.size () == B.size () && !memcmp (A.data (), B.data (), A.size () * sizeof A[0]), What);
	}

	// A change of synth: the last chunk of the one before ends its notes, and then it is not heard
	CSynthEngine &rE = *new CSynthEngine (4, 16, Rate, Frames, 0);
	rE.SetMasterVolume (1.0f);
	float Peaks[8];
	char Text[100];
	for (unsigned n : { Square, Pad, Sampler, Square })
	{
		rE.SetTGParam (TGParamVolume, 100, 0);
		rE.SetTGParam (TGParamPolyphony, 5, 0);
		rE.SetTGParam (TGParamCompressor, 0, 0);	// (as Lua has it for these; its DC filter leaves a hundredth of a loud note there)
		Check (rE.SetCore (0, n) && rE.GetCore (0) == n, "another synth");
		Voice (rE, 0);
		for (unsigned k = 0; k < 9; k++) rE.KeyDown (50 + 2 * k, 100, 0);
		std::vector<float> S = Run (rE, 60, 0, Peaks);
		unsigned nDown, nPedals;
		Check (Peaks[0] > 0.001f && rE.GetVoiceCount (0, nDown, nPedals) == 5, "it plays, with the TG's settings");
		const unsigned nOther = n == Square ? Pad : Square;
		rE.SetCore (0, nOther);
		S = Run (rE, 1, 0, Peaks);
		// (no step longer than the sound's own as it ends)
		snprintf (Text, sizeof Text, "its notes end within a chunk (%g of %g)", (double) S[Frames - 1], (double) Peaks[0]);
		Check (fabsf (S[Frames - 1]) < 1e-3f, Text);
		Run (rE, 2, 0, Peaks);
		Check (Peaks[0] == 0, "then silence");
		rE.SetCore (0, n);
		Run (rE, 1, 0);			// (the last chunk of the other)
		float fMost = 0;
		for (float f : Run (rE, 20, 0)) fMost = std::max (fMost, fabsf (f));
		Check (fMost == 0, "and back, with no key: silence");
		rE.SetCore (0, nOther);
		Run (rE, 2, 0);
	}

	// A key held through a panic or all notes off, let go after another is struck at the pitch that it had
	for (unsigned nCore = 0; nCore < 4; nCore++)
	{
		for (unsigned nControl : { (unsigned) CTG::ControlPanic, (unsigned) CTG::ControlNotesOff })
		{
			rE.SetCore (0, nCore);
			rE.SetNoteLimits (0, 127, 12, 0);
			rE.KeyDown (48, 100, 0);
			Run (rE, 4, 0);
			rE.SetTGControl (0, nControl, 0);
			rE.SetNoteLimits (0, 127, 0, 0);
			rE.KeyDown (60, 100, 0);
			Run (rE, 4, 0);
			rE.KeyUp (48, 0);
			Run (rE, 4, 0);
			uint8_t State[128] = { 0 }, Level[128] = { 0 };
			rE.GetTG (0)->GetNotes (State, Level);
			Check (State[60] == 3, "a key held through a panic ends no other's note when it is let go");
			rE.KeyUp (60, 0);
			Run (rE, 4, 0);
			unsigned nDown, nPedals;
			rE.GetVoiceCount (0, nDown, nPedals);
			Check (nDown == 0, "and the other is let go by its own");
			rE.SetTGControl (0, CTG::ControlPanic, 0);
		}
	}

	// Far on in time: keys that wait for a frame, on a synth that is made only now
	Run (rE, 2000, 0);
	rE.SetCore (1, Pad);
	Voice (rE, 1);
	int16_t Keys[2 * CSynthEngine::KeyFields] = { 1, 60, 100, CSynthEngine::FullGain, 2, 60, 100, CSynthEngine::FullGain };
	Voice (rE, 0);
	rE.KeysTogether (Keys, 2);
	Run (rE, 40, 0, Peaks);
	Check (Peaks[0] > 0.001f && Peaks[1] > 0.001f, "keys together, on a synth new to the TG");

	// Curves: a volume that one has faded out stays so through a change of synth; and a full reset
	// takes away what one has done to a voice's parameter, which the voice's own value does not
	{
		auto Move = [&] (unsigned nTarget, unsigned nParam, float fTo)
		{
			const float Times[2] = { 0, 0.01f }, Values[2] = { fTo, fTo };
			return rE.GetCurves ()->Start (0, nTarget, nParam << 8, CCurves::InterpLinear, false, 2, Times, Values);
		};
		rE.SetCore (0, Pad);
		Voice (rE, 0);
		rE.SetTGParam (TGParamVolume, 100, 0);
		Check (Move (CCurves::TargetTGParam, TGParamVolume, 0), "a curve");
		Run (rE, 10, 0);
		rE.SetCore (0, Square);
		Run (rE, 3, 0);
		Check (rE.GetCurveTarget (CCurves::TargetTGParam, TGParamVolume << 8, true) == 0, "a faded TG stays so with another synth");
		rE.GetCurves ()->Stop (0, 0, 0);

		rE.SetCore (0, Pad);
		Voice (rE, 0);
		unsigned nCutoff = 0;
		while (!strstr (rE.GetTG (0)->GetInfo ()->GetParamName (nCutoff), "cutoff")) nCutoff++;
		Move (CCurves::TargetVoiceParam, nCutoff, 10);
		Run (rE, 10, 0);
		Check (rE.GetTG (0)->GetVoiceParam (nCutoff, true) == 10, "a curve on the cutoff");
		rE.Silence ();
		Check (rE.GetTG (0)->GetVoiceParam (nCutoff, true) == 100, "a full reset gives the voice its cutoff again");

		// A note louder than +12 dB is the loudest on the keyboard shown, not the softest
		rE.SetCore (0, Square);
		Voice (rE, 0);
		for (unsigned n = 0; n < rE.GetTG (0)->GetInfo ()->nVoiceParams; n++)
		{
			if (strstr (rE.GetTG (0)->GetInfo ()->GetParamName (n), "sustain")) rE.GetTG (0)->SetVoiceParam (n, 99);
		}
		rE.SetTGParam (TGParamVolume, 127, 0);
		rE.KeyDown (60, 127, 0);
		rE.SetNoteGain (60, 0, 8);
		Run (rE, 10, 0);
		uint8_t State[128] = { 0 }, Level[128] = { 0 };
		rE.GetNotes (0, State, Level);
		int nNote;
		bool bDown, bSustained, bSounding;
		float fLevel = 0, fMost = 0, fGain, fPitch;
		for (unsigned v = 0; rE.GetVoiceInfo (0, v, nNote, bDown, bSustained, bSounding, fLevel, fGain, fPitch); v++)
		{
			if (bSounding && nNote == 60) fMost = std::max (fMost, fLevel);
		}
		printf ("a note of level %.2f, shown as %.2f\n", fMost, Level[60] / 16.0f);
		Check (fMost > 16.0f && Level[60] == 255, "a very loud note is shown so");
	}

	// A filter that sings by itself, and a panic: it ends, in every synth, and the next note is as it was
	// (oversampled too: what the way down still has, far below hearing, must not set it off again)
	for (unsigned nTimes : { 1, 2, 4 }) for (unsigned nFrames : { 64u, 128u, Most })
	{
		Frames = nFrames;
		CSynthEngine &rE = *new CSynthEngine (1, 16, Rate, Frames, 0, nTimes);
		rE.SetMasterVolume (1.0f);
		for (unsigned nCore : { Dexed_, Square, Pad, Sampler, Analog }) for (unsigned nMode : { 1, 2 })
		{
			rE.SetCore (0, nCore);
			Voice (rE, 0);
			rE.SetTGParam (TGParamFilterMode, nMode, 0);
			rE.SetTGParam (TGParamCutoff, 60, 0);
			rE.SetTGParam (TGParamResonance, 99, 0);
			rE.KeyDown (60, 100, 0);
			Run (rE, 100, 0);
			const float fSung = rE.GetTGPeak (0);
			rE.SetTGControl (0, CTG::ControlPanic, 0);
			Run (rE, 800, 0);
			char Text[160];
			const float fAfter = rE.GetTGPeak (0);
			rE.SetTGControl (0, CTG::ControlPanic, 0);	// (a second one, as a sequencer's stop sends many: not the next note's)
			Run (rE, 20, 0);
			rE.KeyDown (60, 100, 0);
			Run (rE, 100, 0);
			snprintf (Text, sizeof Text, "%s x%u, chunks of %u, filter %u at resonance 99: %.3f, after a panic %g, and the next note %.3f", rE.GetTG (0)->GetInfo ()->pName, nTimes, Frames, nMode, fSung, fAfter, rE.GetTGPeak (0));
			Check (fAfter < 1e-5f && rE.GetTGPeak (0) > 0.5f * fSung, Text);
			rE.KeyUp (60, 0);
			Run (rE, 1200, 0);
			snprintf (Text, sizeof Text, "%s x%u, chunks of %u, filter %u: with no panic after it, it sings on: %.3f", rE.GetTG (0)->GetInfo ()->pName, nTimes, Frames, nMode, rE.GetTGPeak (0));
			Check (rE.GetTGPeak (0) > 1e-3f || nCore == Square, Text);	// (its notes are too quiet to set the filter off)
			rE.SetTGControl (0, CTG::ControlPanic, 0);
			Run (rE, 10, 0);
		}
	}

	Frames = Most;

	// Drone: a key whose note another took sounds again at its next press
	{
		CSynthEngine &rE = *new CSynthEngine (1, 16, Rate, Frames, 0);
		rE.SetMasterVolume (1.0f);
		rE.SetCore (0, Square);
		Voice (rE, 0);
		for (unsigned n = 0; n < rE.GetTG (0)->GetInfo ()->nVoiceParams; n++)
		{
			if (strstr (rE.GetTG (0)->GetInfo ()->GetParamName (n), "sustain")) rE.GetTG (0)->SetVoiceParam (n, 99);
		}
		rE.SetTGParam (TGParamDrone, 1, 0);
		rE.SetTGParam (TGParamPolyphony, 2, 0);
		auto Press = [&] (int nKey) { rE.KeyDown (nKey, 100, 0); rE.KeyUp (nKey, 0); Run (rE, 20, 0); };
		auto Plays = [&] (int nKey) { uint8_t State[128] = { 0 }, Level[128]; rE.GetNotes (0, State, Level); return State[nKey] == 3; };
		for (int nKey : { 60, 64, 67 }) Press (nKey);
		Check (!Plays (60) && Plays (64) && Plays (67), "a drone of two notes: the third takes the first's place");
		Press (60);
		Check (Plays (60), "and that one sounds at its next press");
		Press (60);
		Check (!Plays (60), "and ends at the one after");
	}

	// A synth that its TG has left is known to be (the files that it played are free: grain-test.cpp)
	{
		CSynthEngine &rE = *new CSynthEngine (1, 16, Rate, Frames, 0);
		rE.SetCore (0, Sampler);
		Voice (rE, 0);
		auto *p = static_cast<sampler::CToneGenerator *> (rE.GetTG (0));
		rE.KeyDown (60, 100, 0);
		Run (rE, 10, 0);
		const bool bPlayed = p->IsPlayed ();
		rE.SetCore (0, Square);
		Run (rE, 1, 0);
		const bool bLast = p->IsPlayed ();	// (it is rendered once more)
		Run (rE, 5, 0);
		Check (bPlayed && bLast && !p->IsPlayed (), "a synth that its TG has left is no longer played");
	}

	printf ("%d failed\n", s_nFailed);
	return s_nFailed != 0;
}
