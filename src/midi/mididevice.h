//
// mididevice.h
//
// MiniDexed - Dexed FM synthesizer for bare metal Raspberry Pi
// Copyright (C) 2022  The MiniDexed Team
//
// Original author of this class:
//	R. Stange <rsta2@o2online.de>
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
#ifndef _mididevice_h
#define _mididevice_h

#include "config.h"
#include <string>
#include <unordered_map>
#include <circle/types.h>
#include <circle/spinlock.h>

#define MAX_DX7_SYSEX_LENGTH 4104
#define MAX_MIDI_MESSAGE MAX_DX7_SYSEX_LENGTH

class CMiniDexed;

class CMIDIDevice
{
public:
	enum TChannel
	{
		Channels = 16,
		OmniMode = Channels,
		Disabled,
		ChannelUnknown
	};

public:
	CMIDIDevice (CMiniDexed *pSynthesizer, CConfig *pConfig);
	virtual ~CMIDIDevice (void);

	void SetChannel (u8 ucChannel, unsigned nTG);
	u8 GetChannel (unsigned nTG) const;

	virtual void Send (const u8 *pMessage, size_t nLength, unsigned nCable = 0) {}
	const std::string& GetDeviceName() const { return m_DeviceName; }

	// Passes a message to the handler of the device with this name, as if
	// the device had received it (for the serial console and tests)
	static bool InjectMessage (const char *pDeviceName, const u8 *pMessage,
				   size_t nLength, unsigned nCable = 0);

	// Sends a message to the device with this name (MIDI thru, SysEx
	// replies). Returns false if there is no such device.
	static bool SendTo (const char *pDeviceName, const u8 *pMessage,
			    size_t nLength, unsigned nCable = 0);

	// MIDI thru: each message from the device named pFrom is sent on to
	// the device named pTo, as it arrives. nRoute: 0 to ThruRoutes - 1;
	// an empty name turns the route off. Set by lua/midi.lua (at boot and
	// at run time; CConfig gives it to lua/config.lua, as platform.ThruRoutes).
	static const unsigned ThruRoutes = 8;
	static void SetThru (unsigned nRoute, const char *pFrom, const char *pTo);

	// Passes raw input (MIDI bytes, a key report) to the device with this
	// name, as if its transport had received it (for tests). Returns false
	// if there is no such device.
	static bool InjectRaw (const char *pDeviceName, const u8 *pData, size_t nLength);

	// Passes a transport packet (a USB MIDI packet's bytes) on a cable to
	// the device with this name (for tests). Returns false if there is no
	// such device or it has no packets.
	static bool InjectPacket (const char *pDeviceName, const u8 *pData, size_t nLength,
				  unsigned nCable);

protected:
	void MIDIMessageHandler (const u8 *pMessage, size_t nLength, unsigned nCable = 0);
	void AddDevice (const char *pDeviceName);

	// Raw input of the transport (nKind: MD_EV_BYTES or MD_EV_KEYS). MIDI
	// bytes go to ParseRaw, which passes the messages to
	// MIDIMessageHandler; Lua parses key reports.
	void HandleRaw (unsigned nKind, const u8 *pData, size_t nLength);
	virtual void ParseRaw (const u8 *pData, size_t nLength) {}
	virtual unsigned GetRawKind (void) const { return 0; }
	virtual bool HandlePacket (const u8 *pData, size_t nLength, unsigned nCable) { return false; }

private:
	static void TraceHex (const u8 *pMessage, size_t nLength,
			      char *pBuffer, size_t nSize);

	void HandlePanic (const u8 *pMessage, size_t nLength);
	void ResetControllers (unsigned nTG);

private:
	CMiniDexed *m_pSynthesizer;
	CConfig *m_pConfig;

	u8 m_ChannelMap[CConfig::AllToneGenerators];	// for the panics

	std::string m_DeviceName;
	unsigned m_nEventDevice;	// device id in the Lua event queue

	typedef std::unordered_map<std::string, CMIDIDevice *> TDeviceMap;
	static TDeviceMap s_DeviceMap;

	static const unsigned ThruNameSize = 20;
	static char s_ThruFrom[ThruRoutes][ThruNameSize];
	static char s_ThruTo[ThruRoutes][ThruNameSize];

	CSpinLock m_MIDISpinLock;
};

#endif
