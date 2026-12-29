// Every core on audio/tgnotes.h, for the cores' own tests:
//	GivenUp (Make, bSmooth, Check)	what is heard when notes are given up (fewer voices, a
//					panic) and when a note takes another's place
//	Obeys (Make, Check)		the pitch, and what moves it; the overdrive: what the description's uses says
//	Keys (Make, Check)		the keys, the pedals, mono, each note's own gain, pitch and
//					pressure, the wheel, foot, breath and pressure
// Make () gives a new TG, whose notes hold their level and end soon; bSmooth: its sound has no steps
// of its own, so a click shows in the difference from one sample to the next.
#ifndef _everycore_h
#define _everycore_h
#include "tgparam.h"
#include <math.h>
#include <vector>

// The playing parameters of a TG, at their defaults to begin with
struct TPlaying
{
	float f[TGParamCount] = {
#define DEFAULT(id, name, min, max, def, setting) def,
		TG_PARAMETERS (DEFAULT)
#undef DEFAULT
	};
	TPlaying (void)						{ f[TGParamCompressor] = 0; }	// (as Lua has it for these)
	void Apply (CToneGenerator *p) const			{ for (unsigned i = 0; i < TGParamCount; i++) p->ApplyParam (i, f); }
	void Set (CToneGenerator *p, unsigned n, float fValue)	{ f[n] = fValue; p->ApplyParam (n, f); }
};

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

	{
		G *p = Make ();
		p->keydown (48, 100); Play (p, 20);
		p->ClearSound (); Play (p, 4);
		Check (Notes (p, nDown) == 0 && Peak (0, Sound.size ()) == 0, "cleared: silent at once, no note is left", Peak (0, Sound.size ()));
		p->keydown (48, 100); Play (p, 20);
		Check (Notes (p, nDown) == 1 && Peak (0, Sound.size ()) > 0.01f, "and the next one plays", Peak (0, Sound.size ()));
		delete p;
	}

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
	TPlaying Now;
	auto Set = [&] (G *p, unsigned n, float f) { Now.Set (p, n, f); };
	auto Do = [&] (const char *pWhat, float fWant, auto F)
	{
		G *p = Make ();
		Now = TPlaying ();
		Now.Apply (p);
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
	auto Steps = [&] (float fRange, float fStep, float fBend) { return [=, &Set] (G *p)
	{
		Set (p, TGParamPitchBendRange, fRange); Set (p, TGParamPitchBendStep, fStep); p->keydown (60, 100); Set (p, TGParamPitchBend, fBend);
	}; };
	Do ("the bend in steps", 67, Steps (12, 7, 8191));
	Do ("its top step", 72, Steps (12, 1, 8191));
	Do ("the same, from a wheel of 7 bits", 72, Steps (12, 1, 8064));
	Do ("and the lowest", 48, Steps (12, 1, -8064));
	Do ("half way", 66, Steps (12, 1, 4096));
	Do ("one step, as wide as the range", 62, Steps (2, 2, 8191));
	auto Glide = [&] (unsigned nParam, float f, bool bMono, uint8_t uchTo) { return [=, &Set, &Pitch] (G *p)
	{
		Set (p, TGParamPortaTime, 99); Set (p, TGParamMono, bMono); Set (p, nParam, f);
		p->keydown (52, 100); Pitch (p, 0); p->keyup (52); p->Control (G::ControlPanic, 0); p->keydown (uchTo, 100);
	}; };
	Do ("a glide in semitones (glissando)", 53, Glide (TGParamPortaGliss, 1, false, 57));
	Do ("the portamento switch off: none", 64, Glide (TGParamPortaSwitch, 0, false, 64));
	Do ("mono: none between notes apart", 64, Glide (TGParamPortaMode, 0, true, 64));
	Do ("mono, always: one", 53.85f, Glide (TGParamPortaMode, 1, true, 64));

	// the overdrive: at 0 the sound untouched; else heard on every side, before the volume; off again, and silent after the notes
	auto Driven = [&] (float fDrive, float fGain, unsigned nThen)
	{
		G *p = Make ();
		Now = TPlaying ();
		Now.Apply (p);
		p->SetGain (fGain);
		std::vector<float> X;
		float B[2 * Chunk];
		auto Play = [&] (unsigned n) { for (X.clear (); n > 0; n--) { p->Render (B, Chunk); X.insert (X.end (), B, B + G::Channels * Chunk); } };
		if (fDrive != 0) Set (p, TGParamOverdrive, fDrive);
		p->keydown (60, 110); p->keydown (64, 110);
		Play (100);
		if (nThen == 0) Play (200);
		else if (nThen == 1) { Set (p, TGParamOverdrive, 0); Play (200); }
		else
		{
			p->keyup (60); p->keyup (64);
			unsigned nDown, nPedals;
			for (unsigned n = 0; n < 4000 && p->GetVoiceCount (nDown, nPedals) != 0; n++) Play (1);
			Play (750); Play (10);
		}
		delete p;
		return X;
	};
	auto Apart = [] (const std::vector<float> &a, const std::vector<float> &b, unsigned nSide, float fTimes, size_t nFrom)
	{
		double d = 0, e = 1e-20;
		for (size_t i = nFrom; i < a.size (); i++)
			if (i / Chunk % G::Channels == nSide) d += (a[i] * fTimes - b[i]) * (a[i] * fTimes - b[i]), e += b[i] * b[i];
		return sqrt (d / e);
	};
	const auto Plain = Driven (0, 1, 0), Hard = Driven (30, 1, 0), Soft = Driven (30, 0.25f, 0), Off = Driven (30, 1, 1), End = Driven (30, 1, 2);
	for (unsigned c = 0; c < G::Channels; c++)
	{
		Check (Apart (Plain, Hard, c, 1, 0) > 0.1, "the overdrive is heard", c);
		Check (Apart (Hard, Soft, c, 0.25f, 0) < 1e-4, "it comes before the volume", Apart (Hard, Soft, c, 0.25f, 0));
		Check (Apart (Off, Plain, c, 1, 10 * G::Channels * Chunk) == 0, "off again, the sound is untouched", Apart (Off, Plain, c, 1, 10 * G::Channels * Chunk));
	}
	float fLast = 0;
	for (float f : End) fLast = fmaxf (fLast, fabsf (f));
	Check (fLast < 1e-5f, "and it is silent after the notes", fLast);

	// the filter and the compressor: heard on every side, in a core that has them, and off again the sound is untouched
	auto Toned = [&] (unsigned nParam, float fOn, float fOff)
	{
		G *p = Make ();
		Now = TPlaying ();
		Now.Apply (p);
		Set (p, TGParamCompressorThreshold, -60); Set (p, TGParamCompressorPreGain, 24);
		Set (p, nParam, fOn);
		p->keydown (60, 110); p->keydown (64, 110);
		std::vector<float> X;
		float B[2 * Chunk];
		for (unsigned n = 0; n < 300; n++)
		{
			if (n == 100) Set (p, nParam, fOff);
			p->Render (B, Chunk); X.insert (X.end (), B, B + G::Channels * Chunk);
		}
		delete p;
		return X;
	};
	for (unsigned c = 0; c < G::Channels; c++) for (bool bFilter : { true, false })
	{
		const unsigned nParam = bFilter ? TGParamCutoff : TGParamCompressor;
		const float fOff = bFilter ? 99 : 0;
		const auto Bare = Toned (nParam, fOff, fOff), Tone = Toned (nParam, 1 - fOff / 99, fOff);
		Check ((Apart (Tone, Bare, c, 1, 0) > 0.1) == G::HasTone, bFilter ? "the filter is heard" : "the compressor is heard", Apart (Tone, Bare, c, 1, 0));
		Check (Apart (Tone, Bare, c, 1, 110 * G::Channels * Chunk) == 0, "and off again, the sound is untouched", Apart (Tone, Bare, c, 1, 110 * G::Channels * Chunk));
	}

	// the wheel's vibrato (of a half semitone by the voice's LFO 1, or one of the host's), by its switch
	auto Wheel = [&] (uint8_t uchWheel, float fSwitch)
	{
		G *p = Make ();
		Now = TPlaying ();
		Now.Apply (p);
		Set (p, TGParamMWPitch, fSwitch);
		static const struct { const char *pName; float f; } LFO[] =		// (the host's; or the DX7's: dx7notes.h)
			{ { "lfo1.rate", 5 }, { "lfo1.start", 1 }, { "lfo1.speed", 30 }, { "lfo1.pitch_mod_sens", 1 } };
		for (unsigned n = 0; n < G::VoiceParams; n++) for (const auto &r : LFO) if (!strcmp (G::GetParamName (n), r.pName)) p->SetVoiceParam (n, r.f);
		p->Control (G::ControlModWheel, uchWheel);
		p->keydown (72, 110);
		std::vector<float> X;
		float B[2 * Chunk];
		for (unsigned n = 0; n < 300; n++) { p->Render (B, Chunk); X.insert (X.end (), B, B + G::Channels * Chunk); }
		delete p;
		return X;
	};
	const auto Still = Wheel (0, 1), Moved = Wheel (127, 1), Not = Wheel (127, 0);
	Check (Apart (Still, Moved, 0, 1, 0) > 0.1, "the wheel's vibrato", Apart (Still, Moved, 0, 1, 0));
	Check (Apart (Still, Not, 0, 1, 0) == 0, "and none with its switch off", Apart (Still, Not, 0, 1, 0));

	// a key's own pressure, where a route takes it (audio/notemod.h): to the fine tuning
	if (G::VoiceParams == G::OwnParams) return;
	auto Press = [&] (G *p)
	{
		auto Param = [&] (const char *pName, float f)
		{
			for (unsigned n = 0; n < G::VoiceParams; n++)
				if (!strcmp (G::GetParamName (n), pName)) p->SetVoiceParam (n, n < G::OwnParams ? 0 : f);
		};
		unsigned nFine = 0;
		while (strcmp (G::VoiceParamName[nFine], "fine")) nFine++;
		Param ("route1.source", CNoteMod::SourceControllers + 3); Param ("route1.target", nFine + 1); Param ("route1.depth", 500);
	};
	Do ("a key's pressure moves its note", 65, [&] (G *p) { Press (p); p->keydown (60, 100); Pitch (p, 0); p->SetNotePressure (60, 127); });
	Do ("and no other", 60, [&] (G *p) { Press (p); p->keydown (60, 100); Pitch (p, 0); p->SetNotePressure (62, 127); });
	Do ("mono: nor the next key", 62, [&] (G *p) { Press (p); Set (p, TGParamMono, 1); p->keydown (60, 100); Pitch (p, 0); p->SetNotePressure (60, 127); p->keydown (62, 100); });
	Do ("nor the note that takes its place", 62, [&] (G *p) { Press (p); p->SetVoices (1); p->keydown (60, 100); Pitch (p, 0); p->SetNotePressure (60, 127); p->keydown (62, 100); });
}

template <class TMake, class TCheck> void Keys (TMake Make, TCheck Check)
{
	typedef CToneGenerator G;
	G *p = 0;
	TPlaying Now;
	auto Fresh = [&] { delete p; p = Make (); Now = TPlaying (); Now.Apply (p); };
	auto Set = [&] (unsigned n, float f) { Now.Set (p, n, f); };
	auto Play = [&] (unsigned nChunks) { float B[128]; while (nChunks--) if (p->Render (B, 64)) p->FinishChunk (B, 64); };
	auto Down = [&] (uint8_t k) { p->keydown (k, 100); Play (2); };
	auto Up = [&] (uint8_t k) { p->keyup (k); Play (2); };
	auto Pedal = [&] (unsigned n, uint8_t uch) { p->Control (n, uch); Play (2); };
	auto State = [&] (uint8_t k) { uint8_t S[128] = { 0 }; p->GetNotes (S, 0); return S[k]; };	// 3 down, 2 held, 1 let go
	auto Held = [&] { unsigned n = 0; for (unsigned k = 0; k < 128; k++) n += State (k) >= 2; return n; };

	// mono: what is held under the key that sounds
	Fresh (); Set (TGParamMono, 1); Down (48); Down (60); Set (TGParamMono, 0); Set (TGParamMono, 1); Down (64); Up (64);
	Check (Held () == 0, "mono set again: the keys down before are forgotten", Held ());
	Fresh (); Set (TGParamMono, 1); Down (48); Down (60); Pedal (G::ControlNotesOff, 0); Down (64); Up (64);
	Check (Held () == 0, "and at all notes off", Held ());

	// the pedals
	for (unsigned nPedal : { (unsigned) G::ControlSustain, (unsigned) G::ControlHold })
	{
		Fresh (); Pedal (nPedal, 127); Down (60); Up (60);
		Check (State (60) == 2, "a pedal holds a note", State (60));
		Pedal (nPedal, 0);
		Check (Held () == 0, "and lets it go", Held ());
		Pedal (nPedal, 127); Pedal (G::ControlPanic, 0); Down (60); Up (60);
		Check (Held () == 0, "a panic puts it up", Held ());
	}
	for (unsigned nPedal : { (unsigned) G::ControlSustain, (unsigned) G::ControlSostenuto, (unsigned) G::ControlHold })
	{
		Fresh (); Down (60); Pedal (nPedal, 127); Up (60); Pedal (G::ControlNotesOff, 0);
		Check (Held () == 0, "all notes off: what a pedal holds is let go too", Held ());
		Down (62); Up (62);
		Check (nPedal == G::ControlSostenuto || State (62) == 2, "and the pedal is still down", State (62));
	}
	Fresh (); Play (1); p->keydown (60, 100, 2400); p->keyup (60, 4800); Play (2); Pedal (G::ControlNotesOff, 0); p->keydown (60, 100); Play (100);
	Check (State (60) == 3, "a key struck after all notes off is not ended by a key up from before", State (60));
	Fresh (); Pedal (G::ControlSustain, 127); Down (60); Up (60); Pedal (G::ControlSostenuto, 127); Pedal (G::ControlSustain, 0);
	Check (Held () == 0, "sostenuto takes only the keys that are down", Held ());

	Fresh (); Set (TGParamMono, 1); Down (40); Pedal (G::ControlSostenuto, 127); Down (60); Up (40); Up (60);
	Check (Held () == 0, "mono: nor a key struck after it", Held ());
	Fresh (); Set (TGParamMono, 1); Down (40); Pedal (G::ControlSostenuto, 127); Down (60); Up (60); Up (40);
	Check (State (40) == 2, "but one that was down is held when it comes back to it", State (40));
	Pedal (G::ControlSostenuto, 0); Down (40); Up (40);
	Check (Held () == 0, "until the pedal is up", Held ());

	// which note goes when there are too many
	if (G::MaxVoices > 1)
	{
		Fresh (); p->keydown (50, 127); p->keydown (52, 20); Play (20); p->keyup (50); p->SetVoices (1); Play (2);
		Check (State (50) == 0 && State (52) == 3, "fewer voices: one let go is the first to end", State (52));
		Fresh (); p->SetVoices (2); Down (50); Down (52); Up (52); Down (54);
		Check (State (50) == 3 && State (52) < 2 && State (54) == 3, "a new note takes the place of one let go", State (50));
		Fresh (); p->SetVoices (2); p->keydown (50, 100); p->keydown (52, 100); p->SetNoteGain (52, 0.1f); Play (2); p->keyup (52); p->keyup (50); p->keydown (54, 100);
		Check (State (50) == 1 && State (52) == 0 && State (54) == 3, "of those let go the softest", State (50));
		Fresh (); p->SetVoices (2); Pedal (G::ControlSustain, 127); Down (40); Down (60); Up (60); Down (70);
		Check (State (40) == 3 && State (60) == 0 && State (70) == 3, "or of one that only the pedal holds", State (40));
		Fresh (); p->SetVoices (3); Down (50); p->SetNoteGain (50, 2); Down (52); p->SetNoteGain (52, 0.1f); Down (54); p->SetVoices (2); Play (2);
		Check (State (50) == 0 && State (52) == 3 && State (54) == 3, "all keys down, and fewer voices: the oldest goes", State (50));
		Down (56);
		Check (State (52) == 0 && State (54) == 3 && State (56) == 3, "and for a new note", State (52));
	}

	// each note's own gain and pitch are gone with it
	int nKey; bool bDown, bHeld, bSounds; float f, fGain = 0, fPitch = 0;		// (it reads what it has written: three, not one)
	auto Own = [&] { p->GetVoiceInfo (0, nKey, bDown, bHeld, bSounds, f, fGain, fPitch); };
	Fresh (); p->SetVoices (1); Down (60); p->SetNoteGain (60, 0.25f); p->SetNotePitch (60, 3); Down (62); Own ();
	Check (nKey == 62 && fGain == 1 && fPitch == 0, "a note that takes another's place has a gain and a pitch of its own", fGain);

	p->keydownAt (64, 100, 0); p->SetNoteGain (64, 0.5f); p->SetNotePitch (64, 2); Play (1); Own ();
	Check (nKey == 64 && fGain == 0.5f && fPitch == 2, "given as its key waits: from its first sample", fPitch);
	Fresh (); Play (1); p->keydown (60, 100, 640); Play (1); p->SetNoteGain (60, 0.5f); p->SetNotePitch (60, 1); p->SetNotePitch (60, 2); Play (12); Own ();
	Check (nKey == 60 && fGain == 0.5f && fPitch == 2, "as it is due later: the last that it was given", fPitch);
	Fresh (); Set (TGParamMono, 1); Down (60); p->SetNoteGain (60, 0.25f); p->SetNotePitch (60, 3); Down (65); Own ();
	Check (nKey == 65 && fGain == 1 && fPitch == 0, "mono: the next key has not the last one's own", fPitch);
	p->SetNotePitch (65, 5); Up (65); Own ();
	Check (nKey == 60 && fGain == 0.25f && fPitch == 3, "and back, each has its own", fPitch);
	Down (65); p->SetNotePitch (60, 1); Up (65); Own ();
	Check (fPitch == 1, "changed as it waits under the other", fPitch);

	// the wheel, foot, breath, pressure: each by its own range, switch and response
	static const struct { unsigned nControl, nParam; } Sources[] =
	{
		{ G::ControlModWheel, TGParamMWRange }, { G::ControlFoot, TGParamFCRange },
		{ G::ControlBreath, TGParamBCRange }, { G::ControlAftertouch, TGParamATRange }
	};
	uint8_t Half[128];
	for (unsigned i = 0; i < 128; i++) Half[i] = i / 2;
	for (unsigned s = 0; s < 4; s++)
	{
		Fresh ();
		for (unsigned i = 0; i < 4; i++) Set (Sources[i].nParam + 1, 0);
		auto Moves = [&] (int nWant) { Play (1); return abs ((int) (p->GetModulation () >> 16) - nWant) <= 1; };
		Pedal (Sources[s].nControl, 127); bool bGood = Moves (0);
		Set (Sources[s].nParam, 50); Set (Sources[s].nParam + 1, 1); bGood = bGood && Moves (64);
		p->SetResponse (s, Half); bGood = bGood && Moves (32);
		Pedal (Sources[s].nControl, 0); bGood = bGood && Moves (0);
		Check (bGood, "a controller, by its own range, switch and response", s);
	}
	delete p;
}
#endif
