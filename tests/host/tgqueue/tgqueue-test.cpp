// Host test of a TG's event queue (src/audio/tgevents.h): what ends
// sound is never dropped from it.
//
// Keys sent together (CSynthEngine::KeysTogether, a note several TGs play)
// are queued for the next chunk, and every event after them waits in the
// queue too. A mod wheel's CCs faster than the chunks filled it, and the
// key ups behind them were dropped: the notes hung (seen on a Pi 4, test
// routing's burst, about one run in sixteen). Here no chunk renders while
// the events come, so the queue fills every time: after a chunk that
// starts the notes, another note's keys (queued) and the flood behind.
//
// And the adapter's lock on Dexed's setters: an amount offset (a curve's, core
// 1) and an operator's second table (core 0) set at the same time by two
// threads each count as a change (Dexed::opExtChanged: one that did not left
// the notes on the old settings).

// And the pedals and what ends notes (synth_dexed's pedals): no key, pedal
// or note is left held by them, and none is cut while something
// holds it. What ends every note at once does it without a click (synth_dexed's held).

#include "tonegenerator.h"

// (what is in tonegenerator.cpp, with the engine: not used here)
namespace dexed
{
void CToneGenerator::ApplyParam (unsigned nParam, const float *pApplied) {}
void CToneGenerator::ApplyCurveTarget (unsigned n, float fValue) {}
float CToneGenerator::GetCurveTarget (unsigned n) { return 0; }
unsigned CToneGenerator::Dump (char *pBuffer, unsigned nSize) { return 0; }
}
using namespace dexed;
#include <stdio.h>
#include <thread>

static int s_nFailed = 0;

static void Check (bool bOK, const char *pWhat)
{
	printf ("%s: %s\n", bOK ? "ok" : "FAILED", pWhat);
	if (!bOK) s_nFailed++;
}

static float s_Buffer[256];

class CSerial : public CToneGenerator
{
public:
	CSerial (void) : CToneGenerator ({ 1, 48000 }) {}
	uint32_t Get (void) const { return op_ext_serial; }
};

static unsigned Down (CToneGenerator *p)
{
	unsigned nDown, nPedals;
	p->GetVoiceCount (nDown, nPedals);
	return nDown;
}

// A flood of nFlood controls behind two keys sent together, then fnEnd
template <class TEnd>
static unsigned Flood (unsigned nFlood, TEnd fnEnd)
{
	CToneGenerator *p = new CToneGenerator ({ 16, 48000 });
	p->Render (s_Buffer, 256);
	p->keydownAt (72, 100, 0);
	p->keydownAt (74, 100, 0);
	p->Render (s_Buffer, 256);		// they play
	p->keydownAt (76, 100, 0);		// (the next note's: what follows waits)
	for (unsigned i = 0; i < nFlood; i++)
	{
		p->Control (CToneGenerator::ControlModWheel, (uint8_t) (i % 128));
		p->Control (CToneGenerator::ControlRefresh, 0);
	}
	fnEnd (p);
	p->keyup (76);
	for (int i = 0; i < 8; i++) p->Render (s_Buffer, 256);
	unsigned nDown = Down (p);
	delete p;
	return nDown;
}

// A TG for a script of keys and controls, each in a chunk of its own
class CPlay : public CToneGenerator
{
public:
	CPlay (bool bMono = false) : CToneGenerator ({ 16, 48000 }) { setMonoMode (bMono); Run (); }
	void Run (void)			{ Render (s_Buffer, 256); }
	CPlay &On (int n)		{ keydown (n, 100); Run (); return *this; }
	CPlay &Off (int n)		{ keyup (n); Run (); return *this; }
	CPlay &Do (TControl c, int v)	{ Control (c, v); Run (); return *this; }
	// Note n: 'd' its key down, 'h' a pedal holds it, 'r' let go, '-' no voice
	char State (int n)
	{
		for (unsigned v = 0; v < 16; v++)
		{
			int nNote;
			bool bDown, bHeld, bSounding;
			float f;
			if (GetVoiceInfo (v, nNote, bDown, bHeld, bSounding, f, f, f) && nNote == n)
			{
				return bDown ? 'd' : bHeld ? 'h' : 'r';
			}
		}
		return '-';
	}
	// Whether note n sounds on, 40 chunks later
	bool Sounds (int n)
	{
		for (int i = 0; i < 40; i++) Run ();
		int nNote;
		bool bDown, bHeld, bSounding;
		float f;
		for (unsigned v = 0; v < 16; v++)
			if (GetVoiceInfo (v, nNote, bDown, bHeld, bSounding, f, f, f) && nNote == n && bSounding) return true;
		return false;
	}
	unsigned Pedals (void)	{ unsigned d, p; GetVoiceCount (d, p); return p; }
};

static void Pedals (void)
{
	typedef CToneGenerator A;
	const A::TControl Up[4] = { A::ControlSustain, A::ControlSostenuto, A::ControlHold, A::ControlPanic };

	// mono, two keys, all of it ended with the key ups lost
	for (int c : { A::ControlPanic, A::ControlNotesOff })
	{
		CPlay P (true);
		P.On (48).On (60).Do ((A::TControl) c, 0);
		Check (Down (&P) == 0, "mono: a panic, notes off: the key held under the note is up too");
		P.On (64).Off (64);
		Check (P.State (48) != 'd', "mono: the next note let go does not fall back to it");
	}
	{
		CPlay P (true);
		P.On (48).On (60);
		Check (Down (&P) == 2, "mono: two keys down are counted");
	}
	for (int i = 0; i < 3; i++)
	{
		CPlay P;
		P.Do (Up[i], 1);
		Check (P.Pedals () == 1u << i, "a pedal down is known");
		P.Do (A::ControlPanic, 0).On (60).Off (60);
		Check (P.Pedals () == 0 && P.State (60) == 'r', "a panic puts each pedal up");
		uint8_t Voice[156];
		P.getVoiceData (Voice);
		P.Do (Up[i], 1);
		P.loadVoiceParameters (Voice);
		P.On (60).Off (60);
		// (sostenuto holds only the keys down as it goes down)
		Check (P.Pedals () == 1u << i && P.State (60) == (i == 1 ? 'r' : 'h'),
		       "a voice loaded: the pedal still holds");
		P.Do (Up[i], 0);
		Check (P.State (60) == 'r', "... and lets go");
	}
	for (int i = 0; i < 3; i++)
	{
		CPlay P;
		P.Do (Up[i], 1).On (60);
		if (i == 1) P.Do (Up[i], 0).Do (Up[i], 1);	// (sostenuto: the keys down as it goes down)
		P.Do (Up[i], 0);
		Check (P.State (60) == 'd', "a pedal up: a note whose key is down plays on");
		P.Off (60);
		Check (P.State (60) == 'r', "... until its key is up, and nothing says it is held");
		for (int j = 0; j < 3; j++)
		{
			if (i == j) continue;
			CPlay Q;
			Q.Do (A::ControlSustain, i == 0 || j == 0).Do (A::ControlHold, i == 2 || j == 2).On (60);
			Q.Do (A::ControlSostenuto, i == 1 || j == 1).Off (60).Do (Up[i], 0);
			Check (Q.State (60) == 'h', "a pedal up while another holds the note: held");
			Q.Do (Up[j], 0);
			Check (Q.State (60) == 'r', "... until that is up");
		}
	}
	for (A::TControl Other : { A::ControlSustain, A::ControlSostenuto })
	{
		CPlay P;		// hold lets go of its notes at the next key: not of another pedal's
		P.Do (A::ControlHold, 1).On (60);
		P.Do (Other, 1).Off (60).On (72);
		Check (P.State (60) == 'h' && P.Sounds (60), "hold: the next key leaves what another pedal holds");
		P.Off (72).Do (A::ControlHold, 0).Do (Other, 0);
		Check (!P.Sounds (60) && !P.Sounds (72), "... until that is up");
		P.Do (A::ControlHold, 1).On (62).Off (62).On (74);
		Check (!P.Sounds (62), "... and hold's own are let go");
	}
	{
		CPlay P;		// fewer voices, and a note in the same chunk
		P.On (60).On (62).On (64).Do (A::ControlSostenuto, 1).Off (60).Off (62).Off (64);
		P.SetVoices (1);
		P.keydownAt (70, 100, 0);
		P.Control (A::ControlSostenuto, 0);
		P.keydownAt (71, 100, 0);
		P.Run ();
		P.SetVoices (16);
		P.Off (70).Off (71);
		Check (Down (&P) == 0, "voices taken away: no key left down in them");
	}
	{
		CPlay P;		// more key ups than the queue holds
		A::EndLost () = false;
		P.keydownAt (60, 100, 0);
		for (int i = 0; i < 255; i++) P.keyup (10);
		Check (!A::EndLost (), "a full queue: nothing lost yet");
		P.keyup (60);
		Check (A::EndLost (), "a key up lost is said");
		P.Run ();
	}
}

// The gain a key goes down with (a soft layer's): from the first sample, at once and
// queued; in mono a key that takes the note over ramps to its own, and back
static float s_fStep;			// the largest step from a sample to the next
static float Peak (CToneGenerator *p, unsigned nChunks)
{
	float fPeak = 0;
	static float s_fLast;
	s_fStep = 0;
	for (unsigned n = 0; n < nChunks; n++)
	{
		p->Render (s_Buffer, 256);
		for (unsigned i = 0; i < 256; i++)
		{
			fPeak = fmaxf (fPeak, fabsf (s_Buffer[i]));
			if (n + i > 0) s_fStep = fmaxf (s_fStep, fabsf (s_Buffer[i] - s_fLast));
			s_fLast = s_Buffer[i];
		}
	}
	return fPeak;
}

// What ends every note at once: no click (the sound went from where it was to 0
// from one sample to the next)
static void Ends (void)
{
	typedef CToneGenerator A;
	static const char *const Name[] = { "a panic", "notes off", "mono", "a voice loaded" };
	for (unsigned nOver : { 1u, 4u })
		for (int i = 0; i < 4; i++)
		{
			CToneGenerator P ({ 16, 48000, nOver });
			float fMost = 0, fWorst = 0, fRest = 0;
			for (unsigned nChunks = 40; nChunks < 60; nChunks++)	// (each at another place of the wave)
			{
				P.setMonoMode (false);
				P.keydown (48, 127);
				Peak (&P, nChunks);
				fMost = fmaxf (fMost, s_fStep);
				const float fLast = s_Buffer[255];
				uint8_t Voice[156];
				P.getVoiceData (Voice);
				if (i < 2) P.Control (i == 0 ? A::ControlPanic : A::ControlNotesOff, 0);
				else if (i == 2) P.setMonoMode (true);
				else P.loadVoiceParameters (Voice);
				Peak (&P, 1);
				fWorst = fmaxf (fWorst, fmaxf (s_fStep, fabsf (s_Buffer[0] - fLast)));
				Peak (&P, 40);
				fRest = fmaxf (fRest, Peak (&P, 1));
			}
			char What[100];
			snprintf (What, sizeof What, "%s: no click (a step of %.4f, the note's %.4f)", Name[i], fWorst, fMost);
			Check (fWorst < 2.5f * fMost && fRest < 1e-4f, What);
		}
}

// The TG's volume: there in 5 ms, whatever the note, and in silence too (a low note took
// seconds, by a step at each zero crossing)
static void Volume (void)
{
	for (unsigned nOver : { 1u, 8u })
	{
		CToneGenerator P ({ 16, 48000, nOver });
		P.SetGain (0.1f);
		P.keydown (84, 127);			// (a high one, which had the volume soon)
		Peak (&P, 100);
		P.keyup (84);
		Peak (&P, 100);
		P.SetGain (1.0f);
		Peak (&P, 4);
		P.keydown (28, 127);
		Peak (&P, 20);
		const float fFirst = Peak (&P, 10), fFull = (Peak (&P, 400), Peak (&P, 10));
		Check (fFirst > 0.95f * fFull, "a new volume in a silence: the next note, a low one, has it");
		const float fSame = s_fStep;
		P.SetGain (0);
		Peak (&P, 2);
		const float fStep = s_fStep;
		Check (Peak (&P, 1) == 0 && fStep < 4 * fSame, "the volume to 0 under it: silent in 11 ms, no click");
	}
}

// A panic (a new performance) leaves no gain reduction of the notes before, and still does not click
static void Compressors (void)
{
	auto Make = []
	{
		CToneGenerator *p = new CToneGenerator ({ 16, 48000 });
		p->setCompressor (true);
		return p;
	};
	auto Hard = [] (CToneGenerator *p, bool bHard)
	{
		float f[TGParamCount] = { 0 };
		const float Set[2][5] = { { 0, -20, 5, 5, 200 }, { 20, -40, 20, 1, 1000 } };	// (the attack and release in ms)
		static const unsigned Param[5] = { TGParamCompressorPreGain, TGParamCompressorThreshold, TGParamCompressorRatio,
						   TGParamCompressorAttack, TGParamCompressorRelease };
		for (unsigned i = 0; i < 5; i++) f[Param[i]] = Set[bHard][i];
		p->setCompressorParameters (f);
	};
	auto Run = [] (CToneGenerator *p, unsigned n)	// (Peak, with the compressor a chunk leaves to its caller)
	{
		float fPeak = 0;
		static float s_fLast;
		s_fStep = 0;
		for (unsigned c = 0; c < n; c++)
		{
			if (p->Render (s_Buffer, 256)) p->FinishChunk (s_Buffer, 256);
			for (float f : s_Buffer)
			{
				fPeak = fmaxf (fPeak, fabsf (f));
				s_fStep = fmaxf (s_fStep, fabsf (f - s_fLast));
				s_fLast = f;
			}
		}
		return fPeak;
	};
	CToneGenerator *pAlone = Make (), *p = Make ();
	Hard (pAlone, false); Hard (p, true);
	Run (p, 1);
	p->keydown (48, 110);
	Run (p, 200);
	const float fSame = s_fStep;
	p->Control (CToneGenerator::ControlPanic, 0);
	Run (p, 1);
	Check (s_fStep < 2.5f * fSame, "a panic with a hard compressor: no click");
	Hard (p, false);
	Run (p, 8);
	pAlone->keydown (48, 110); p->keydown (48, 110);
	const float fAlone = Run (pAlone, 10), fAfter = Run (p, 10);
	Check (fabsf (fAfter / fAlone - 1) < 0.05f, "the next note is as loud as with nothing before");
	delete pAlone; delete p;
}

static void Gains (void)
{
	float fFirst[3], fLater[3];
	for (int i = 0; i < 3; i++)		// 1; 0.5 at once; 0.5 queued
	{
		CPlay P;
		if (i < 2) P.keydown (60, 100, 0, i == 0 ? 1.0f : 0.5f); else P.keydownAt (60, 100, 0, 0.5f);
		fFirst[i] = Peak (&P, 1);
		fLater[i] = Peak (&P, 40);
	}
	for (int i = 1; i < 3; i++)
	{
		Check (   fabsf (fFirst[i] - fFirst[0] / 2) < 1e-4f && fabsf (fLater[i] - fLater[0] / 2) < 1e-4f,
		       "a key's gain, from the first sample");
	}

	{		// a strum, all notes off, and one of its keys struck again and held
		CPlay P;
		P.keydown (60, 100, 2048);
		P.keyup (60, 4096);
		P.Run ();
		P.Do (CTG::ControlNotesOff, 0).On (60);
		for (int i = 0; i < 24; i++) P.Run ();
		Check (P.State (60) == 'd', "all notes off: no key up from before it ends a note struck later");
	}
	{		// a note's own gain and pitch, given as its key waits
		CPlay P;
		P.keydownAt (60, 100, 0);
		P.keydown (62, 100, 1024);
		P.SetNoteGain (60, 0.5f); P.SetNotePitch (60, 2);
		P.Run ();
		P.SetNotePitch (62, 3);
		for (int i = 0; i < 8; i++) P.Run ();
		int nNote;
		bool bDown, bHeld, bSounding;
		float fLevel, fGain, fPitch;
		bool bGood = false, bLater = false;
		for (unsigned v = 0; v < 16; v++)
		{
			P.GetVoiceInfo (v, nNote, bDown, bHeld, bSounding, fLevel, fGain, fPitch);
			if (nNote == 60) bGood = fGain == 0.5f && fabsf (fPitch - 2) < 1e-3f;
			if (nNote == 62) bLater = fGain == 1 && fabsf (fPitch - 3) < 1e-3f;
		}
		Check (bGood, "a note's own gain and pitch, given as its key waits for the chunk");
		Check (bLater, "... and as it is due later");
	}

	// (the same gain for both keys: the steps the sound has itself)
	CPlay P (true), Q (true);
	P.keydown (40, 100, 0, 1.0f); Q.keydown (40, 100, 0, 1.0f);
	const float fBefore = Peak (&P, 100); Peak (&Q, 100);
	P.keydown (41, 100, 0, 0.1f); Q.keydown (41, 100, 0, 1.0f);
	Peak (&P, 4); const float fDown = s_fStep;
	Peak (&Q, 4); const float fSame = s_fStep;
	const float fSoft = Peak (&P, 40); Peak (&Q, 40);
	P.keyup (41); Q.keyup (41);
	Peak (&P, 4); const float fUp = s_fStep;
	Peak (&Q, 4); const float fSameUp = s_fStep;
	Check (fSoft < 0.2f * fBefore, "mono: the key that takes over is at its own gain");
	Check (fDown < 1.5f * fSame && fUp < 1.5f * fSameUp, "mono: and it gets there with no click");
	Check (Peak (&P, 40) > 0.5f * fBefore, "mono: back at the first key's");
}

int main (void)
{
	Pedals ();
	Ends ();
	Volume ();
	Compressors ();
	Gains ();
	Check (Flood (10, [] (CToneGenerator *p) { p->keyup (72); p->keyup (74); }) == 0,
	       "key ups after a few controls");
	Check (Flood (2000, [] (CToneGenerator *p) { p->keyup (72); p->keyup (74); }) == 0,
	       "key ups after the queue filled with controls");
	Check (Flood (2000, [] (CToneGenerator *p) { p->Control (CToneGenerator::ControlNotesOff, 0); }) == 0,
	       "notes off after the queue filled with controls");
	Check (Flood (2000, [] (CToneGenerator *p) { p->Control (CToneGenerator::ControlPanic, 0); }) == 0,
	       "panic after the queue filled with controls");

	// the sustain pedal let go after the flood: the notes it held end
	unsigned nLive;
	{
		CToneGenerator *p = new CToneGenerator ({ 16, 48000 });
		p->Render (s_Buffer, 256);
		p->Control (CToneGenerator::ControlSustain, 127);
		p->Render (s_Buffer, 256);
		p->keydownAt (72, 100, 0);
		p->keydownAt (74, 100, 0);
		p->Render (s_Buffer, 256);
		p->keydownAt (76, 100, 0);
		for (unsigned i = 0; i < 2000; i++) p->Control (CToneGenerator::ControlModWheel, (uint8_t) (i % 128));
		p->keyup (72);
		p->keyup (74);
		p->keyup (76);
		p->Control (CToneGenerator::ControlSustain, 0);
		for (int i = 0; i < 8; i++) p->Render (s_Buffer, 256);
		nLive = 0;
		for (unsigned v = 0; v < 16; v++)
		{
			int nNote;
			bool bDown, bSustained, bSounding;
			float fLevel, fGain, fPitch;
			if (   p->GetVoiceInfo (v, nNote, bDown, bSustained, bSounding, fLevel, fGain, fPitch)
			    && nNote >= 0 && (bDown || bSustained))
			{
				nLive++;
			}
		}
		delete p;
	}
	Check (nLive == 0, "the sustain let go after the queue filled with controls");

	{
		const unsigned Times = 2000000;
		CSerial *p = new CSerial;
		uint32_t nBefore = p->Get ();
		std::thread Curve ([p] { for (unsigned i = 0; i < Times; i++) p->setOpAmountOffset (0, i % 99); });
		for (unsigned i = 0; i < Times; i++) { const int8_t s[] = { 0, (int8_t) (i % 64), 1 }; p->setOpTables (1, s, 3); }
		Curve.join ();
		uint32_t nCounted = p->Get () - nBefore;
		printf ("(%u changes, %u counted)\n", 2 * Times, nCounted);
		Check (nCounted == 2 * Times, "an amount offset and a second table set on two cores: every change counted");
		delete p;
	}

	printf (s_nFailed == 0 ? "all ok\n" : "%d FAILED\n", s_nFailed);
	return s_nFailed == 0 ? 0 : 1;
}
