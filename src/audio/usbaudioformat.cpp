//
// usbaudioformat.cpp
//
// MiniDexed - Dexed FM synthesizer for bare metal Raspberry Pi
// Copyright (C) 2022  The MiniDexed Team
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program.  If not, see <http://www.gnu.org/licenses/>.
//
#include "usbaudioformat.h"
#include <string.h>

// A descriptor's first bytes: its length, its type and, if it is the class's own, its subtype
enum { TypeInterface = 4, TypeEndpoint = 5, TypeClassInterface = 0x24, TypeClassEndpoint = 0x25 };
enum { StreamGeneral = 1, StreamFormat = 2 };			// of an AudioStreaming interface
enum { InputTerminal = 2, MixerUnit = 4, SelectorUnit = 5, FeatureUnit = 6,	// of an AudioControl one
       ClockSource2 = 10, ClockSelector2 = 11, ClockMultiplier2 = 12 };		// (2.0 only)

static const unsigned FocusriteVendor = 0x1235;

static inline unsigned Word (const uint8_t *p)	{ return p[0] | p[1] << 8; }
static inline unsigned Rate (const uint8_t *p)	{ return p[0] | p[1] << 8 | p[2] << 16; }

static inline bool IsInterface (const uint8_t *p, unsigned nSubClass)
{
	return p[1] == TypeInterface && p[0] >= 9 && p[5] == 1 && p[6] == nSubClass;
}

CUSBAudioDescriptors::CUSBAudioDescriptors (const uint8_t *pConfig, unsigned nLength, bool bHighSpeed,
					    unsigned nVendor)
:	m_pConfig (pConfig),
	m_pEnd (pConfig + nLength),
	m_bHighSpeed (bHighSpeed),
	m_nVendor (nVendor)
{
}

const uint8_t *CUSBAudioDescriptors::At (const uint8_t *p) const
{
	return m_pEnd - p >= 2 && p[0] >= 2 && m_pEnd - p >= p[0] ? p : 0;
}

const uint8_t *CUSBAudioDescriptors::Entity (const uint8_t *pInterface, const uint8_t *pLast) const
{
	const uint8_t *p = Next (pLast != 0 ? pLast : pInterface);
	while (p != 0 && p[1] != TypeInterface)
	{
		if (p[1] == TypeClassInterface && p[0] >= 5)
		{
			return p;
		}
		p = Next (p);
	}
	return 0;
}

// The AudioControl interface that a streaming one belongs to: the last before it
const uint8_t *CUSBAudioDescriptors::ControlInterface (uint8_t nInterface) const
{
	const uint8_t *pControl = 0;
	for (const uint8_t *p = At (m_pConfig); p != 0; p = Next (p))
	{
		if (IsInterface (p, 1))
		{
			pControl = p;
		}
		else if (IsInterface (p, 2) && p[2] == nInterface)
		{
			return pControl;
		}
	}
	return 0;
}

unsigned CUSBAudioDescriptors::FirstAlternate (unsigned nInterface) const
{
	for (const uint8_t *p = At (m_pConfig); p != 0; p = Next (p))
	{
		if (IsInterface (p, 2) && p[2] == nInterface)
		{
			return p[3];
		}
	}
	return 0;
}

const char *CUSBAudioDescriptors::FindOutput (unsigned nInterface, unsigned nRate, TUSBAudioFormat *pFormat) const
{
	static const char *const Why[Fits + 1] =
	{
		"",
		"its output has no stereo PCM of 16, 24 or 32 bits",
		"its output does not play at sound.sample_rate",
		"its output's packets are too small, or too seldom, for sound.sample_rate",
		0
	};
	TFit Nearest = FitNoOutput;
	int nBest = 0;
	for (const uint8_t *p = At (m_pConfig); p != 0; p = Next (p))
	{
		if (!IsInterface (p, 2) || p[2] != nInterface)
		{
			continue;
		}

		TUSBAudioFormat Format;
		memset (&Format, 0, sizeof Format);
		const TFit Fit = ReadAlternate (p, nRate, &Format);
		if (Fit > Nearest)
		{
			Nearest = Fit;
		}
		if (Fit != Fits)
		{
			continue;
		}

		const int nScore =   (Format.nBits >= 24 ? 4000 : 2000) + (Format.nChannels == 2 ? 1500 : 0)
				   - Format.nChannels * Format.nBytes;
		if (nScore > nBest)
		{
			nBest = nScore;
			*pFormat = Format;
		}
	}

	if (Nearest == Fits)
	{
		FindFeatures (pFormat);
	}
	return Why[Nearest];
}

CUSBAudioDescriptors::TFit CUSBAudioDescriptors::ReadAlternate (const uint8_t *pInterface, unsigned nRate,
								TUSBAudioFormat *pFormat) const
{
	const uint8_t *pGeneral = 0, *pType = 0, *pData = 0, *pFeedback = 0;
	for (const uint8_t *p = Next (pInterface); p != 0 && p[1] != TypeInterface; p = Next (p))
	{
		if (p[1] == TypeClassInterface && p[0] >= 3)
		{
			if (p[2] == StreamGeneral) pGeneral = p;
			if (p[2] == StreamFormat) pType = p;
		}
		else if (p[1] == TypeEndpoint && p[0] >= 7 && (p[3] & 3) == 1)	// (isochronous)
		{
			const unsigned nUsage = p[3] >> 4 & 3;		// 0: data, 1: feedback
			if (!(p[2] & 0x80))
			{
				if (pData == 0 && nUsage == 0) pData = p;
			}
			else if (pFeedback == 0 && nUsage <= 1)		// (an old one says 0)
			{
				pFeedback = p;
			}
		}
		else if (p[1] == TypeClassEndpoint && p[0] >= 4 && pData != 0 && pFeedback == 0)
		{
			pFormat->bRateControl = p[3] & 1;		// (1.0's)
		}
	}
	if (pData == 0)
	{
		return FitNoOutput;
	}

	const bool bVersion2 = pInterface[7] == 0x20;
	const unsigned nGeneralLength = bVersion2 ? 11 : 7, nTypeLength = bVersion2 ? 6 : 8;
	if (pGeneral == 0 || pGeneral[0] < nGeneralLength || pType == 0 || pType[0] < nTypeLength || pType[3] != 1)
	{
		return FitNoFormat;
	}
	pFormat->bVersion2 = bVersion2;
	pFormat->nInterface = pInterface[2];
	pFormat->nAlternate = pInterface[3];
	pFormat->nTerminal = pGeneral[3];
	pFormat->nChannels = bVersion2 ? pGeneral[10] : pType[4];
	pFormat->nBytes = bVersion2 ? pType[4] : pType[5];
	pFormat->nBits = bVersion2 ? pType[5] : pType[6];
	const bool bPCM = bVersion2 ? (pGeneral[6] & 1) != 0 : Word (pGeneral + 5) == 1;
	if (   !bPCM || pFormat->nChannels < 2 || pFormat->nChannels > 32
	    || pFormat->nBytes < 2 || pFormat->nBytes > 4 || pFormat->nBits < 16 || pFormat->nBits > 8 * pFormat->nBytes)
	{
		return FitNoFormat;
	}

	if (!bVersion2)
	{
		// a list, or (0) from one rate to another
		const unsigned nRates = pType[7];
		if (pType[0] < 8 + 3 * (nRates == 0 ? 2 : nRates))
		{
			return FitNoFormat;
		}
		bool bHas = nRates == 0 && nRate >= Rate (pType + 8) && nRate <= Rate (pType + 11);
		for (unsigned i = 0; i < nRates; i++)
		{
			bHas |= Rate (pType + 8 + 3 * i) == nRate;
		}
		if (!bHas)
		{
			return FitNoRate;
		}
		pFormat->bOneRate = nRates == 1;
	}
	else if (m_nVendor == FocusriteVendor && pType[0] == 10 && pType[9] == 0
		 && Rate (pType + 6) != 0 && nRate > Rate (pType + 6))
	{
		return FitNoRate;		// (theirs has this setting's highest rate; Linux: sound/usb/format.c)
	}

	// A slow device has a packet each ms, a fast one each 125 us, or 2, 4 or 8 times that. A packet is never empty,
	// also with feedback an eighth low
	const unsigned nInterval = pData[6];
	if (m_bHighSpeed ? nInterval < 1 || nInterval > 4 : nInterval > 1)
	{
		return FitNoPackets;
	}
	pFormat->nPacketRate = m_bHighSpeed ? 8000 >> (nInterval - 1) : 1000;
	pFormat->nMaxFrames = (Word (pData + 4) & 0x7FF) / (pFormat->nChannels * pFormat->nBytes);
	if (   pFormat->nMaxFrames * pFormat->nPacketRate < nRate
	    || nRate * 7 / 8 < pFormat->nPacketRate)
	{
		return FitNoPackets;
	}

	pFormat->Sync = (TUSBAudioFormat::TSync) (pData[3] >> 2 & 3);
	pFormat->pDataEndpoint = pData;
	if (pFormat->Sync == TUSBAudioFormat::SyncAsynchronous && pFeedback != 0 && (Word (pFeedback + 4) & 0x7FF) >= 3)
	{
		pFormat->pFeedbackEndpoint = pFeedback;
	}

	const uint8_t *pControl = ControlInterface (pFormat->nInterface);
	pFormat->nControlInterface = pControl != 0 ? pControl[2] : 0;
	return Fits;
}

// The sources of a unit that sound may pass through: how many, and where their list begins
static unsigned Sources (const uint8_t *p, bool bVersion2, const uint8_t **ppSource)
{
	unsigned nAt = 0, nCount = 0;
	switch (p[2])
	{
	case MixerUnit:
	case SelectorUnit:
		nCount = p[4];
		nAt = 5;
		break;

	case FeatureUnit:
		nCount = 1;
		nAt = 4;
		break;

	case 7:			// 1.0: processing. 2.0: effect
		nCount = bVersion2 ? 1 : p[0] > 6 ? p[6] : 0;
		nAt = bVersion2 ? 6 : 7;
		break;

	case 8:			// 1.0: extension. 2.0: processing
	case 9:			// 2.0: extension
		nCount = p[0] > 6 ? p[6] : 0;
		nAt = 7;
		break;
	}
	*ppSource = p + nAt;
	return nAt + nCount <= p[0] ? nCount : 0;
}

// From the terminal on, whatever has a source that the sound has reached is reached itself, until no more is: a ring of
// units is no trouble, and there are 255 at most
void CUSBAudioDescriptors::FindFeatures (TUSBAudioFormat *pFormat) const
{
	const uint8_t *pControl = ControlInterface (pFormat->nInterface);
	if (pControl == 0)
	{
		return;
	}

	bool Reached[256] = { false };
	Reached[pFormat->nTerminal] = true;
	bool bMore = true;
	while (bMore)
	{
		bMore = false;
		for (const uint8_t *p = Entity (pControl, 0); p != 0; p = Entity (pControl, p))
		{
			const uint8_t *pSource;
			const unsigned nSources = Sources (p, pFormat->bVersion2, &pSource);
			for (unsigned i = 0; i < nSources && !Reached[p[3]]; i++)
			{
				if (Reached[pSource[i]])
				{
					Reached[p[3]] = bMore = true;
				}
			}
		}
	}

	for (const uint8_t *p = Entity (pControl, 0); p != 0 && pFormat->nFeatures < TUSBAudioFormat::MaxFeatures;
	     p = Entity (pControl, p))
	{
		if (p[2] != FeatureUnit || p[0] < 6 || !Reached[p[3]])
		{
			continue;
		}

		// 1.0: a bit for each control, in bytes as many as p[5] says. 2.0: two bits, 3 if it can be set
		const unsigned nSize = pFormat->bVersion2 ? 4 : p[5];
		const unsigned nAt = pFormat->bVersion2 ? 5 : 6;
		uint8_t nMute = 0, nVolume = 0;
		for (unsigned c = 0; c <= 2 && nSize > 0 && nAt + (c + 1) * nSize <= p[0]; c++)
		{
			const unsigned nControls = p[nAt + c * nSize];
			nMute |= (pFormat->bVersion2 ? (nControls & 3) == 3 : (nControls & 1) != 0) << c;
			nVolume |= (pFormat->bVersion2 ? (nControls & 12) == 12 : (nControls & 2) != 0) << c;
		}
		pFormat->Feature[pFormat->nFeatures++] = { p[3], nMute, nVolume };
	}
}

const uint8_t *CUSBAudioDescriptors::FindEntity (const TUSBAudioFormat &rFormat, uint8_t nID, uint8_t nType,
						 uint8_t nLastType) const
{
	const uint8_t *pControl = ControlInterface (rFormat.nInterface);
	for (const uint8_t *p = pControl != 0 ? Entity (pControl, 0) : 0; p != 0; p = Entity (pControl, p))
	{
		if (p[3] == nID && p[2] >= nType && p[2] <= nLastType)
		{
			return p;
		}
	}
	return 0;
}

uint8_t CUSBAudioDescriptors::TerminalClock (const TUSBAudioFormat &rFormat) const
{
	const uint8_t *p = FindEntity (rFormat, rFormat.nTerminal, InputTerminal, InputTerminal);
	return p != 0 && p[0] >= 8 ? p[7] : 0;
}

unsigned CUSBAudioDescriptors::ClockSources (const TUSBAudioFormat &rFormat, uint8_t nClock,
					     const uint8_t **ppSource) const
{
	const uint8_t *p = FindEntity (rFormat, nClock, ClockSource2, ClockMultiplier2);
	if (p == 0 || p[2] == ClockSource2)
	{
		return 0;
	}
	const unsigned nCount = p[2] == ClockSelector2 ? p[4] : 1;
	*ppSource = p + (p[2] == ClockSelector2 ? 5 : 4);
	return *ppSource + nCount <= p + p[0] ? nCount : 0;
}
