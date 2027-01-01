//
// races-test.cpp: the engine with a thread for each core, under ThreadSanitizer (races-test.sh, model.cpp).
//
//   core 0    what Lua does to the engine, at random: notes, settings, voices, curves, effects, the route, another synth for
//             a TG, tunings, questions about the notes; the recorder started, read as it goes on, stopped; and interrupts
//             in the middle of any of it: panics, and notes
//   core 1    chunk after chunk as CMiniDexed::ProcessSound has them: the curves, its share of the TGs, the mix, the
//             effects, the recorder, the venue EQ, the USB output's queue
//   cores 2, 3  their share of the TGs
//
// Whatever two of them touch at once without a word that says so is reported, and fails the test. After it: no note
// hangs, the recorder's samples were whole and in order, the USB queue's too.
//
#include <atomic>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <string>
#include <thread>
#include "synthengine.h"
#include "notemod.h"
#include "recorder.h"
#include "venue_eq.h"
#include "click.h"
#include "eventlog.h"
#include "usbsound.h"
#include "../../../src/cores/dexed/tonegenerator.h"
#include "dx7note.h"
#include <circle/timer.h>
#include <fatfs/ff.h>

// (the pad's and the sampler's files: none is opened here)
const uint8_t *ff_file = 0;
uint32_t ff_size = 0, ff_fail_at = 0;
int ff_open_files = 0;
volatile unsigned g_nTraceMask = 0;
void TraceWrite (unsigned, const char *, ...) {}

static const unsigned Frames = 128, Rate = 48000, TGs = 6;
static unsigned s_nFailed = 0;
static void Check (bool bOK, const std::string &What)
{
	if (!bOK && s_nFailed++ < 20) printf ("FAILED: %s\n", What.c_str ());
}

struct TRandom				// (a thread's own)
{
	uint32_t n;
	unsigned operator () (unsigned nMost) { n = n * 1103515245 + 12345; return (n >> 8) % nMost; }
	float Part (void) { return (*this) (1001) / 1000.0f; }
};

static CSynthEngine *s_pEngine;
static CVenueEQ s_VenueEQ (Rate);
static CClick s_Click (Rate);
// (a chunk takes ten times as long here: so does what CRecorder::Stop waits for one)
static CRecorder s_Recorder ([] { return CTimer::GetClockTicks () / 100; });
static const size_t RecorderFrames = 3 * 4096 + 1000;	// (a loop has room for what CRecorder::MostWrite says)
static float s_Buffer[2 * RecorderFrames];
static CUSBOutput *s_pUSB;
static CEventLog s_Log;
static volatile bool s_bEnd = false, s_bCoresEnd = false;	// (core 1 first: it waits for the others in each chunk)
static volatile unsigned s_nChunks = 0;

// ---- Cores 1 to 3: CMiniDexed's KickCores, WaitCores and Run

enum TCoreStatus { CoreStatusIdle, CoreStatusBusy };
static volatile TCoreStatus s_CoreStatus[4];

static void Core2 (unsigned nCore)
{
	while (true)
	{
		DataMemBarrier ();
		s_CoreStatus[nCore] = CoreStatusIdle;
		while (s_CoreStatus[nCore] == CoreStatusIdle)
		{
			if (s_bCoresEnd) return;
			std::this_thread::yield ();
		}
		DataMemBarrier ();
		s_pEngine->RenderShare (s_pEngine->GetChunkFrames (), false);
	}
}

static void Core1 (void)
{
	static float Mix[2 * Frames], Dry[2 * Frames], Count[2 * Frames];
	unsigned nCount = 0;
	while (!s_bEnd)
	{
		Model::MayStand ();
		s_pEngine->BeginChunk (Frames);
		DataMemBarrier ();
		for (unsigned n = 2; n < 4; n++) s_CoreStatus[n] = CoreStatusBusy;
		s_pEngine->BeginMix (Frames);
		s_pEngine->RenderShare (Frames, true);
		s_pEngine->MixReady (true);
		for (unsigned n = 2; n < 4; n++) while (s_CoreStatus[n] != CoreStatusIdle) std::this_thread::yield ();
		DataMemBarrier ();
		s_pEngine->FinishStereo (Mix, Frames, false, Dry);
		for (float f : Mix) if (!isfinite (f)) { Check (false, "a sample that is no number"); break; }

		// (what is recorded and sent says which it is, so that what comes out can be checked)
		for (unsigned i = 0; i < Frames; i++) Count[2 * i] = Count[2 * i + 1] = (nCount + i) % 65536 / 65536.0f;
		nCount += Frames;
		s_Recorder.Write (Count, 2, Frames, false);
		s_Recorder.Stamp (CTimer::GetClockTicks (), Frames);
		s_VenueEQ.Process (Mix, 2, Frames);
		s_Click.Process (Mix, 2, Frames);
		s_pUSB->Write (Mix, Frames, false);
		s_nChunks = s_nChunks + 1;
	}
}

// ---- Core 0

static TRandom s_Interrupt = { 99 };
static void Interrupt (void)				// (USB MIDI's: panics; the USB interface takes its sound)
{
	TRandom &r = s_Interrupt;
	const unsigned nTG = r (TGs);
	switch (r (8))
	{
	case 0: s_pEngine->SetTGControl (nTG, CTG::ControlPanic, 0);		break;
	case 1: s_pEngine->SetTGControl (nTG, CTG::ControlNotesOff, 0);		break;
	case 2: s_pEngine->ResetControllers (nTG);				break;
	default: {
		static int32_t Out[2 * 48];
		s_pUSB->Take (Out, 48);
		} break;
	}
}

static void Dexed (TRandom &r, unsigned nTG)		// (the DX7's own natives)
{
	CTG *p = s_pEngine->GetTG (nTG, dexed::Info);
	if (p == 0) return;
	dexed::CToneGenerator *pTG = static_cast<dexed::CToneGenerator *> (p);
	const unsigned nOp = r (6);
	uint8_t Data[156];
	for (uint8_t &n : Data) n = r (100);
	switch (r (10))
	{
	case 9: dx7_key_curve_set (1 + r (2), (const int8_t *) Data);		break;
	case 0: pTG->LoadVoice (Data);						break;
	case 1: pTG->WriteVoice (r (150), Data, 1 + r (5));			break;
	case 2: pTG->setOpExt (nOp, Data);					break;
	case 3: { const int8_t Slots[] = { (int8_t) r (8), (int8_t) r (8) }; pTG->setOpTables (nOp, Slots, r (3)); } break;
	case 4: {
		float Amps[8];
		for (float &f : Amps) f = r.Part () + 0.1f;
		dexed::CToneGenerator::BuildWaveTable (s_pEngine, r (8), Amps, 0, 8);
		} break;
	case 5: {						// an algorithm of a script's: six carriers, or a stack
		FmCore::ExtAlgorithm a;
		memset (&a, 0, sizeof a);
		a.steps = 6;
		const bool bStack = r (2);
		for (unsigned i = 0; i < 6; i++)
		{
			FmCore::ExtStep &s = a.step[i];
			s.n = 1, s.ops[0] = i, s.out = bStack && i < 5 ? 2 : 1, s.fresh = bStack && i < 5 ? 2 : 0, s.in[0] = bStack && i > 0 ? 1 : 0;
		}
		Check (FmCore::set_extended (32 + r (2), &a), "an algorithm");
		const uint8_t uchAlgorithm = 32 + r (2);
		pTG->WriteVoice (134, &uchAlgorithm, 1);
		} break;
	case 6: pTG->setOpAmountOffset (nOp, (int) r (199) - 99);		break;
	case 7: pTG->setOpGain (nOp, (int) r (60) - 30);			break;
	case 8: { uint8_t v[156], e[OP_EXT_SIZE]; pTG->GetVoice (v); pTG->getOpExt (nOp, e); } break;
	}
}

static void Curves (TRandom &r, unsigned nTG)
{
	const unsigned nSlot = r (12);
	unsigned nTarget, nArg;
	if (s_pEngine->GetCurves ()->Stop (nSlot, &nTarget, &nArg)) s_pEngine->RestoreCurveTarget (nTarget, nArg);
	if (r (4) == 0) return;
	const float Times[] = { 0, 5, 20 }, Values[] = { r.Part () * 100, r.Part () * 100, r.Part () * 100 };
	switch (r (5))
	{
	case 0: nTarget = CCurves::TargetTGParam, nArg = r (TGParamCount) << 8 | nTG;		break;
	case 1: nTarget = CCurves::TargetMasterVolume, nArg = 0;				break;
	case 2: nTarget = CCurves::TargetFX, nArg = r (CEffects::EffectUnknown) << 8 | r (8);	break;
	case 3: {					// (lua/curves.lua takes none whose row says move = "no")
		const TCoreInfo *pInfo = s_pEngine->GetTG (nTG)->GetInfo ();
		const unsigned n = pInfo->nVoiceParams > 0 ? r (pInfo->nVoiceParams) : 0;
		if (n >= pInfo->nVoiceParams || strncmp (pInfo->GetParamName (n), "font.", 5) == 0) return;
		nTarget = CCurves::TargetVoiceParam, nArg = n << 8 | nTG;
		} break;
	default: {
		nTarget = CCurves::TargetCore + r (12), nArg = nTG;
		if (s_pEngine->GetTG (nTG, dexed::Info) == 0) return;
		} break;
	}
	s_pEngine->GetCurves ()->Start (nSlot, nTarget, nArg, r (3), r (2), 3, Times, Values);
	s_pEngine->GetCurveTarget (nTarget, nArg, true);
}

static void Effects (TRandom &r)
{
	CEffects *p = s_pEngine->GetEffects ();
	const unsigned e = r (CEffects::EffectUnknown), n = r (p->GetParameterCount (e));
	switch (r (8))
	{
	case 0: p->Clear (r (2));						break;
	case 1: p->SetTempo (60 + r (100));					break;
	case 2: {
		CEffects::TStep Steps[] = { { CEffects::EffectChorus, 0, 0 }, { CEffects::EffectDelay, 2, 0 }, { CEffects::EffectReverb, 1, 0 } };
		if (r (2)) p->SetDefaultRoute (); else p->SetRoute (Steps, r (4));
		} break;
	case 3: p->GetApplied (e, n);						break;
	case 4: s_VenueEQ.SetParameter (r (CEqualizer::ParameterUnknown), r.Part ());	s_Click.Add (1000, 0.5f, 30, r (20000));	break;
	default: {
		const TEffectParameter *pInfo = p->GetParameterInfo (e, n);
		p->SetParameter (e, n, pInfo->fMin + r.Part () * (pInfo->fMax - pInfo->fMin));
		} break;
	}
}

// The recorder: a loop read while it goes on (as core/takewriter.cpp does), and what it held once it is stopped
static void Record (TRandom &r)
{
	static uint64_t nAt = 0;
	static float Copy[2 * 1024];
	auto Good = [] (const float *p, size_t n)
	{
		for (size_t i = 1; i < n; i++)
		{
			const unsigned a = (unsigned) (p[2 * (i - 1)] * 65536), b = (unsigned) (p[2 * i] * 65536);
			if (b != (a + 1) % 65536) return false;
		}
		return true;
	};
	switch (r (200))
	{
	case 0:
		s_Recorder.Stop ();
		for (unsigned i = 0; i < 2; i++)
		{
			const float *p;
			size_t n;
			if (s_Recorder.GetPiece (i, &p, &n)) Check (Good (p, n), "what the recorder held is not in order");
		}
		s_Recorder.GetHeldStart ();
		s_Recorder.Configure (r (3) != 0, r (2) ? 0 : 9000);
		s_Recorder.Start ();
		nAt = 0;
		break;
	case 1: s_Recorder.ResetPeak ();	break;
	case 2: s_Recorder.GetPeak (); s_Recorder.GetClips ();	break;
	case 3: {					// what the count shows is there, and by the recorder's own means
		if (!s_Recorder.IsLoop ()) break;
		const float *p;
		Model::Still (true);
		const uint64_t nTotal = s_Recorder.GetTotalFrames ();
		const size_t n = nTotal > Frames ? s_Recorder.GetSpan (nTotal - Frames, Frames, &p) : 0;
		Check (Good (p, n), "the newest of the loop is not in order");
		Model::Still (false);
		} break;
	default: {
		if (!s_Recorder.IsLoop ()) break;
		const float *p;
		const size_t n = s_Recorder.GetSpan (nAt, 1024, &p);
		if (n == 0) break;
		Model::Peek (Copy, p, 2 * n * sizeof *Copy);
		if (s_Recorder.Holds (nAt)) Check (Good (Copy, n), "a piece of the loop is not in order"), nAt += n;
		else nAt = s_Recorder.GetTotalFrames ();
		} break;
	}
}

static void Ask (TRandom &r, unsigned nTG)
{
	unsigned nDown, nPedals;
	s_pEngine->GetVoiceCount (nTG, nDown, nPedals);
	int nNote;
	bool bDown, bHeld, bSounding;
	float fLevel, fGain, fPitch;
	s_pEngine->GetVoiceInfo (nTG, r (16), nNote, bDown, bHeld, bSounding, fLevel, fGain, fPitch);
	uint8_t State[128] = { 0 }, Level[128] = { 0 };
	s_pEngine->GetNotes (nTG, State, Level);
	s_pEngine->GetTGPeak (nTG);
	s_pEngine->GetFade ();
	s_pEngine->GetNotFinite ();
	s_pEngine->GetEventsDropped ();
	md_output_info Out;
	md_usb_audio_info USB;
	s_pUSB->GetInfo (&Out, &USB);
}

static void Core0 (unsigned nSeed, unsigned nSeconds)
{
	TRandom r = { nSeed };
	static uint8_t Response[128];
	const unsigned nEnd = CTimer::GetClockTicks () + nSeconds * 1000000;
	unsigned nSteps = 0;
	Model::IsCore0 (Interrupt, 40);
	for (; (int) (nEnd - CTimer::GetClockTicks ()) > 0; nSteps++)
	{
		const unsigned nTG = r (TGs), nKey = 36 + r (48);
		switch (r (24))
		{
		case 0: case 1: case 2: s_pEngine->KeyDown (nKey, 1 + r (127), nTG, r (3) * 2000, r.Part ());	break;
		case 3: case 4: s_pEngine->KeyUp (nKey, nTG, r (3) * 2000);	break;
		case 5: {
			int16_t Keys[3 * CSynthEngine::KeyFields];
			for (unsigned i = 0; i < 3; i++)
			{
				int16_t *p = Keys + i * CSynthEngine::KeyFields;
				p[0] = 1 + r (TGs), p[1] = nKey, p[2] = r (2) * 100, p[3] = CSynthEngine::FullGain;
			}
			s_pEngine->KeysTogether (Keys, 3, r (2) * 1000);
			} break;
		case 6: case 7: case 8: {
			const unsigned n = r (TGParamCount);
			s_pEngine->SetTGParam (n, TGParamInfo[n].nMin + r (TGParamInfo[n].nMax - TGParamInfo[n].nMin + 1), nTG);
			} break;
		case 9: s_pEngine->SetTGControl (nTG, r (CTG::ControlUnknown), r (2) * r (128));	break;
		case 10: s_pEngine->SetNoteGain (nKey, nTG, r.Part ());		break;
		case 11: s_pEngine->SetNotePitch (nKey, nTG, r.Part ());	break;
		case 12: s_pEngine->SetNotePressure (nKey, nTG, r (128));	break;
		case 13: {
			CTG *pTG = s_pEngine->GetTG (nTG);
			if (pTG->GetInfo ()->nVoiceParams > 0) pTG->SetVoiceParam (r (pTG->GetInfo ()->nVoiceParams), r (100));
			} break;
		case 14: if (r (4) == 0) s_pEngine->SetCore (nTG, r (5));	break;
		case 15: Curves (r, nTG);					break;
		case 16: case 17: Effects (r);					break;
		case 18: Dexed (r, nTG);					break;
		case 19:
			for (uint8_t &n : Response) n = r (128);
			s_pEngine->SetResponse (nTG, r (4), r (2) ? Response : 0);
			if (r (2)) s_pEngine->SetTuneOffset ((int) r (200) - 100);
			if (r (2)) s_pEngine->GetTG (nTG)->Retune ();
			break;
		case 20:
			s_pEngine->SetFade (r.Part (), r (30), (CSynthEngine::TFadeOf) r (2));
			s_pEngine->SetMasterVolume (r.Part ());
			s_pEngine->SetMute (r (4) == 0);
			s_pEngine->SetVoices (1 + r (32));
			break;
		case 21: Ask (r, nTG);						break;
		case 22: CBeat::Set (60 + r (100), r (1000), r (2));		break;
		case 23:
			if (r (100) == 0) s_pUSB->Close (0), s_pUSB->Open (0);	// (an interface comes and goes)
			s_Recorder.ClockAt (CTimer::GetClockTicks (), Rate);
			break;
		}
		Record (r);
		if (nSteps % 16 == 0) std::this_thread::sleep_for (std::chrono::microseconds (100));	// (the main loop's other work)
	}
	Model::IsCore0 (Interrupt, 0);
	printf ("%u steps of core 0 and %u chunks\n", nSteps, (unsigned) s_nChunks);

	// Every key let go, and a panic: nothing may sound, or be held, a few chunks later
	for (unsigned i = 0; i < CCurves::MaxCurves; i++)
	{
		unsigned nTarget, nArg;
		if (s_pEngine->GetCurves ()->Stop (i, &nTarget, &nArg)) s_pEngine->RestoreCurveTarget (nTarget, nArg);
	}
	for (unsigned nTG = 0; nTG < TGs; nTG++) s_pEngine->SetTGControl (nTG, CTG::ControlPanic, 0);
	for (unsigned nFrom = s_nChunks; s_nChunks - nFrom < 60;) std::this_thread::yield ();
	for (unsigned nTG = 0; nTG < TGs; nTG++)
	{
		unsigned nDown, nPedals;
		const unsigned nSounding = s_pEngine->GetVoiceCount (nTG, nDown, nPedals);
		Check (nSounding == 0 && nDown == 0 && nPedals == 0, "TG " + std::to_string (nTG + 1) + ": "
		       + std::to_string (nSounding) + " notes, " + std::to_string (nDown) + " keys after a panic");
	}
}

int main (int argc, char **argv)
{
	const unsigned nSeconds = argc > 1 ? atoi (argv[1]) : 3, nSeed = argc > 2 ? atoi (argv[2]) : 1;
	s_pEngine = new CSynthEngine (TGs, 8, Rate, Frames, 0);
	s_pEngine->SetMasterVolume (1.0f);
	s_pUSB = new CUSBOutput (Rate, Frames, 1);
	s_pUSB->Open (0);
	s_Recorder.SetBuffer (s_Buffer, RecorderFrames, 2);
	s_Recorder.Configure (true, 0);
	s_Recorder.Start ();
	for (volatile TCoreStatus &r : s_CoreStatus) r = CoreStatusBusy;

	std::thread Two (Core2, 2), Three (Core2, 3);
	for (unsigned n = 2; n < 4; n++) while (s_CoreStatus[n] != CoreStatusIdle) std::this_thread::yield ();
	std::thread One (Core1);
	Core0 (nSeed, nSeconds);
	s_Recorder.Stop ();
	s_bEnd = true;
	One.join ();
	s_bCoresEnd = true;
	Two.join ();
	Three.join ();
	printf (s_nFailed ? "%u FAILED\n" : "ok\n", s_nFailed);
	return s_nFailed ? 1 : 0;
}
