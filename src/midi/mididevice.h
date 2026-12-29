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

#include <string>
#include <unordered_map>
#include <circle/types.h>
#include <circle/spinlock.h>

class CMiniDexed;
class CMIDIParser;

class CMIDIDevice
{
public:
	// nFlags, what the device needs:
	//   SendQueued  Send only queues; the device sends at task level
	//               (ProcessSend). For a transport that must not be
	//               called from the USB IRQ, where a thru route from a
	//               USB device sends from (USB, the network).
	//   TrackHeld   the notes and pedals held down are noted, so that
	//               ReleaseHeld can let go of them when the device goes
	//               (USB unplugged, an RTP-MIDI session ended, its lead
	//               pulled: ProcessSensing)
	//   Network     anyone on the network can send to it (as
	//               lua/scripts.lua's NetworkDevices)
	//   Bytes       its input is a stream of MIDI bytes, which a parser of its
	//               own (running status and a SysEx in progress are one
	//               transport's) makes messages of
	//   Keys        its input is a PC keyboard's reports, which Lua parses
	static const unsigned SendQueued = 1, TrackHeld = 2, Network = 4, Bytes = 8, Keys = 16;

	CMIDIDevice (CMiniDexed *pSynthesizer, unsigned nFlags = 0);
	virtual ~CMIDIDevice (void);

	// Sends a message (MIDI thru, Lua's midi.send): queued (SendQueued),
	// or at once through Transmit, which must then be safe in any context
	void Send (const u8 *pMessage, size_t nLength, unsigned nCable = 0);

	// Passes a message to the handler of the device with this name, as if
	// the device had received it (for the serial console and tests)
	static bool InjectMessage (const char *pDeviceName, const u8 *pMessage,
				   size_t nLength, unsigned nCable = 0);

	// Sends a message to the device with this name (MIDI thru, SysEx
	// replies). Returns false if there is no such device.
	static bool SendTo (const char *pDeviceName, const u8 *pMessage,
			    size_t nLength, unsigned nCable = 0);

	// MIDI thru: each message from the device named pFrom is sent on to
	// the device named pTo, as it arrives, but those nIgnore names
	// (ThruIgnoreClock, ThruIgnoreActiveSensing). nRoute: 0 to
	// ThruRoutes - 1; an empty name turns the route off. Set by
	// lua/midi.lua (at boot and at run time; CConfig gives it to
	// lua/config.lua, as platform.ThruRoutes).
	static const unsigned ThruRoutes = 32;
	static const unsigned ThruIgnoreClock = 1, ThruIgnoreActiveSensing = 2;
	static void SetThru (unsigned nRoute, const char *pFrom, const char *pTo, unsigned nIgnore);

	// Passes raw input (MIDI bytes, a key report) to the device with this
	// name, as if its transport had received it (for tests). Returns false
	// if there is no such device.
	static bool InjectRaw (const char *pDeviceName, const u8 *pData, size_t nLength);

	// Lets go of what the device with this name holds (ReleaseHeld): its
	// link is down (the network's: lua/net.lua). False if there is none.
	static bool ReleaseDevice (const char *pDeviceName);

	// Passes a transport packet (a USB MIDI packet's bytes) on a cable to
	// the device with this name (for tests). Returns false if there is no
	// such device or it has no packets.
	static bool InjectPacket (const char *pDeviceName, const u8 *pData, size_t nLength,
				  unsigned nCable);

	// The reset SysEx from a Network device is taken only if
	// lua.script_sysex_network allows (scripts.lua)
	static volatile bool s_bNetworkReset;	// SHARED: Lua sets it, any input reads; guard: atomic

	// Whether SysEx is taken at all (boot.mode; set before a device starts).
	// If not, it goes nowhere, by a thru route neither: but for the reboot
	// into a mode, the way back
	static void SetSysEx (bool bOn)		{ s_bSysEx = bOn; }

protected:
	void MIDIMessageHandler (const u8 *pMessage, size_t nLength, unsigned nCable = 0);
	void AddDevice (const char *pDeviceName);
	const char *GetDeviceName (void) const { return m_DeviceName.c_str (); }

	// Raw input of the transport (Bytes, Keys). A message made of bytes goes to
	// HandleParsed. InputLost: bytes are missing or wrong, or the sender is another. What is
	// held is let go, and the parser waits for a status byte
	void HandleRaw (const u8 *pData, size_t nLength);
	virtual void HandleParsed (const u8 *pMessage, size_t nLength)	{ MIDIMessageHandler (pMessage, nLength); }
	void InputLost (void);
	virtual bool HandlePacket (const u8 *pData, size_t nLength, unsigned nCable) { return false; }

	// Sends one message on the transport: at task level with SendQueued,
	// else from Send in its caller's context
	virtual void Transmit (const u8 *pMessage, size_t nLength, unsigned nCable) {}

	// SendQueued: sends a message from nDone on, or a piece of it, and
	// returns how much of it is done (nLength: all, or it is given up; nDone: the
	// device takes no more now, and the pass ends).
	// For a transport that waits for a slow device: the main loop goes on
	// between the pieces.
	virtual size_t TransmitPart (const u8 *pMessage, size_t nLength, size_t nDone, unsigned nCable)
	{
		Transmit (pMessage, nLength, nCable);
		return nLength;
	}

	// SendQueued: sends what is queued, for nMaxUs at most (the rest next
	// time). Task level only.
	void ProcessSend (unsigned nMaxUs);

	// TrackHeld: a note off and a pedal up for each held down, and the
	// controllers it moved at rest, as if the device had sent them. nCables:
	// a bit each. IRQ safe.
	void ReleaseHeld (u16 nCables = 0xFFFF);

	// TrackHeld: MIDI 1.0's active sensing. A sender of FE sends something
	// at least every 300 ms: once a cable had one, silence on it for longer
	// means its lead was pulled, and what it holds is let go. One that never
	// sends FE is left alone. Task level, called often, and after what has
	// come in was read (else the main loop held up looks like silence).
	void ProcessSensing (void);

	// Bytes have come on a cable, a whole message or not: a bank dump on a
	// serial line takes 1.3 s, and is a sign of life all along. In the
	// context of the parser.
	void StillThere (unsigned nCable = 0);

private:
	void NoteHeld (const u8 *pMessage, size_t nLength, unsigned nCable);

	static void TraceHex (const u8 *pMessage, size_t nLength,
			      char *pBuffer, size_t nSize);

private:
	CMiniDexed *m_pSynthesizer;
	const unsigned m_nFlags;
	CMIDIParser *m_pParser;		// null without Bytes

	std::string m_DeviceName;
	unsigned m_nEventDevice;	// device id in the Lua event queue

	// Messages waiting to be sent (SendQueued): a ring of [cable, length
	// low, length high, bytes...]
	static const unsigned SendRingSize = 32768;
	// SHARED: tasks and USB's interrupt add (Send), a task takes (ProcessSend); guard: lock m_SendLock
	u8 *m_pSendRing;		// null without SendQueued
	unsigned m_nSendIn;		// where Send writes next
	unsigned m_nSendOut;		// where ProcessSend reads next
	unsigned m_nSendDropped;	// messages that did not fit
	CSpinLock m_SendLock;

	u8 *m_pSendBuffer;		// the message being sent (ProcessSend)
	size_t m_nSendLength;		// its length, 0: none
	size_t m_nSendDone;		// what of it was sent
	unsigned m_nSendCable;

	// What the device holds down (TrackHeld), by cable and channel: the
	// notes (a bit each) and the pedals (Pedals' bits)
	static const unsigned MaxCables = 16, Channels = 16;
	static const u8 Pedals[4];		// CC 64, 66, 67, 69
	struct TController { u8 uchCC, uchRest; };
	static const TController Controllers[4];	// CC 1, 2, 4, 11, and their values at rest
	static const u8 MovedBend = 0x10, MovedPressure = 0x20;
	// SHARED: the handler writes (USB's: its interrupt), and a task as it lets all go; guard: irq off
	struct THeld
	{
		u32 Notes[MaxCables][Channels][128 / 32];
		u8 Pedals[MaxCables][Channels];
		u8 Moved[MaxCables][Channels];	// not at rest: Controllers' bits, MovedBend, MovedPressure
		unsigned nLastTicks[MaxCables];	// the last message (kept if nSensing has the cable)
		volatile u16 nSensing;		// the cables that sent an FE (a bit each)
	};
	THeld *m_pHeld;			// null without TrackHeld

	typedef std::unordered_map<std::string, CMIDIDevice *> TDeviceMap;
	// SHARED: a task adds a network device, USB's interrupt looks one up (thru); guard: irq off
	static TDeviceMap s_DeviceMap;


	static bool s_bSysEx;

	static const unsigned ThruNameSize = 20;
	// SHARED: Lua sets the routes, USB's interrupt reads them; guard: irq off
	static char s_ThruFrom[ThruRoutes][ThruNameSize];
	static char s_ThruTo[ThruRoutes][ThruNameSize];
	static unsigned s_ThruIgnore[ThruRoutes];
};

#endif
