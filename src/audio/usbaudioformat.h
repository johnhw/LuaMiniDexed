//
// usbaudioformat.h
//
// What a USB audio interface says of its output, read from its
// configuration descriptor (USB Audio Class 1.0 and 2.0): which alternate
// setting to use, its endpoints, its clock and its volume controls.
//
// Bytes in, a struct out: no USB, no memory taken. What a device says is
// never believed: each descriptor must fit in the configuration and be long
// enough for what is read of it, and whatever is wrong is refused, with a
// reason. The host test xhci has real devices' descriptors, and thousands
// with bytes changed (notes/usb-audio.md).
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
#ifndef _usbaudioformat_h
#define _usbaudioformat_h

#include <stdint.h>

struct TUSBAudioFormat
{
	bool bVersion2;			// Audio Class 2.0
	uint8_t nControlInterface;	// where its clocks and units are asked
	uint8_t nInterface, nAlternate;
	uint8_t nTerminal;		// the sound comes in to the device here

	uint8_t nChannels;		// (ours go to the first two)
	uint8_t nBytes;			// a sample's: 2, 3 or 4
	uint8_t nBits;			// of these, the upper ones that count

	enum TSync : uint8_t { SyncNone, SyncAsynchronous, SyncAdaptive, SyncSynchronous } Sync;
	const uint8_t *pDataEndpoint;	// their descriptors
	const uint8_t *pFeedbackEndpoint;	// 0: none
	unsigned nPacketRate;		// packets a second
	unsigned nMaxFrames;		// most frames in one

	bool bRateControl;		// 1.0: its rate can be set (at the endpoint)
	bool bOneRate;			// 1.0: it has no other

	// The volume and mute controls that the sound passes through: a bit for each
	// channel that has one, 0 the master
	static const unsigned MaxFeatures = 4;
	struct { uint8_t nUnit, nMute, nVolume; } Feature[MaxFeatures];
	unsigned nFeatures;
};

class CUSBAudioDescriptors
{
public:
	// The configuration descriptor, whole
	CUSBAudioDescriptors (const uint8_t *pConfig, unsigned nLength, bool bHighSpeed, unsigned nVendor);

	// The best alternate setting of an AudioStreaming interface for a stereo output
	// at nRate: 24 bits before 16, two channels before more. 0, or why there is none;
	// "" if it is no output at all
	const char *FindOutput (unsigned nInterface, unsigned nRate, TUSBAudioFormat *pFormat) const;

	// The first alternate setting that an interface has
	unsigned FirstAlternate (unsigned nInterface) const;

	// 2.0: the clock entity that the format's terminal runs by (0: none). And what one
	// runs by itself: 0 sources for a clock source, one for a multiplier, or a
	// selector's, one of which it has chosen
	uint8_t TerminalClock (const TUSBAudioFormat &rFormat) const;
	unsigned ClockSources (const TUSBAudioFormat &rFormat, uint8_t nClock, const uint8_t **ppSource) const;

private:
	// The descriptor at p, 0 if there is none that fits
	const uint8_t *At (const uint8_t *p) const;
	const uint8_t *Next (const uint8_t *p) const	{ return At (p + p[0]); }
	// The class's own (of 5 bytes and more) under an interface's descriptor: the first,
	// then the one after pLast
	const uint8_t *Entity (const uint8_t *pInterface, const uint8_t *pLast) const;
	// The one with this ID, of the subtypes from nType to nLastType
	const uint8_t *FindEntity (const TUSBAudioFormat &rFormat, uint8_t nID, uint8_t nType, uint8_t nLastType) const;
	const uint8_t *ControlInterface (uint8_t nInterface) const;

	// How near a setting comes to what we need (usbaudioformat.cpp has the words)
	enum TFit { FitNoOutput, FitNoFormat, FitNoRate, FitNoPackets, Fits };
	TFit ReadAlternate (const uint8_t *pInterface, unsigned nRate, TUSBAudioFormat *pFormat) const;
	void FindFeatures (TUSBAudioFormat *pFormat) const;

private:
	const uint8_t *m_pConfig;
	const uint8_t *m_pEnd;
	bool m_bHighSpeed;
	unsigned m_nVendor;
};

#endif
