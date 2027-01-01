// Host test of the DX7II's and TX802's voice features in Synth_Dexed's
// Dx7Note (the operator extension's version 2 bytes; notes/synth.md,
// From the DX7II and TX802). Run by dx7ii-test.sh. Exit status 0 if all hold.
//
// - none of them set (the extension all 0, or none): sample for sample as
//   a DX7 voice;
// - key curves (fractional level scaling): a curve the same as the DX7's
//   level scaling renders the same, sample for sample; a curve lower by n
//   is quieter by n output level steps; a curve follows the key;
// - random pitch: each note detuned by at most depth x 1.2 cents, notes
//   differing, the mean near none;
// - the pitch EG's range: 2, 1 and 1/2 octaves, a quarter, an eighth and a
//   sixteenth of the DX7's 8; by velocity, in proportion to it.
// - an operator's pitch (Dexed::setOpPitch, opN.pitch);
// - an operator's gain (Dexed::setOpGain, the opN.gain target): 0 as none,
//   sample for sample; -16, 12 dB quieter; +8, 6 dB louder; +60, silent all
//   the same once its release has ended.

#include "synth.h"
#include "sin.h"
#include "exp2.h"
#include "freqlut.h"
#include "env.h"
#include "pitchenv.h"
#include "porta.h"
#include "dx7note.h"
#include "EngineMsfa.h"
#include <math.h>
#include <stdio.h>
#include <string.h>

int ScaleLevel (int midinote, int break_pt, int left_depth, int right_depth,
		int left_curve, int right_curve);

static int s_nFailed = 0;

static void Check (bool bOK, const char *pWhat)
{
	printf ("%s: %s\n", bOK ? "ok" : "FAILED", pWhat);
	if (!bOK) s_nFailed++;
}

static const uint8_t InitVoice[156] = {
	99, 99, 99, 99, 99, 99, 99, 0, 33, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0,		// OP6
	99, 99, 99, 99, 99, 99, 99, 0, 33, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0,
	99, 99, 99, 99, 99, 99, 99, 0, 33, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0,
	99, 99, 99, 99, 99, 99, 99, 0, 33, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0,
	99, 99, 99, 99, 99, 99, 99, 0, 33, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0,
	99, 99, 99, 99, 99, 99, 99, 0, 33, 0, 0, 0, 0, 0, 0, 0, 99, 0, 1, 0, 7,		// OP1 (detune 0)
	99, 99, 99, 99, 50, 50, 50, 50, 1, 0, 1, 35, 0, 0, 0, 1, 0, 3, 48,
	73, 78, 73, 84, 32, 86, 79, 73, 67, 69, 63
};

static Controllers s_Ctrls;
static EngineMsfa s_Engine;
static OpExt s_Ext[6];
static int8_t s_Offsets[6] = { 0 }, s_Tables[6] = { -1, -1, -1, -1, -1, -1 };
static int8_t s_Gain[6] = { 0 };
static int32_t s_Pitch[6] = { 0 };

const unsigned Blocks = 600;			// 64 samples each: 0.8 s
static int32_t s_Out[Blocks * _N_];

// A note of voice rendered (Blocks blocks into s_Out); ext: with s_Ext
static void Play (const uint8_t *pVoice, int nNote, int nVelocity, bool bExt)
{
	Dx7Note note;
	note.setOpPitch (s_Pitch);
	if (bExt) { note.setOpExt (s_Ext, s_Offsets, s_Tables); note.setOpGain (s_Gain); }
	note.init (pVoice, nNote, nVelocity, nNote, -1, &s_Ctrls);
	memset (s_Out, 0, sizeof s_Out);
	for (unsigned b = 0; b < Blocks; b++)
		note.compute (s_Out + b * _N_, 1 << 23, 0, &s_Ctrls);
}

// The frequency (Hz) of s_Out, from its rising zero crossings after the
// first 0.2 s
static double Frequency (void)
{
	const unsigned nFrom = 9600, nTo = Blocks * _N_;
	double first = -1, last = -1;
	unsigned n = 0;
	for (unsigned i = nFrom; i + 1 < nTo; i++)
	{
		if (s_Out[i] < 0 && s_Out[i + 1] >= 0)
		{
			double t = i + (double) -s_Out[i] / (s_Out[i + 1] - s_Out[i]);
			if (first < 0) first = t; else n++;
			last = t;
		}
	}
	return n > 0 ? n * 48000.0 / (last - first) : 0;
}

static double Cents (double f, double ref) { return 1200 * log2 (f / ref); }

// The peak of s_Out after the attack
static double Peak (void)
{
	int32_t peak = 0;
	for (unsigned i = 9600; i < Blocks * _N_; i++) peak = abs (s_Out[i]) > peak ? abs (s_Out[i]) : peak;
	return peak;
}

int main (void)
{
	const double SampleRate = 48000;
	Sin::init ();
	Exp2::init ();
	Freqlut::init (SampleRate);
	Env::init_sr (SampleRate);
	PitchEnv::init (SampleRate);
	Porta::init_sr (SampleRate);
	s_Ctrls.masterTune = 0;
	s_Ctrls.amp_mod = s_Ctrls.pitch_mod = 0;
	for (int i = 0; i < 4; i++) s_Ctrls.values_[i] = 0;
	s_Ctrls.values_[kControllerPitch] = 0x2000;
	s_Ctrls.core = &s_Engine;
	s_Ctrls.tuning = NULL;
	s_Ctrls.opSwitch = 0x3F;
	s_Ctrls.eg_mod = 127;
	char what[160];
	static int32_t ref[Blocks * _N_];

	uint8_t voice[156];
	memcpy (voice, InitVoice, sizeof voice);
	voice[5 * 21 + 8] = 39;			// OP1: breakpoint C3, left -exp 60, right -lin 40
	voice[5 * 21 + 9] = 60;
	voice[5 * 21 + 10] = 40;
	voice[5 * 21 + 11] = 1;
	voice[5 * 21 + 12] = 0;
	voice[5 * 21 + 16] = 90;

	// none set: as a DX7 voice
	memset (s_Ext, 0, sizeof s_Ext);
	Play (voice, 69, 100, false);
	memcpy (ref, s_Out, sizeof ref);
	double fA = Frequency ();
	snprintf (what, sizeof what, "A3 plays at %.3f Hz", fA);
	Check (fabs (fA - 440) < 0.05, what);
	Play (voice, 69, 100, true);
	Check (memcmp (ref, s_Out, sizeof ref) == 0, "the extension all 0: as a DX7 voice, sample for sample");

	// key curves: one as the DX7's scaling renders the same
	int8_t curve[128];
	for (int k = 0; k < 128; k++) curve[k] = ScaleLevel (k, 39, 60, 40, 1, 0);
	dx7_key_curve_set (1, curve);
	s_Ext[0][OP_EXT_KEY_CURVE] = 1;
	bool bSame = true;
	for (int k : { 30, 50, 69, 90 })
	{
		Play (voice, k, 100, false);
		memcpy (ref, s_Out, sizeof ref);
		Play (voice, k, 100, true);
		if (memcmp (ref, s_Out, sizeof ref) != 0) bSame = false;
	}
	Check (bSame, "a key curve as the DX7's scaling: the same, sample for sample");

	// lower by n: quieter by n steps (about 0.75 dB each, at these levels)
	for (int k = 0; k < 128; k++) curve[k] = 0;
	dx7_key_curve_set (2, curve);
	for (int k = 0; k < 128; k++) curve[k] = -16;
	dx7_key_curve_set (3, curve);
	s_Ext[0][OP_EXT_KEY_CURVE] = 2;
	Play (voice, 69, 100, true);
	double p0 = Peak ();
	s_Ext[0][OP_EXT_KEY_CURVE] = 3;
	Play (voice, 69, 100, true);
	double dB = 20 * log10 (Peak () / p0);
	snprintf (what, sizeof what, "a curve 16 lower: %.1f dB quieter (16 steps: 12 dB)", -dB);
	Check (dB < -10.5 && dB > -13.5, what);

	// a ramp: quieter up the keys
	for (int k = 0; k < 128; k++) curve[k] = -k / 4;
	dx7_key_curve_set (4, curve);
	s_Ext[0][OP_EXT_KEY_CURVE] = 4;
	double last = 1e12;
	bool bFalls = true;
	for (int k = 36; k <= 96; k += 12)
	{
		Play (voice, k, 100, true);
		if (Peak () >= last) bFalls = false;
		last = Peak ();
	}
	Check (bFalls, "a falling curve: each octave up quieter");
	s_Ext[0][OP_EXT_KEY_CURVE] = 9;		// (none set: 0s)
	Play (voice, 69, 100, true);
	Check (fabs (Peak () - p0) < 1, "a curve not set: no scaling");
	s_Ext[0][OP_EXT_KEY_CURVE] = 0;

	// random pitch
	memcpy (voice, InitVoice, sizeof voice);
	for (int depth : { 1, 7 })
	{
		s_Ext[0][OP_EXT_RANDOM_PITCH] = depth;
		double lo = 1e9, hi = -1e9, sum = 0;
		const int Notes = 40;
		for (int n = 0; n < Notes; n++)
		{
			Play (voice, 69, 100, true);
			double c = Cents (Frequency (), 440);
			lo = fmin (lo, c);
			hi = fmax (hi, c);
			sum += c;
		}
		double most = depth * 1.2 + 0.05;
		snprintf (what, sizeof what, "random pitch %d: %.2f to %.2f cents (at most %.1f), mean %.2f",
			  depth, lo, hi, depth * 1.2, sum / Notes);
		Check (lo >= -most && hi <= most && hi - lo > depth * 0.8 && fabs (sum / Notes) < depth * 0.5, what);
	}
	s_Ext[0][OP_EXT_RANDOM_PITCH] = 0;
	Play (voice, 69, 100, true);
	Check (fabs (Cents (Frequency (), 440)) < 0.05, "random pitch 0: none");

	// the pitch EG: held up (rates 99, levels 60)
	for (int i = 0; i < 4; i++) { voice[126 + i] = 99; voice[130 + i] = 60; }
	Play (voice, 57, 127, false);
	double dx7 = Cents (Frequency (), 220);
	snprintf (what, sizeof what, "the pitch EG at 60: %.0f cents up", dx7);
	Check (dx7 > 100, what);
	static const double Share[4] = { 1, 0.25, 0.125, 0.0625 };
	for (int r = 0; r < 4; r++)
	{
		s_Ext[0][OP_EXT_PEG_RANGE] = r;
		Play (voice, 57, 127, true);
		double c = Cents (Frequency (), 220);
		snprintf (what, sizeof what, "PEG range %d: %.1f cents (%.4f of the DX7's; want %.4f)", r, c, c / dx7, Share[r]);
		Check (fabs (c / dx7 - Share[r]) < 0.01, what);
	}
	s_Ext[0][OP_EXT_PEG_RANGE] = 0;
	s_Ext[0][OP_EXT_PEG_VELOCITY] = 1;
	bool bVel = true;
	for (int v : { 127, 64, 32 })
	{
		Play (voice, 57, v, true);
		double c = Cents (Frequency (), 220);
		if (fabs (c / dx7 - v / 127.0) > 0.01) bVel = false;
		printf ("  velocity %d: %.1f cents\n", v, c);
	}
	Check (bVel, "PEG by velocity: the depth in proportion to it");
	s_Ext[0][OP_EXT_PEG_VELOCITY] = 0;

	// an operator's gain (OP1, the carrier)
	memcpy (voice, InitVoice, sizeof voice);
	voice[5 * 21 + 16] = 80;
	Play (voice, 69, 100, false);
	memcpy (ref, s_Out, sizeof ref);
	double g0 = Peak ();
	Play (voice, 69, 100, true);
	Check (memcmp (ref, s_Out, sizeof ref) == 0, "gain 0: as none, sample for sample");
	s_Gain[0] = -16;
	Play (voice, 69, 100, true);
	double down = 20 * log10 (Peak () / g0);
	s_Gain[0] = 8;
	Play (voice, 69, 100, true);
	double up = 20 * log10 (Peak () / g0);
	s_Gain[0] = 0;
	snprintf (what, sizeof what, "gain -16: %.2f dB; +8: %.2f dB (want -12, +6)", down, up);
	Check (fabs (down + 12) < 0.3 && fabs (up - 6) < 0.3, what);

	// An operator's pitch (Dexed::setOpPitch, the opN.pitch target): 0 as none, 12 an octave, of a fixed
	// frequency too, and under a held note
	{
		Play (voice, 69, 100, false);
		const double f0 = Frequency ();
		s_Pitch[5] = 1 << 24, s_Ctrls.opPitchChanged (true);
		Play (voice, 69, 100, false);
		const double fUp = Cents (Frequency (), f0);
		s_Pitch[5] = -(1 << 24) / 24, s_Ctrls.opPitchChanged (true);
		Play (voice, 69, 100, false);
		const double fDown = Cents (Frequency (), f0);
		voice[5 * 21 + 17] = 1;				// (OP1 fixed: 10 ^ 2 Hz)
		voice[5 * 21 + 18] = 2;
		Play (voice, 69, 100, false);
		const double fFixed = Frequency ();
		voice[5 * 21 + 17] = 0;
		voice[5 * 21 + 18] = 1;
		snprintf (what, sizeof what, "pitch +12: %.2f cents; -0.5: %.2f; a fixed 100 Hz at -0.5: %.2f Hz", fUp, fDown, fFixed);
		Check (fabs (fUp - 1200) < 0.5 && fabs (fDown + 50) < 0.5 && fabs (Cents (fFixed, 100) + 50) < 2, what);
		s_Pitch[5] = 0, s_Ctrls.opPitchChanged (false);
		Dx7Note note;
		note.setOpPitch (s_Pitch);
		note.init (voice, 69, 100, 69, -1, &s_Ctrls);
		memset (s_Out, 0, sizeof s_Out);
		for (unsigned b = 0; b < Blocks; b++)
		{
			if (b == 100) s_Pitch[5] = 7 * (1 << 24) / 12, s_Ctrls.opPitchChanged (true);
			note.compute (s_Out + b * _N_, 1 << 23, 0, &s_Ctrls);
		}
		s_Pitch[5] = 0, s_Ctrls.opPitchChanged (false);
		const double fHeld = Cents (Frequency (), f0);
		snprintf (what, sizeof what, "pitch +7 under a held note: %.2f cents", fHeld);
		Check (fabs (fHeld - 700) < 0.5, what);
	}

	// ... raised, the note still ends: at the envelope's floor it is not
	{
		s_Gain[0] = 60;
		Dx7Note note;
		note.setOpExt (s_Ext, s_Offsets, s_Tables);
		note.setOpGain (s_Gain);
		note.init (voice, 69, 100, 69, -1, &s_Ctrls);
		memset (s_Out, 0, sizeof s_Out);
		for (unsigned b = 0; b < Blocks; b++)
		{
			if (b == 20) note.keyup ();
			note.compute (s_Out + b * _N_, 1 << 23, 0, &s_Ctrls);
		}
		VoiceStatus Status;
		note.peekVoiceStatus (Status);
		int32_t nLeft = 0;
		for (unsigned i = (Blocks - 10) * _N_; i < Blocks * _N_; i++) nLeft = abs (s_Out[i]) > nLeft ? abs (s_Out[i]) : nLeft;
		snprintf (what, sizeof what, "gain +60, after the release: silent (%d), and counted so (%u, to %d)",
			  nLeft, (unsigned) Status.amp[5], VOICE_SILENCE_LEVEL);
		Check (nLeft == 0 && Status.amp[5] <= VOICE_SILENCE_LEVEL && Status.ampStep[5] == 4, what);
		s_Gain[0] = 0;
	}

	printf ("%s\n", s_nFailed ? "FAILED" : "all passed");
	return s_nFailed ? 1 : 0;
}
