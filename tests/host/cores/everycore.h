// Every core on audio/tgnotes.h, for the cores' own tests:
//	GivenUp (Make, bSmooth, Check)	what is heard when notes are given up (fewer voices, a
//					panic) and when a note takes another's place
//	Obeys (Make, Check)		the pitch, and what moves it: what core.lua's uses says
// Make () gives a new TG, whose notes hold their level and end soon; bSmooth: its sound has no steps
// of its own, so a click shows in the difference from one sample to the next.
#ifndef _everycore_h
#define _everycore_h
#include "tgparam.h"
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

template <class TMake, class TCheck> void Obeys (TMake Make, TCheck Check)
{
	typedef CToneGenerator G;
	static const unsigned Chunk = 64;
	static const int Defaults[] = {
#define DEFAULT(id, name, min, max, def, setting) def,
		TG_PARAMETERS (DEFAULT)
#undef DEFAULT
	};
	// what is heard after a while, by its autocorrelation: as a key's number
	auto Pitch = [] (G *p, unsigned nWait)
	{
		std::vector<float> X;
		float B[2 * Chunk];
		for (unsigned n = 0; n < nWait + 12000; n += Chunk)
		{
			if (p->Render (B, Chunk)) p->FinishChunk (B, Chunk);
			if (n >= nWait) X.insert (X.end (), B, B + Chunk);
		}
		const unsigned nWindow = 8000, nLags = 800;		// (down to 60 Hz)
		std::vector<double> R (nLags);
		double fAll = 0;
		for (unsigned l = 0; l < nLags; l++)
		{
			double s = 0, e = 0;
			for (unsigned i = 0; i < nWindow; i++) s += X[i] * X[i + l], e += X[i + l] * X[i + l];
			if (l == 0) fAll = s;
			R[l] = s / (sqrt (fAll * e) + 1e-20);
		}
		unsigned l = 1;
		while (l < nLags - 2 && R[l] > 0) l++;
		double fMost = 0;
		for (unsigned k = l; k < nLags - 1; k++) fMost = fmax (fMost, R[k]);
		for (; l < nLags - 2; l++) if (R[l] > 0.93 * fMost && R[l] >= R[l - 1] && R[l] >= R[l + 1]) break;
		const double d = 0.5 * (R[l - 1] - R[l + 1]) / (R[l - 1] - 2 * R[l] + R[l + 1]);
		return 69 + 12 * log2 (48000 / (l + d) / 440);
	};
	auto Set = [] (G *p, unsigned n, float f)
	{
		float Values[TGParamCount];
		for (unsigned i = 0; i < TGParamCount; i++) Values[i] = Defaults[i];
		Values[n] = f;
		p->ApplyParam (n, Values);
	};
	auto Do = [&] (const char *pWhat, float fWant, auto F)
	{
		G *p = Make ();
		float Values[TGParamCount];
		for (unsigned i = 0; i < TGParamCount; i++) Values[i] = Defaults[i];
		for (unsigned i = 0; i < TGParamCount; i++) p->ApplyParam (i, Values);
		F (p);
		const float f = Pitch (p, 12000);
		Check (fabsf (f - fWant) < 0.06f, pWhat, f);
		delete p;
	};
	static int32_t Tuning[128];		// (each E 13.7 cents low)
	for (int i = 0; i < 128; i++) Tuning[i] = (int32_t) ((log2 (440.) + (i - 69) / 12. - (i % 12 == 4 ? 0.137 / 12 : 0)) * (1 << 24));
	Do ("a key's pitch", 64, [&] (G *p) { p->keydown (64, 100); });
	Do ("a tuning", 63.863f, [&] (G *p) { p->SetTuning (Tuning); p->keydown (64, 100); });
	Do ("one that comes as the note sounds", 63.863f, [&] (G *p) { p->keydown (64, 100); Pitch (p, 0); p->SetTuning (Tuning); });
	Do ("the bend", 66, [&] (G *p) { p->keydown (64, 100); Set (p, TGParamPitchBend, 8191); });
	Do ("detune", 64.5f, [&] (G *p) { Set (p, TGParamDetune, 50); p->keydown (64, 100); });
	Do ("a note's own pitch", 60.5f, [&] (G *p) { p->keydown (64, 100); p->SetNotePitch (64, -3.5f); });
	Do ("a glide's end", 64, [&] (G *p) { Set (p, TGParamPortaTime, 30); p->keydown (52, 100); Pitch (p, 0); p->keydown (64, 100); p->keyup (52); Pitch (p, 48000); });
	Do ("a very slow glide, a third of a second on", 53.85f, [&] (G *p) { Set (p, TGParamPortaTime, 99); p->keydown (52, 100); Pitch (p, 0); p->keyup (52); p->Control (G::ControlPanic, 0); p->keydown (64, 100); });
}
#endif
