// The overdrive in the engine, on the built-in voices (overdrive-test.sh):
// the level made up, and off again as if it had never been on. The argument:
// lua/voices_rom.lua.
#include <math.h>
#include <stdio.h>
#include <string.h>
#include <algorithm>
#include <vector>
#include "dexed.h"

static const int Rate = 48000, Chunk = 128;
struct TG : public Dexed {
	TG () : Dexed (16, Rate) { activate (); setGain (1); setCompressor (false); setFilterCutoff (1); }
	using Dexed::getSamples;
};
struct Biquad {
	double b0, b1, b2, a1, a2, x1, x2, y1, y2;
	double operator() (double x)
	{
		double y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2;
		x2 = x1; x1 = x; y2 = y1; y1 = y;
		return y;
	}
};

// The loudest 400 ms, K-weighted (ITU-R BS.1770's filters at 48 kHz), in dB
static double Loudness (const std::vector<float> &x)
{
	Biquad a = { 1.53512485958697, -2.69169618940638, 1.19839281085285, -1.69065929318241, 0.73248077421585 };
	Biquad b = { 1, -2, 1, -1.99004745483398, 0.99007225036621 };
	std::vector<double> tenth;
	double sum = 0;
	for (size_t i = 0; i < x.size (); i++)
	{
		double y = b (a (x[i]));
		sum += y * y;
		if ((i + 1) % (Rate / 10) == 0) { tenth.push_back (sum / (Rate / 10)); sum = 0; }
	}
	double most = 1e-12;
	for (size_t i = 0; i + 4 <= tenth.size (); i++)
		most = std::max (most, (tenth[i] + tenth[i + 1] + tenth[i + 2] + tenth[i + 3]) / 4);
	return 10 * log10 (most);
}

static std::vector<float> Play (const uint8_t *voice, bool chord, float drive, bool before = false)
{
	TG tg;
	float skip[Chunk];
	tg.setOverdrive (before ? 60 : drive);
	uint8_t v[156];
	memcpy (v, voice, sizeof v);
	tg.loadVoiceParameters (v);
	tg.setOPAll (63);
	for (int i = 0; i < 20; i++)
	{
		if (i == 10) tg.setOverdrive (drive);
		tg.getSamples (skip, Chunk);
	}
	static const uint8_t Keys[] = { 60, 48, 55, 64 };
	std::vector<float> x (Rate / Chunk * Chunk);
	for (int k = 0; k < (chord ? 4 : 1); k++) tg.keydown (Keys[k], 90);
	for (size_t i = 0; i < x.size (); i += Chunk) tg.getSamples (&x[i], Chunk);
	return x;
}

int main (int argc, char **argv)
{
	std::vector<std::vector<uint8_t>> voices;
	FILE *f = fopen (argv[1], "r");
	char line[1000];
	while (f != 0 && fgets (line, sizeof line, f))
	{
		const char *p = strchr (line, '"');
		if (p == 0 || strspn (p + 1, "0123456789ABCDEF") < 310) continue;
		std::vector<uint8_t> v (156, 63);
		for (int i = 0; i < 155; i++) { unsigned n; sscanf (p + 1 + 2 * i, "%2x", &n); v[i] = n; }
		voices.push_back (v);
	}
	if (f != 0) fclose (f);
	int failures = voices.size () != 32;
	printf ("%u voices\n", (unsigned) voices.size ());

	bool same = true;
	for (auto &v : voices) same = same && Play (&v[0], true, 0) == Play (&v[0], true, 0, true);
	printf ("%s: off after it was on: the same samples\n", same ? "ok" : "FAILED");
	failures += !same;

	static const float Drives[] = { 5, 10, 20, 30, 40, 50, 60 };
	for (float drive : Drives)
	{
		std::vector<double> change;
		for (auto &v : voices)
			for (int chord = 0; chord < 2; chord++)
				change.push_back (Loudness (Play (&v[0], chord, drive)) - Loudness (Play (&v[0], chord, 0)));
		std::sort (change.begin (), change.end ());
		double median = change[change.size () / 2];
		bool ok = fabs (median) < 2.5;
		printf ("%s: +%.0f dB: louder by %.1f dB (the median; %.1f to %.1f)\n", ok ? "ok" : "FAILED", drive,
			median, change.front (), change.back ());
		failures += !ok;
	}
	return failures != 0;
}
