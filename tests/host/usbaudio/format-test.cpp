// src/audio/usbaudioformat.cpp alone, under the sanitizers: the real descriptors with bytes changed or cut short, each in
// a block of memory of just its size. Whatever it finds is in the descriptors, and what it says fits together.
//
// format-test DIR N: N of them, from the files in DIR
#include "usbaudioformat.h"
#include <assert.h>
#include <filesystem>
#include <fstream>
#include <sstream>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <string>
#include <vector>

int main (int, char **argv)
{
	std::vector<std::vector<uint8_t>> Devices;
	for (auto &File : std::filesystem::directory_iterator (argv[1]))
	{
		std::ifstream In (File.path ());
		std::string Line, Word;
		std::vector<uint8_t> Bytes;
		while (std::getline (In, Line))
		{
			std::istringstream Words (Line.substr (0, Line.find ('#')));
			while (Words >> Word) if (Word.size () == 2) Bytes.push_back (std::stoi (Word, 0, 16));
		}
		Devices.push_back (std::vector<uint8_t> (Bytes.begin () + 18, Bytes.end ()));
	}

	static const unsigned Rates[] = { 8000, 22050, 44100, 48000, 96000, 192000 };
	unsigned nFound = 0, nWhy = 0;
	const int nTimes = atoi (argv[2]);
	for (int n = 0; n < nTimes; n++)
	{
		srand (n);
		std::vector<uint8_t> v = Devices[rand () % Devices.size ()];
		for (int i = rand () % 6; i > 0; i--)
		{
			static const uint8_t Odd[] = { 0, 1, 2, 3, 4, 5, 6, 7, 9, 0x24, 0x25, 0x7F, 0x80, 0xFF };
			const size_t nAt = rand () % v.size ();
			if (rand () % 4 == 0) v.erase (v.begin () + nAt);
			else v[nAt] = rand () % 2 ? Odd[rand () % sizeof Odd] : rand ();
		}
		const unsigned nSize = rand () % 3 ? v.size () : rand () % v.size ();
		uint8_t *p = (uint8_t *) malloc (nSize), *pEnd = p + nSize;
		memcpy (p, v.data (), nSize);

		const bool bFast = rand () % 2;
		const unsigned nRate = Rates[rand () % 6];
		const CUSBAudioDescriptors Audio (p, nSize, bFast, rand () % 2 ? 0x1235 : 0x1234);
		for (unsigned nInterface = 0; nInterface < 5; nInterface++)
		{
			TUSBAudioFormat F;
			const char *pWhy = Audio.FindOutput (nInterface, nRate, &F);
			Audio.FirstAlternate (nInterface);
			if (pWhy != 0) { nWhy += *pWhy != 0; continue; }
			nFound++;
			assert (F.nInterface == nInterface && F.nChannels >= 2 && F.nBytes >= 2 && F.nBytes <= 4 && F.nFeatures <= F.MaxFeatures);
			assert (F.pDataEndpoint >= p && F.pDataEndpoint + 7 <= pEnd && !(F.pDataEndpoint[2] & 0x80));
			assert (F.pFeedbackEndpoint == 0 || (F.pFeedbackEndpoint >= p && F.pFeedbackEndpoint + 7 <= pEnd));
			// a packet is never empty, also an eighth low, and the endpoint takes a second's
			assert (nRate * 7 / 8 >= F.nPacketRate && F.nMaxFrames * F.nPacketRate >= nRate);
			assert (F.nMaxFrames * F.nChannels * F.nBytes <= 0x7FF);
			uint8_t nClock = Audio.TerminalClock (F);
			for (int i = 0; i < 4; i++)
			{
				const uint8_t *pSource;
				const unsigned nSources = Audio.ClockSources (F, nClock, &pSource);
				if (nSources == 0) break;
				assert (pSource >= p && pSource + nSources <= pEnd);
				nClock = pSource[rand () % nSources];
			}
		}
		free (p);
	}
	printf ("%d descriptors: %u outputs found, %u refused\n", nTimes, nFound, nWhy);
	return nFound < (unsigned) nTimes / 5;
}
