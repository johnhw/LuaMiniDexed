//
// bluetooth.h: BLE MIDI on the Pi's own Bluetooth chip (the setting bluetooth.midi; only with make BLE=1)
//
// One task does all of it: asks the chip what it is, gives it its firmware, and then runs NimBLE. Lua says when, finds the
// firmware's file and tells the user (lua/bluetooth.lua). Whatever fails ends it: the chip is made silent, what was held is
// let go, and it is not tried again by itself. The reasons for how it is built: notes/ble.md.
//
#ifndef _ble_bluetooth_h
#define _ble_bluetooth_h

#include "mididevice.h"
#include "lua_support/luaapi.h"
#include "blemidi.h"
#include "h4.h"
#include <circle/sched/task.h>
#include <circle/types.h>

class CBTUART;

// The MIDI device "ble". There from the first start on, so that a thru route to it can be kept
class CBLEMIDIDevice : public CMIDIDevice
{
public:
	CBLEMIDIDevice (CMiniDexed *pSynthesizer);

	void Received (const u8 *pPacket, size_t nLength);
	void Poll (void);			// sends what waits
	void Ended (void);			// nobody is connected: what was held is let go

private:
	size_t TransmitPart (const u8 *pMessage, size_t nLength, size_t nDone, unsigned nCable) override;

	CBLEMIDIReader m_Reader;
};

// (all of it on core 0, by its own task and the main loop's natives, which never run at once)
class CBluetooth : protected CTask
{
public:
	enum TState { Off, Asking, WantsFirmware, Loading, Advertising, Connected, Stopped };

	static bool Start (CMiniDexed *pSynthesizer, const char *pName, unsigned nSteps);
	static bool SetFirmware (const u8 *pData, unsigned nLength);
	static void Stop (const char *pWhy);
	static void GetInfo (md_ble_info *pInfo);
	static void Goodbye (void);

	void Run (void) override;

	// For the port (npl.h) and the services (service.h)
	void Pump (void);
	void Send (unsigned nType, const u8 *pData, unsigned nLength);
	void Linked (bool bUp);
	void Received (const u8 *pPacket, size_t nLength);
	static size_t Listening (void);		// the longest packet to send; 0: nobody is there
	bool SendMIDI (const u8 *pPacket, size_t nLength);
	void GaveUp (const char *pFile, int nLine) __attribute__ ((noreturn));

	static CBluetooth *Get (void)	{ return s_pThis; }

private:
	CBluetooth (CMiniDexed *pSynthesizer);

	void Steps (void);
	bool Fail (const char *pFormat, ...)	// the reason, if there is none yet; false
		__attribute__ ((format (printf, 2, 3)));
	void Silence (void);
	bool Command (u16 nOpcode, const u8 *pParams = 0, unsigned nParams = 0, unsigned nTimeoutMs = 1000);
	bool Reset (void);
	bool Ask (void);
	bool Load (void);
	bool SetRate (unsigned nBaud);
	void SetAddress (void);
	void Serve (void);

	static CBluetooth *s_pThis;		// (never deleted: it waits for the next start)

	CBLEMIDIDevice m_Device;
	CH4Reader m_Reader;
	CBTUART *m_pUART;			// null: the chip is not in use
	bool m_bWanted;				// to be started
	bool m_bStop;				// to be stopped
	bool m_bBroken;				// NimBLE gave up: not again before the next start of the Pi
	bool m_bNoLine;				// the chip takes nothing any more
	bool m_bFast;				// the line is at Baud, not FirstBaud
	unsigned m_nSteps;
	char m_Name[32];
	u8 *m_pFirmware;			// (ours; null: none yet)
	unsigned m_nFirmware;
	unsigned m_nLastPacket;			// us
	u8 m_Answer[260];			// the last event: code, length, ...
	md_ble_info m_Info;
};

#endif
