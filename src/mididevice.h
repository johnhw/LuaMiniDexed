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
#include "userinterface.h"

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
	CMIDIDevice (CMiniDexed *pSynthesizer, CConfig *pConfig, CUserInterface *pUI);
	virtual ~CMIDIDevice (void);

	void SetChannel (u8 ucChannel, unsigned nTG);
	u8 GetChannel (unsigned nTG) const;

	virtual void Send (const u8 *pMessage, size_t nLength, unsigned nCable = 0) {}
	// Change signature to specify device name
	void SendSystemExclusiveVoice(uint8_t nVoice, const std::string& deviceName, unsigned nCable, uint8_t nTG);
	const std::string& GetDeviceName() const { return m_DeviceName; }

	// Passes a message to the handler of the device with this name, as if
	// the device had received it (for the serial console and tests)
	static bool InjectMessage (const char *pDeviceName, const u8 *pMessage,
				   size_t nLength, unsigned nCable = 0);

	// Sends a message to the device with this name (MIDI thru, SysEx
	// replies). Returns false if there is no such device.
	static bool SendTo (const char *pDeviceName, const u8 *pMessage,
			    size_t nLength, unsigned nCable = 0);

	// The channel a TG had before it was set to omni (for Omni Off), as
	// recorded by CMiniDexed::SetMIDIChannel
	static void SetPreviousChannel (unsigned nTG, u8 ucChannel);
	static u8 GetPreviousChannel (unsigned nTG);

	// Passes raw input (MIDI bytes, a key report) to the device with this
	// name, as if its transport had received it (for tests). Returns false
	// if there is no such device.
	static bool InjectRaw (const char *pDeviceName, const u8 *pData, size_t nLength);

protected:
	void MIDIMessageHandler (const u8 *pMessage, size_t nLength, unsigned nCable = 0);
	void AddDevice (const char *pDeviceName);

	// Raw input of the transport (nKind: MD_EV_BYTES or MD_EV_KEYS). Lua
	// parses it if the device is routed so (MD_ROUTE_RAW), else ParseRaw.
	// The parsed messages go to MIDIMessageHandler.
	void HandleRaw (unsigned nKind, const u8 *pData, size_t nLength);
	virtual void ParseRaw (const u8 *pData, size_t nLength) {}
	virtual unsigned GetRawKind (void) const { return 0; }
	void HandleSystemExclusive(const uint8_t* pMessage, const size_t nLength, const unsigned nCable, const uint8_t nTG);

private:
	static void TraceHex (const u8 *pMessage, size_t nLength,
			      char *pBuffer, size_t nSize);

	bool HandleMIDISystemCC(const u8 ucCC, const u8 ucCCval);

private:
	CMiniDexed *m_pSynthesizer;
	CConfig *m_pConfig;
	CUserInterface *m_pUI;

	u8 m_ChannelMap[CConfig::AllToneGenerators];
	static u8 s_PreviousChannelMap[CConfig::AllToneGenerators]; // Store previous channels for OMNI OFF restore
	
	unsigned m_nMIDISystemCCVol;
	unsigned m_nMIDISystemCCPan;
	unsigned m_nMIDISystemCCDetune;
	u32	 m_MIDISystemCCBitmap[4]; // to allow for 128 bit entries
	unsigned m_nMIDIGlobalExpression;

	std::string m_DeviceName;
	unsigned m_nEventDevice;	// device id in the Lua event queue

	typedef std::unordered_map<std::string, CMIDIDevice *> TDeviceMap;
	static TDeviceMap s_DeviceMap;

	CSpinLock m_MIDISpinLock;
};

#endif
