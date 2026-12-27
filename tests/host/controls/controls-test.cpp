// Host test of the pitch bend's steps and portamento's modes (Synth_Dexed
// with MiniDexed's patches: synth-dexed-controls.diff). INIT VOICE (one
// sine carrier), its pitch measured from the zero crossings:
//
//   bend steps   with a step, the bend goes in steps of that many
//                semitones up to the range (range 12, step 1: the octave
//                in 12; it was always an octave, in 12 / step pieces);
//                a 7-bit wheel's top (8064) reaches the top step; the
//                steps are exact semitones; smooth (step 0) as before
//   portamento   mono, fingered: a glide only from a key still held;
//                full time: always; poly: always; the switch (CC 65) off:
//                none; the mode no longer turns it off (it did: the time
//                was kept, but no glide)
//   in mono      (synth-dexed-held.diff) a glide starts from the pitch heard:
//                back to a key still held when the one above it is let go
//                (it jumped), and on from where a glide was cut short (it
//                started from that key's own pitch)
//
// Run by controls-test.sh. Exit status 0 if all hold.

#include "dexed.h"
#include <math.h>
#include <stdio.h>

static const unsigned Rate = 48000;
static const unsigned Chunk = 256;
static int s_nFailed = 0;

static void Check (bool bOK, const char *pWhat)
{
	printf ("%s: %s\n", bOK ? "ok" : "FAILED", pWhat);
	if (!bOK) s_nFailed++;
}

// Dexed, its float output public (as render.cpp's)
class CDexed : public Dexed
{
public:
	CDexed (uint8_t nNotes, uint32_t nRate) : Dexed (nNotes, nRate) {}
	using Dexed::getSamples;
};

static CDexed *New (void)
{
	CDexed *p = new CDexed (8, Rate);
	p->setEngineType (MSFA);
	p->activate ();
	p->loadInitVoice ();
	return p;
}

static float s_Buffer[Rate];

// Renders ms of it into s_Buffer; returns the samples
static unsigned Render (CDexed *p, unsigned ms)
{
	unsigned n = (Rate * ms / 1000 + Chunk - 1) / Chunk * Chunk;
	for (unsigned i = 0; i < n; i += Chunk) p->getSamples (s_Buffer + i, Chunk);
	return n;
}

// The frequency of s_Buffer[from..to) (Hz), from its rising zero crossings
static double Frequency (unsigned from, unsigned to)
{
	double first = -1, last = -1;
	unsigned n = 0;
	for (unsigned i = from + 1; i < to; i++)
	{
		if (s_Buffer[i - 1] < 0 && s_Buffer[i] >= 0)
		{
			double t = i - 1 + s_Buffer[i - 1] / (s_Buffer[i - 1] - s_Buffer[i]);
			if (first < 0) first = t; else n++;
			last = t;
		}
	}
	return n ? n * (double) Rate / (last - first) : 0;
}

// Note 69's pitch unbent (Hz): the semitones below are from it
static double s_fNote = 440;

// Semitones from note 69 unbent of a note held under a bend
static double Bent (unsigned nRange, unsigned nStep, int nBend)
{
	CDexed *p = New ();
	p->setPitchbendRange (nRange);
	p->setPitchbendStep (nStep);
	p->setPitchbend ((int16_t) nBend);
	p->keydown (69, 100);
	unsigned n = Render (p, 200);
	double f = Frequency (n / 2, n);
	delete p;
	return 12 * log2 (f / s_fNote);
}

static void Bend (unsigned nRange, unsigned nStep, int nBend, double fWant, const char *pWhat)
{
	double f = Bent (nRange, nStep, nBend);
	char Line[200];
	snprintf (Line, sizeof Line, "%s (range %u, step %u, bend %d: %.3f semitones, want %g)",
		  pWhat, nRange, nStep, nBend, f, fWant);
	Check (fabs (f - fWant) < 0.02, Line);
}

// The pitch (semitones from note 69) 10-30 ms after note 69 went down, after
// note 57: held (legato) or let go first
static double Glide (bool bMono, unsigned nMode, bool bLegato, unsigned nTime, bool bSwitch = true)
{
	CDexed *p = New ();
	p->setMonoMode (bMono);
	p->setPortamentoTime (nTime);
	p->setPortamentoMode (nMode);
	p->setPortamentoSwitch (bSwitch);
	p->keydown (57, 100);
	Render (p, 100);
	if (!bLegato)
	{
		p->keyup (57);
		Render (p, 50);
	}
	p->keydown (69, 100);
	Render (p, 30);
	double f = Frequency (Rate * 10 / 1000, Rate * 30 / 1000);
	delete p;
	return 12 * log2 (f / s_fNote);
}

static void Porta (bool bMono, unsigned nMode, bool bLegato, bool bGlides, const char *pWhat,
		   unsigned nTime = 60, bool bSwitch = true)
{
	double f = Glide (bMono, nMode, bLegato, nTime, bSwitch);
	char Line[200];
	snprintf (Line, sizeof Line, "%s (%.2f semitones from the new note at 10-30 ms)", pWhat, f);
	Check (bGlides ? f < -1 : fabs (f) < 0.05, Line);
}

// The pitch (semitones from note 69) every 50 ms after what fnLast does, in mono
template <class TFirst, class TLast>
static void Track (unsigned nTime, TFirst fnFirst, TLast fnLast, double (&rAt)[8])
{
	CDexed *p = New ();
	p->setMonoMode (true);
	p->setPortamentoTime (nTime);
	fnFirst (p);
	fnLast (p);
	for (double &r : rAt)
	{
		unsigned n = Render (p, 50);
		r = 12 * log2 (Frequency (0, n) / s_fNote);
	}
	delete p;
}

static void MonoGlides (void)
{
	double At[8];
	char Line[200];
	auto Say = [&] (const char *pWhat)
	{
		snprintf (Line, sizeof Line, "%s: %.1f %.1f %.1f ... %.1f", pWhat, At[0], At[1], At[2], At[7]);
		return Line;
	};
	auto Hold = [] (CDexed *p) { p->keydown (57, 100); Render (p, 200); p->keydown (69, 100); };
	Track (50, [&] (CDexed *p) { Hold (p); Render (p, 900); }, [] (CDexed *p) { p->keyup (69); }, At);
	Check (At[0] < -0.5 && At[0] > -3 && At[1] < At[0] - 1 && At[2] < At[1] - 1 && fabs (At[7] + 12) < 0.02,
	       Say ("mono: the upper key let go: down to the one held, as it came up"));
	Track (0, [&] (CDexed *p) { Hold (p); Render (p, 900); }, [] (CDexed *p) { p->keyup (69); }, At);
	Check (fabs (At[0] + 12) < 0.02, Say ("... at once with no portamento"));
	Track (70, [&] (CDexed *p) { Hold (p); Render (p, 100); }, [] (CDexed *p) { p->keydown (81, 100); }, At);
	Check (At[0] < -8 && At[1] > At[0] && At[2] > At[1] && At[7] < 12, Say ("mono: a glide cut short: on from where it was"));
	Track (70, [&] (CDexed *p) { p->setPortamentoMode (1); Hold (p); Render (p, 100); p->keyup (57); p->keyup (69); },
	       [] (CDexed *p) { p->keydown (81, 100); }, At);
	Check (At[0] < -8 && At[1] > At[0], Say ("... with every key up, full time: the same"));
	Track (70, [&] (CDexed *p) { Hold (p); Render (p, 100); p->setPortamentoSwitch (false); },
	       [] (CDexed *p) { p->keyup (69); }, At);
	Check (fabs (At[0] + 12) < 0.02, Say ("mono: portamento switched off, the key let go: at once"));
}

int main (void)
{
	s_fNote = 440 * pow (2, Bent (12, 0, 0) / 12);
	printf ("(note 69: %.2f Hz)\n", s_fNote);
	Bend (12, 0, 0, 0, "no bend");
	Bend (2, 0, 8191, 2, "smooth: the range at the top");
	Bend (2, 0, -8192, -2, "smooth: and at the bottom");
	Bend (12, 1, 8191, 12, "steps: the octave at the top");
	Bend (12, 1, 8064, 12, "steps: a 7-bit wheel's top too");
	Bend (12, 1, -8192, -12, "steps: the octave down");
	Bend (12, 1, -8064, -12, "steps: a 7-bit wheel's bottom too");
	Bend (12, 1, 4096, 6, "steps: half way, 6 of 12");
	Bend (12, 1, 400, 0, "steps: near the middle, none");
	Bend (12, 1, 700, 1, "steps: past a 13th of the way, the first");
	Bend (7, 2, 8191, 6, "steps: of 2 up to 7, so 6 at the top");
	Bend (12, 5, 8191, 10, "steps: of 5 up to 12, so 10");
	Bend (12, 7, 8191, 7, "steps: of 7 up to 12, so 7 (it gave 12)");
	Bend (3, 1, 8191, 3, "steps: the range kept to (it gave 12)");
	Bend (2, 3, 8191, 0, "steps: a step past the range, no bend");

	Porta (true, 0, true, true, "mono fingered, legato: glides");
	Porta (true, 0, false, false, "mono fingered, not legato: no glide");
	Porta (true, 1, true, true, "mono full time, legato: glides");
	Porta (true, 1, false, true, "mono full time, not legato: glides");
	Porta (false, 0, false, true, "poly, fingered: glides");
	Porta (true, 1, true, false, "time 0: no glide", 0);
	Porta (true, 1, true, false, "the switch off: no glide", 60, false);

	MonoGlides ();

	{
		CDexed *p = New ();
		p->setPortamentoTime (60);
		p->setPortamentoMode (0);
		Check (p->getPortamentoTime () == 60 && p->getPortamentoMode () == 0,
		       "fingered keeps the time");
		p->setPortamentoMode (1);
		Check (p->getPortamentoMode () == 1, "full time reads back");
		delete p;
	}

	printf ("%s\n", s_nFailed ? "FAILED" : "all ok");
	return s_nFailed ? 1 : 0;
}
