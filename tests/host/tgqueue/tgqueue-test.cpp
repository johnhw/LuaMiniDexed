// Host test of a TG's event queue (src/audio/dexedadapter.h): what ends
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

// And the pedals and what ends notes (synth-dexed-pedals.diff): no key, pedal
// or note is left held by them, and none is cut while something holds it.

#include "dexedadapter.h"
#include <stdio.h>
#include <thread>

static int s_nFailed = 0;

static void Check (bool bOK, const char *pWhat)
{
	printf ("%s: %s\n", bOK ? "ok" : "FAILED", pWhat);
	if (!bOK) s_nFailed++;
}

static float s_Buffer[256];

class CSerial : public CDexedAdapter
{
public:
	CSerial (void) : CDexedAdapter (1, 48000) {}
	uint32_t Get (void) const { return op_ext_serial; }
};

static unsigned Down (CDexedAdapter *p)
{
	unsigned nDown, nPedals;
	p->GetVoiceCount (nDown, nPedals);
	return nDown;
}

// A flood of nFlood controls behind two keys sent together, then fnEnd
template <class TEnd>
static unsigned Flood (unsigned nFlood, TEnd fnEnd)
{
	CDexedAdapter *p = new CDexedAdapter (16, 48000);
	p->getSamples (s_Buffer, 256, false);
	p->keydownAt (72, 100, 0);
	p->keydownAt (74, 100, 0);
	p->getSamples (s_Buffer, 256, false);		// they play
	p->keydownAt (76, 100, 0);		// (the next note's: what follows waits)
	for (unsigned i = 0; i < nFlood; i++)
	{
		p->Control (CDexedAdapter::ControlModWheel, (uint8_t) (i % 128));
		p->Control (CDexedAdapter::ControlRefresh, 0);
	}
	fnEnd (p);
	p->keyup (76);
	for (int i = 0; i < 8; i++) p->getSamples (s_Buffer, 256, false);
	unsigned nDown = Down (p);
	delete p;
	return nDown;
}

// A TG for a script of keys and controls, each in a chunk of its own
class CPlay : public CDexedAdapter
{
public:
	CPlay (bool bMono = false) : CDexedAdapter (16, 48000) { setMonoMode (bMono); Run (); }
	void Run (void)			{ getSamples (s_Buffer, 256, false); }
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
	unsigned Pedals (void)	{ unsigned d, p; GetVoiceCount (d, p); return p; }
};

static void Pedals (void)
{
	typedef CDexedAdapter A;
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

int main (void)
{
	Pedals ();
	Check (Flood (10, [] (CDexedAdapter *p) { p->keyup (72); p->keyup (74); }) == 0,
	       "key ups after a few controls");
	Check (Flood (2000, [] (CDexedAdapter *p) { p->keyup (72); p->keyup (74); }) == 0,
	       "key ups after the queue filled with controls");
	Check (Flood (2000, [] (CDexedAdapter *p) { p->Control (CDexedAdapter::ControlNotesOff, 0); }) == 0,
	       "notes off after the queue filled with controls");
	Check (Flood (2000, [] (CDexedAdapter *p) { p->Control (CDexedAdapter::ControlPanic, 0); }) == 0,
	       "panic after the queue filled with controls");

	// the sustain pedal let go after the flood: the notes it held end
	unsigned nLive;
	{
		CDexedAdapter *p = new CDexedAdapter (16, 48000);
		p->getSamples (s_Buffer, 256, false);
		p->Control (CDexedAdapter::ControlSustain, 127);
		p->getSamples (s_Buffer, 256, false);
		p->keydownAt (72, 100, 0);
		p->keydownAt (74, 100, 0);
		p->getSamples (s_Buffer, 256, false);
		p->keydownAt (76, 100, 0);
		for (unsigned i = 0; i < 2000; i++) p->Control (CDexedAdapter::ControlModWheel, (uint8_t) (i % 128));
		p->keyup (72);
		p->keyup (74);
		p->keyup (76);
		p->Control (CDexedAdapter::ControlSustain, 0);
		for (int i = 0; i < 8; i++) p->getSamples (s_Buffer, 256, false);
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
		for (unsigned i = 0; i < Times; i++) p->setOpTable2 (1, i % 64);
		Curve.join ();
		uint32_t nCounted = p->Get () - nBefore;
		printf ("(%u changes, %u counted)\n", 2 * Times, nCounted);
		Check (nCounted == 2 * Times, "an amount offset and a second table set on two cores: every change counted");
		delete p;
	}

	printf (s_nFailed == 0 ? "all ok\n" : "%d FAILED\n", s_nFailed);
	return s_nFailed == 0 ? 0 : 1;
}
