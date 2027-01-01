// hear.cpp: a synth core on this computer (hear.sh): each voice on stdin, "NAME value value ...",
// its parameters in the order of its description, plays a phrase into a WAV (argv[1]). With "names":
// the parameters' names. Without a TG of the kernel's: only the core, and what audio/ has for it.
#include "tonegenerator.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <time.h>
#include <string>
#include <vector>

namespace CORE { extern const TCoreInfo Info; }
using namespace CORE;

static const unsigned Rate = 48000, Chunk = 128;

int main (int argc, char **argv)
{
	const TCoreInfo &rCore = Info;
	if (argc > 1 && !strcmp (argv[1], "names"))
	{
		for (unsigned i = 0; i < rCore.nVoiceParams; i++) puts (rCore.GetParamName (i));
		return 0;
	}
	// The phrase, seconds and keys: soft, loud and high single notes, then a chord
	static const struct { float fOn, fOff; int nKey, nVelocity; } Notes[] = {
		{ 0, 0.8f, 48, 60 }, { 1, 1.8f, 48, 120 }, { 2, 2.4f, 72, 100 }, { 2.5f, 3.2f, 96, 100 },
		{ 3.5f, 5.5f, 48, 90 }, { 3.55f, 5.5f, 55, 90 }, { 3.6f, 5.5f, 60, 90 }, { 3.65f, 5.5f, 64, 90 },
	};
	const float fLength = 7;
	std::vector<int16_t> Out;
	std::vector<float> Voice (rCore.nVoiceParams + 1);
	char Name[100];
	int nStatus = 0;
	while (scanf ("%99s", Name) == 1)
	{
		for (unsigned i = 0; i < rCore.nVoiceParams; i++) if (scanf ("%f", &Voice[i]) != 1) return 2;
		CTG *pTG = (*rCore.pCreate) (Rate, 1, 0, 0);
		pTG->SetGain (1);
		pTG->SetVoices ((uint8_t) rCore.nMaxVoices);
		pTG->LoadVoiceParams (Voice.data ());
		float fPeak = 0;
		bool bBad = false;
		const clock_t Start = clock ();
		for (unsigned n = 0; n < fLength * Rate; n += Chunk)
		{
			for (const auto &rN : Notes)
			{
				const unsigned nOn = rN.fOn * Rate, nOff = rN.fOff * Rate;
				if (nOn >= n && nOn < n + Chunk) pTG->keydown (rN.nKey, rN.nVelocity);
				if (nOff >= n && nOff < n + Chunk) pTG->keyup (rN.nKey);
			}
			float B[2 * Chunk];
			CBeat::Advance (Chunk, Rate);		// (120 beats a minute)
			if (pTG->Render (B, Chunk)) pTG->FinishChunk (B, Chunk);
			for (unsigned i = 0; i < Chunk; i++)
				for (unsigned c = 0; c < 2; c++)
				{
					float f = B[(rCore.nChannels - 1) * c * Chunk + i];
					if (!isfinite (f)) f = 0, bBad = true;
					fPeak = fmaxf (fPeak, fabsf (f));
					Out.push_back ((int16_t) (32767 * (f > 1 ? 1 : f < -1 ? -1 : f)));
				}
		}
		printf ("%-24s peak %6.1f dB, %4.1f ms of this computer's for a second of it%s\n", Name,
			fPeak > 0 ? 20 * log10f (fPeak) : -INFINITY, 1000.0 * (clock () - Start) / CLOCKS_PER_SEC / fLength,
			bBad ? "  A SAMPLE THAT IS NO NUMBER" : fPeak == 0 ? "  SILENT" : fPeak > 1 ? "  CLIPS" : "");
		if (bBad || fPeak == 0) nStatus = 1;
	}
	FILE *f = fopen (argv[1], "wb");
	if (f == 0) return perror (argv[1]), 2;
	const uint32_t nBytes = Out.size () * 2;
	auto U32 = [f] (uint32_t n) { fwrite (&n, 4, 1, f); };		// (this computer is little-endian)
	auto U16 = [f] (uint16_t n) { fwrite (&n, 2, 1, f); };
	fputs ("RIFF", f), U32 (36 + nBytes), fputs ("WAVEfmt ", f), U32 (16);
	U16 (1), U16 (2), U32 (Rate), U32 (4 * Rate), U16 (4), U16 (16), fputs ("data", f), U32 (nBytes);
	fwrite (Out.data (), 1, nBytes, f);
	fclose (f);
	return nStatus;
}
