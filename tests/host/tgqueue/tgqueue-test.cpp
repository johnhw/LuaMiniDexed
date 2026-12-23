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
	unsigned nDown;
	p->GetVoiceCount (nDown);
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

int main (void)
{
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
