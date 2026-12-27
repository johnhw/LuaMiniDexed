// The devices of plug-test.cpp, each a well behaved one until a test says
// otherwise; and what the application does with them.
#pragma once
#include "world.h"
#include <circle/devicenameservice.h>
#include <circle/logger.h>
#include <circle/netdevice.h>
#include <circle/usb/usbgamepad.h>
#include <circle/usb/usbkeyboard.h>
#include <circle/usb/usbmidi.h>
#include <circle/usb/xhcidevice.h>

inline TBytes operator+ (TBytes a, const TBytes &b) { a.insert (a.end (), b.begin (), b.end ()); return a; }

// ---- MIDI: In is sent to the Pi, a packet a transfer; Out is what came from it
struct TMIDI { TDevice *pDevice; std::deque<TBytes> In; TBytes Out; };

inline void AddMIDI (TMIDI *m, int nIn, int nOut)
{
	m->pDevice->Endpoint[nIn].Transfer = [m] (u8 *p, int)
	{
		if (m->In.empty ()) return (int) NAK;
		TBytes Packet = m->In.front ();
		m->In.pop_front ();
		memcpy (p, Packet.data (), Packet.size ());
		return (int) Packet.size ();
	};
	m->pDevice->Endpoint[nOut].Transfer = [m] (u8 *p, int n) { m->Out.insert (m->Out.end (), p, p + n); return n; };
}

inline TBytes MIDIInterface (u8 nNumber, u8 nIn, u8 nOut, int nPacket)
{
	u8 nLow = nPacket, nHigh = nPacket >> 8;
	return { 9, 4, nNumber, 0, 2, 1, 3, 0, 0, 7, 0x24, 1, 0, 1, 7, 0, 7, 5, nIn, 2, nLow, nHigh, 0, 5, 0x25, 1, 1, 1,
		 7, 5, nOut, 2, nLow, nHigh, 0, 5, 0x25, 1, 1, 1 };
}

inline TMIDI *NewMIDI (TUSBSpeed Speed = USBSpeedFull)
{
	TMIDI *m = new TMIDI;
	const TBytes AudioControl = { 9, 4, 0, 0, 0, 1, 1, 0, 0, 9, 0x24, 1, 0, 1, 9, 0, 1, 1 };
	m->pDevice = NewDevice (Speed, 0x1234, 0x5678, AudioControl + MIDIInterface (1, 0x81, 0x02, Speed == USBSpeedHigh ? 512 : 64), 2);
	AddMIDI (m, 0x81, 0x02);
	return m;
}

// ---- a PC keyboard: s_uchKey is down, 0 none; reported when it changes, and each 0.5 s
static u8 s_uchKey = 0;

inline TDevice *NewKeyboard (int nInterfaces = 1)
{
	TBytes Interfaces;
	for (u8 i = 0; i < nInterfaces; i++)
	{
		Interfaces = Interfaces + TBytes { 9, 4, i, 0, 1, 3, 1, 1, 0, 9, 0x21, 0x11, 1, 0, 1, 0x22, 63, 0,
						   7, 5, (u8) (0x81 + i), 3, 8, 0, 10 };
	}
	TDevice *d = NewDevice (USBSpeedLow, 0x046D, 0xC31C, Interfaces, nInterfaces);
	for (int i = 0; i < nInterfaces; i++)
	{
		int *pLast = new int (-1);
		u64 *pAt = new u64 (0);
		d->Endpoint[0x81 + i].Transfer = [pLast, pAt] (u8 *p, int)
		{
			if (*pLast == s_uchKey && g_Now - *pAt < 500000) return (int) NAK;
			*pLast = s_uchKey;
			*pAt = g_Now;
			memset (p, 0, 8);
			p[2] = s_uchKey;
			return 8;
		};
	}
	return d;
}

// ---- a game controller: four axes of a byte and 16 buttons, 50 reports a second
inline TBytes PadReport (void)
{
	return { 5, 1, 9, 5, 0xA1, 1, 0x15, 0, 0x26, 0xFF, 0, 0x75, 8, 0x95, 4, 9, 0x30, 9, 0x31, 9, 0x32, 9, 0x35, 0x81, 2,
		 5, 9, 0x19, 1, 0x29, 16, 0x15, 0, 0x25, 1, 0x75, 1, 0x95, 16, 0x81, 2, 0xC0 };
}

inline TDevice *NewPad (const TBytes &Report, int nSize = 6, int nVendor = 0x79, int nProduct = 6, u8 nClass = 3)
{
	u8 nLow = Report.size (), nHigh = Report.size () >> 8;
	TDevice *d = NewDevice (USBSpeedFull, nVendor, nProduct,
				{ 9, 4, 0, 0, 2, nClass, 0, 0, 0, 9, 0x21, 0x11, 1, 0, 1, 0x22, nLow, nHigh,
				  7, 5, 0x81, 3, 64, 0, 4, 7, 5, 0x02, 3, 64, 0, 4 }, 1);
	d->Control = [Report] (const TSetupData &S, u8 *p)
	{
		if (S.bmRequestType != 0x81 || S.bRequest != 6 || S.wValue >> 8 != 0x22) return (int) NAK;
		int n = std::min ((int) Report.size (), (int) S.wLength);
		memcpy (p, Report.data (), n);
		return n;
	};
	u64 *pAt = new u64 (0);
	d->Endpoint[0x81].Transfer = [nSize, pAt] (u8 *p, int)
	{
		if (g_Now - *pAt < 20000) return (int) NAK;
		*pAt = g_Now;
		for (int i = 0; i < nSize; i++) p[i] = rand ();
		return nSize;
	};
	d->Endpoint[0x02].Transfer = [] (u8 *, int n) { return n; };
	return d;
}

// ---- a drive (SCSI over bulk): what is written can be read
struct TDisk
{
	std::map<u32, TBytes> Sectors;
	TBytes Reply;
	u32 nTag = 0, nBlock = 0;
	enum { Command, Status, Writing } State = Command;
};

inline void AddDisk (TDevice *d, int nIn, int nOut)
{
	TDisk *k = new TDisk;
	TBytes &Boot = k->Sectors[0];		// a partition table of one FAT32
	Boot.resize (512);
	Boot[0x1BE + 4] = 0x0C; Boot[0x1BE + 9] = 8; Boot[0x1BE + 13] = 0xFF; Boot[510] = 0x55; Boot[511] = 0xAA;
	auto Own = d->Control;
	d->Control = [k, Own] (const TSetupData &S, u8 *p)
	{
		const bool bReset = S.bmRequestType == 0x21 && S.bRequest == 0xFF;
		if (bReset || (S.bmRequestType == 0 && S.bRequest == 9)) { k->State = TDisk::Command; k->Reply.clear (); }
		return bReset ? 0 : Own ? Own (S, p) : (int) NAK;
	};
	d->Endpoint[nOut].Transfer = [k] (u8 *p, int n)
	{
		if (k->State == TDisk::Writing)
		{
			for (int i = 0; i < n / 512; i++) k->Sectors[k->nBlock + i].assign (p + i * 512, p + i * 512 + 512);
			k->State = TDisk::Status;
			return n;
		}
		if (k->State != TDisk::Command || n != 31 || memcmp (p, "USBC", 4) != 0) return (int) Stall;
		memcpy (&k->nTag, p + 4, 4);
		const u8 *c = p + 15;
		k->nBlock = c[2] << 24 | c[3] << 16 | c[4] << 8 | c[5];
		k->Reply.clear ();
		k->State = TDisk::Status;
		switch (c[0])
		{
		case 0x12: k->Reply.assign (36, ' '); k->Reply[0] = 0; break;		// INQUIRY
		case 0x25: k->Reply = { 0, 0x0F, 0xFF, 0xFF, 0, 0, 2, 0 }; break;	// READ CAPACITY
		case 0x03: k->Reply.assign (18, 0); break;				// REQUEST SENSE
		case 0x2A: k->State = TDisk::Writing; break;
		case 0x28:
			for (int i = 0; i < (c[7] << 8 | c[8]); i++)
			{
				TBytes &Sector = k->Sectors[k->nBlock + i];
				Sector.resize (512);
				k->Reply = k->Reply + Sector;
			}
			break;
		}
		return n;
	};
	d->Endpoint[nIn].Transfer = [k] (u8 *p, int n)
	{
		if (k->State != TDisk::Status) return (int) NAK;
		if (!k->Reply.empty ())
		{
			n = std::min (n, (int) k->Reply.size ());
			memcpy (p, k->Reply.data (), n);
			k->Reply.erase (k->Reply.begin (), k->Reply.begin () + n);
			return n;
		}
		memset (p, 0, 13);
		memcpy (p, "USBS", 4);
		memcpy (p + 4, &k->nTag, 4);
		k->State = TDisk::Command;
		return 13;
	};
}

inline TBytes DiskInterface (u8 nNumber, u8 nIn, u8 nOut)
{
	return { 9, 4, nNumber, 0, 2, 8, 6, 0x50, 0, 7, 5, nIn, 2, 0, 2, 0, 7, 5, nOut, 2, 0, 2, 0 };
}

inline TDevice *NewDisk (TUSBSpeed Speed = USBSpeedHigh)
{
	TDevice *d = NewDevice (Speed, 0x0781, 0x5567, DiskInterface (0, 0x81, 0x02), 1);
	AddDisk (d, 0x81, 0x02);
	return d;
}

// ---- a network adapter (RTL8152's CDC): a frame every other time
inline TDevice *NewNet (void)
{
	TDevice *d = NewDevice (USBSpeedHigh, 0x0BDA, 0x8152,
				{ 9, 4, 0, 0, 1, 2, 6, 0, 0, 13, 0x24, 15, 3, 0, 0, 0, 0, 0xEA, 5, 0, 0, 0, 7, 5, 0x83, 3, 8, 0, 8,
				  9, 4, 1, 0, 0, 10, 0, 0, 0, 9, 4, 1, 1, 2, 10, 0, 0, 0, 7, 5, 0x81, 2, 0, 2, 0, 7, 5, 2, 2, 0, 2, 0 }, 2);
	d->Strings[3] = "001122334455";
	d->Endpoint[0x81].Transfer = [] (u8 *p, int) { if (rand () % 2) return (int) NAK; memset (p, 1, 60); return 60; };
	d->Endpoint[0x02].Transfer = [] (u8 *, int n) { return n; };
	d->Endpoint[0x83].Transfer = [] (u8 *, int) { return (int) NAK; };
	return d;
}

// ---- the application: the main loop, and as much of midikeyboard.cpp, gamepad.cpp
// and pckeyboard.cpp as talks to the stack
class CApp
{
public:
	CApp (void) : m_pHub (NewHub (4))
	{
		s_pApp = this;
		PlugRoot (0, m_pHub);
	}

	void Start (void)
	{
		m_pUSB = new CXHCIDevice (&m_Interrupt, CTimer::Get (), TRUE);
		assert (m_pUSB->Initialize ());
	}

	void Pass (void)
	{
		u64 Begin = g_Now;
		if (m_pUSB->UpdatePlugAndPlay ())
		{
			for (int i = 0; i < 4; i++)
			{
				if (Find ("umidi", i, m_pMIDI[i]))
				{
					m_pMIDI[i]->RegisterPacketHandler (Packet, 0);
					m_pMIDI[i]->SetAllSoundOffOnUSBError (TRUE);
					m_pMIDI[i]->RegisterRemovedHandler (Gone<CUSBMIDIDevice>, &m_pMIDI[i]);
				}
				if (Find ("upad", i, m_pPad[i]))
				{
					m_pPad[i]->RegisterStatusHandler (PadReport);
					m_pPad[i]->RegisterRemovedHandler (Gone<CUSBGamePadDevice>, &m_pPad[i]);
				}
				if (Find ("ukbd", i, m_pKeyboard[i]))
				{
					m_pKeyboard[i]->RegisterKeyStatusHandlerRaw (Keys);
					m_pKeyboard[i]->RegisterRemovedHandler (Gone<CUSBKeyboardDevice>, &m_pKeyboard[i]);
				}
			}
		}
		if (m_bSend && m_pMIDI[0])
		{
			static const u8 Note[3] = { 0x90, 60, 100 };
			m_pMIDI[0]->SendPlainMIDI (0, Note, sizeof Note);
		}
		m_Longest = std::max (m_Longest, g_Now - Begin);
		CScheduler::Get ()->Yield ();
		Step (150);
	}

	void Run (unsigned nMs) { for (u64 End = g_Now + nMs * 1000ul; g_Now < End;) Pass (); }

	TDevice *m_pHub;			// four ports, as a Pi 4's
	CXHCIDevice *m_pUSB = 0;
	CUSBMIDIDevice *m_pMIDI[4] = {};
	CUSBGamePadDevice *m_pPad[4] = {};
	CUSBKeyboardDevice *m_pKeyboard[4] = {};
	bool m_bSend = false;			// a note out in each pass
	unsigned m_nNotes = 0, m_nReports = 0;	// come in
	u64 m_Longest = 0;			// a pass, us

private:
	template <class T> static bool Find (const char *pName, int n, T *&p)
	{
		return p == 0 && (p = (T *) CDeviceNameService::Get ()->GetDevice (pName, n + 1, FALSE)) != 0;
	}
	template <class T> static void Gone (CDevice *, void *p) { *(T **) p = 0; }
	static void Packet (unsigned, u8 *p, unsigned n, unsigned, void *) { if (n == 3 && p[0] == 0x90 && p[2]) s_pApp->m_nNotes++; }
	static void PadReport (unsigned, const TGamePadState *) { s_pApp->m_nReports++; }
	static void Keys (unsigned char, const unsigned char *) { s_pApp->m_nReports++; }

	CInterruptSystem m_Interrupt;
	static CApp *s_pApp;
};
inline CApp *CApp::s_pApp;

inline CDevice *Named (const char *pName, bool bBlock = false) { return CDeviceNameService::Get ()->GetDevice (pName, bBlock); }
