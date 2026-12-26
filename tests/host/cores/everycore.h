// Every core on audio/tgnotes.h: what is heard when notes are given up (fewer voices, a panic) and
// when a note takes another's place. For the cores' own tests:
//	GivenUp (Make, bSmooth, Check)
// Make () gives a new TG, whose notes hold their level and end soon; bSmooth: its sound has no steps
// of its own, so a click shows in the difference from one sample to the next.
#ifndef _givenup_h
#define _givenup_h
#include <math.h>
#include <vector>

template <class TMake, class TCheck> void GivenUp (TMake Make, bool bSmooth, TCheck Check)
{
	typedef CToneGenerator G;
	static const unsigned Chunk = 64;
	std::vector<float> Sound;
	auto Play = [&] (G *p, unsigned nChunks)
	{
		Sound.clear ();
		for (unsigned n = 0; n < nChunks; n++)
		{
			float B[2 * Chunk];
			if (p->Render (B, Chunk)) p->FinishChunk (B, Chunk);
			Sound.insert (Sound.end (), B, B + Chunk);
		}
	};
	auto Peak = [&] (size_t nFrom, size_t nTo) { float f = 0; for (size_t i = nFrom; i < nTo; i++) f = fmaxf (f, fabsf (Sound[i])); return f; };
	auto Step = [&] { float f = 0; for (size_t i = 1; i < Sound.size (); i++) f = fmaxf (f, fabsf (Sound[i] - Sound[i - 1])); return f; };
	auto Notes = [] (G *p, unsigned &rDown) { unsigned nPedals; return p->GetVoiceCount (rDown, nPedals); };
	unsigned nDown;

	// a note held after any number of others, and the most notes a quarter fewer: it plays on
	unsigned nLost = 0;
	for (unsigned nBefore = 0; nBefore < G::MaxVoices && G::MaxVoices > 1; nBefore++)
	{
		G *p = Make ();
		for (unsigned k = 0; k < nBefore; k++)
		{
			p->keydown (60, 100); Play (p, 4); p->keyup (60);
			for (unsigned w = 0; w < 100 && Notes (p, nDown) > 0; w++) Play (p, 20);
		}
		p->keydown (48, 100);
		Play (p, 40);
		p->SetVoices (G::MaxVoices * 3 / 4);
		Play (p, 4);
		if (Notes (p, nDown) != 1 || nDown != 1) nLost++;
		delete p;
	}
	Check (nLost == 0, "fewer voices: a note that has room plays on", nLost);

	// which are given up: those let go, those a pedal holds, then those whose key is down
	if (G::MaxVoices >= 3)
	{
		G *p = Make ();
		p->keydown (50, 100); Play (p, 20);
		p->Control (G::ControlSustain, 1);
		p->keydown (52, 100); Play (p, 20); p->keyup (52);
		p->keydown (54, 100); Play (p, 20);
		p->SetVoices (2); Play (p, 2);
		uint8_t State[128] = { 0 };
		p->GetNotes (State, 0);
		Check (State[50] == 3 && State[52] == 0 && State[54] == 3, "the note a pedal holds goes first", State[52]);
		int nKey; bool b; float f;
		Check (   p->GetVoiceInfo (0, nKey, b, b, b, f, f, f) && nKey >= 50 && p->GetVoiceInfo (1, nKey, b, b, b, f, f, f) && nKey >= 50
		       && !p->GetVoiceInfo (2, nKey, b, b, b, f, f, f), "asked of one by one: those that sound", nKey);
		p->keydown (60, 100); Play (p, 2);
		Check (Notes (p, nDown) == 2, "and no more than that from then on", Notes (p, nDown));
		delete p;
	}

	float fPlain = 0, fPanic = 0, fSteal = 0, fEnd = 0, fPeak = 0;
	bool bSilent = true;
	for (unsigned t = 0; t < 40; t++)		// (anywhere in its cycle)
	{
		G *p = Make ();
		p->SetVoices (1);
		p->keydown (43, 127); Play (p, 150 + t);
		Play (p, 20); fPlain = fmaxf (fPlain, Step ()); fPeak = fmaxf (fPeak, Peak (0, Sound.size ()));
		p->keydown (43, 40); Play (p, 2); fSteal = fmaxf (fSteal, Step ());
		Play (p, 150);
		p->Control (G::ControlPanic, 0); Play (p, 12);
		fPanic = fmaxf (fPanic, Step ());
		size_t n = Sound.size (); while (n > 8 && Sound[n - 1] == 0) n--;
		fEnd = fmaxf (fEnd, Peak (n - 8, n));
		bSilent = bSilent && Notes (p, nDown) == 0 && Peak (Sound.size () - Chunk, Sound.size ()) < 1e-4f;
		delete p;
	}
	Check (bSilent, "a panic: silent, a few ms on", 0);
	Check (fEnd < 0.3f * fPeak, "it goes down to nothing, and is not cut", fEnd / fPeak);
	if (bSmooth) Check (fPanic < 1.5f * fPlain, "no click in it", fPanic / fPlain);
	if (bSmooth) Check (fSteal < 2 * fPlain, "nor where a note takes another's place", fSteal / fPlain);

	// a note struck in place of one given up starts as any other
	G *p = Make ();
	p->keydown (48, 100); Play (p, 100);
	p->Control (G::ControlPanic, 0); Play (p, 100);
	p->keydown (48, 100); Play (p, 12);
	const float fAgain = Peak (0, 64);
	delete p;
	p = Make ();
	p->keydown (48, 100); Play (p, 12);
	Check (fabsf (fAgain - Peak (0, 64)) < 0.05f * fPeak, "a note after a panic starts from silence", fAgain);
	delete p;

	// every TG is known, however many there are
	std::vector<G *> TGs;
	for (unsigned n = 0; n < 70; n++) TGs.push_back (Make ());
	unsigned nKnown = 0;
	G::ForEach ([&] (G &rTG) { for (G *pTG : TGs) nKnown += pTG == &rTG; });
	Check (nKnown == 70, "every TG is known", nKnown);
	for (G *pTG : TGs) delete pTG;
}
#endif
