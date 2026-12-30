// Host test of what a MIDI input holds (src/midi/mididevice.cpp, built with
// the stand-ins below for Circle and the synthesizer): when it is unplugged,
// its notes, pedals and controllers are let go, once; when it sent active
// sensing (FE) and falls silent, the same, by itself, for that cable only;
// one that never sends FE holds a note for as long as it likes. And what is
// sent to a USB device (src/midi/midikeyboard.cpp): each message whole and in
// order, a long SysEx in pieces, so that a slow one does not hold the caller. And the same of the
// serial port (src/midi/serialmididevice.cpp), whose UART takes what its ring has room for.

#include <stdint.h>
#include <stddef.h>
#include <stdio.h>
#include <stdarg.h>
#include <assert.h>
#include <string.h>
#include <string>
#include <vector>
typedef uint8_t u8;
typedef uint16_t u16;
typedef uint32_t u32;
typedef uint64_t u64;
typedef bool boolean;
#define TRUE true
#define FALSE false

static unsigned s_nNow = 0xFFFF0000;		// (the clock wraps in the test)
static std::string s_Heard;

struct CTimer
{
	static unsigned GetClockTicks (void) { return s_nNow; }
	static u64 GetClockTicks64 (void) { return s_nNow; }
};
struct CSpinLock { CSpinLock (unsigned) {} void Acquire (void) {} void Release (void) {} };
#define IRQ_LEVEL 1
static void EnterCritical (unsigned = IRQ_LEVEL) {}
static void LeaveCritical (void) {}
#define LOGMODULE(name)
#define LOGNOTE(...) do {} while (0)
#define LOGWARN(...) do {} while (0)
struct CMIDILED { static void Trigger (void) {} };
struct CBootMode { enum TMode { Normal, ReadOnly, Unknown }; };
struct CLuaEngine
{
	static CLuaEngine *Get (void) { return 0; }
	void RequestReset (bool) {}
	void RequestReboot (CBootMode::TMode) {}
};
enum { TraceMIDI = 1 };
static unsigned g_nTraceMask = 0;
static void TraceWrite (unsigned, const char *, ...) {}
enum { MD_EV_KEYS = 2 };
struct CMiniDexed { void Panic (const u8 *, size_t) {} };
static std::string s_Product;				// what the last USB device to come was called
struct CLuaAPI
{
	static void SetDeviceProduct (const char *pName, const char *pProduct)
	{
		s_Product = std::string (pName) + " " + pProduct;
	}
	static unsigned RegisterDevice (const char *) { return 0; }
	static void PushRaw (unsigned, unsigned, const u8 *, size_t) {}
	static void PushMIDI (unsigned, const u8 *p, size_t n, unsigned nCable)
	{
		char Hex[8];
		snprintf (Hex, sizeof Hex, "%u:", nCable);
		s_Heard += Hex;
		for (size_t i = 0; i < n; i++)
		{
			snprintf (Hex, sizeof Hex, "%02X", p[i]);
			s_Heard += Hex;
		}
		s_Heard += ' ';
	}
};

// A USB device: takes nPerMs bytes of MIDI a ms, the caller waiting, as an
// interface to a DIN socket does
struct CDevice { enum TProperty { PropertyProduct }; };
struct CString
{
	char Text[32];
	template <typename... T> void Format (const char *p, T... a) { snprintf (Text, sizeof Text, p, a...); }
	operator const char * (void) const { return Text; }
};
struct CUSBMIDIDevice
{
	unsigned nPerMs = 3;
	bool bFails = false;
	std::vector<u8> Got;				// the packets' MIDI bytes
	unsigned nCables = 0;

	bool SendEventPackets (const u8 *p, unsigned n)
	{
		if (bFails)
		{
			s_nNow += 3000000;
			return false;
		}
		assert (n % 4 == 0);
		for (unsigned i = 0; i < n; i += 4)
		{
			unsigned nKind = p[i] & 15, nBytes = nKind == 5 ? 1 : nKind == 6 ? 2 : 3;
			Got.insert (Got.end (), p + i + 1, p + i + 1 + nBytes);
			nCables |= 1 << (p[i] >> 4);
			s_nNow += nBytes * 1000 / nPerMs;
		}
		return true;
	}
	bool SendPlainMIDI (unsigned nCable, const u8 *p, unsigned n)
	{
		if (bFails)
		{
			s_nNow += 3000000;
			return false;
		}
		Got.insert (Got.end (), p, p + n);
		nCables |= 1 << nCable;
		s_nNow += n * 1000 / nPerMs;
		return true;
	}
	bool RecoverHalted (void) { return false; }
	const char *GetProperty (CDevice::TProperty) const { return "Keystation 49"; }
	void RegisterPacketHandler (void (*) (unsigned, u8 *, unsigned, unsigned, void *), void *) {}
	void SetAllSoundOffOnUSBError (bool) {}
	void RegisterRemovedHandler (void (*) (CDevice *, void *), void *) {}
};
static CUSBMIDIDevice s_USB;
struct CDeviceNameService
{
	static CDeviceNameService *Get (void) { static CDeviceNameService s; return &s; }
	void *GetDevice (const char *p, bool) { return strcmp (p, "ttyS1") != 0 ? &s_USB : 0; }
};

// The UART: a ring that takes nFree bytes now
class CInterruptSystem;
#define SERIAL_OPTION_ONLCR 1
#define CLOCK_ID_UART 0
struct CMachineInfo
{
	static CMachineInfo *Get (void) { static CMachineInfo s; return &s; }
	unsigned GetClockRate (int) { return 48000000; }
};
struct CConfig { unsigned GetMIDIBaudRate (void) { return 31250; } };
struct CSerialDevice
{
	unsigned nFree = 0;
	std::vector<u8> Got;
	std::vector<int> In;				// bytes, or errors (below 0)
	CSerialDevice (CInterruptSystem *, bool, unsigned);
	bool Initialize (unsigned) { return true; }
	unsigned GetOptions (void) { return 0; }
	void SetOptions (unsigned) {}
	int Write (const void *p, size_t n)
	{
		if (n > nFree) n = nFree;
		nFree -= n;
		Got.insert (Got.end (), (const u8 *) p, (const u8 *) p + n);
		return n;
	}
	int Read (void *p, size_t)
	{
		if (In.empty ()) return 0;
		int n = In.front ();
		In.erase (In.begin ());
		*(u8 *) p = n;
		return n < 0 ? n : 1;
	}
};
static CSerialDevice *s_pUART;
CSerialDevice::CSerialDevice (CInterruptSystem *, bool, unsigned) { s_pUART = this; }

#include "midiparser.cpp"
#include "mididevice.cpp"
#undef LOGMODULE
#define LOGMODULE(name)
#include "midikeyboard.cpp"
#undef LOGMODULE
#define LOGMODULE(name)
#define LOGDBG(...) do {} while (0)
#include "serialmididevice.cpp"

class CInput : public CMIDIDevice
{
public:
	CInput (CMiniDexed *p, const char *pName, unsigned nFlags) : CMIDIDevice (p, nFlags) { AddDevice (pName); }
	void In (unsigned nCable, u8 a, int b = -1, int c = -1)
	{
		u8 Message[3] = { a, (u8) b, (u8) c };
		MIDIMessageHandler (Message, b < 0 ? 1 : c < 0 ? 2 : 3, nCable);
	}
	// The main loop, for so many ms, and what it let go
	std::string Wait (unsigned nMs)
	{
		s_Heard.clear ();
		for (unsigned i = 0; i < nMs; i++)
		{
			s_nNow += 1000;
			ProcessSensing ();
		}
		return s_Heard;
	}
};

static int s_nFailed = 0;
static void Is (const std::string &Got, const char *pWant, const char *pWhat)
{
	bool bOK = Got == pWant;
	printf ("%s: %s\n", bOK ? "ok" : "FAILED", pWhat);
	if (!bOK)
	{
		printf ("  got  %s\n  want %s\n", Got.c_str (), pWant);
		s_nFailed++;
	}
}

int main (void)
{
	CMiniDexed Synth;
	CInput USB (&Synth, "umidi1", CMIDIDevice::TrackHeld);
	CInput Net (&Synth, "udp", CMIDIDevice::TrackHeld | CMIDIDevice::Network);

	auto Gone = [&] (const char *pName)
	{
		s_Heard.clear ();
		CMIDIDevice::ReleaseDevice (pName);
		return s_Heard;
	};

	USB.In (0, 0x90, 0, 100);
	USB.In (0, 0x90, 60, 100);
	USB.In (0, 0x90, 61, 100);
	USB.In (0, 0x90, 61, 0);
	USB.In (3, 0x9F, 127, 1);
	USB.In (0, 0xB0, 64, 127);
	USB.In (0, 0xB0, 11, 0);
	USB.In (0, 0xB0, 1, 5);
	USB.In (0, 0xB0, 2, 5);
	USB.In (0, 0xB0, 4, 5);
	USB.In (0, 0xB0, 4, 0);
	USB.In (0, 0xD0, 70);
	USB.In (0, 0xE0, 0, 0x50);
	Is (Gone ("umidi1"),
	    "0:800000 0:803C00 0:B04000 0:B00100 0:B00200 0:B00B7F 0:E00040 0:D000 3:8F7F00 ",
	    "unplugged: the notes, pedals and controllers it left are let go");
	Is (Gone ("umidi1"), "", "... once");
	USB.In (0, 0xB0, 11, 0);
	USB.In (0, 0xB0, 11, 127);
	USB.In (0, 0xD0, 70);
	USB.In (0, 0xD0, 0);
	Is (Gone ("umidi1"), "", "controllers back at rest: nothing");

	USB.In (0, 0x90, 60, 100);
	Is (USB.Wait (100000), "", "no active sensing: a note held for 100 s stays");

	const u8 FE = 0xFE;
	CMIDIDevice::InjectMessage ("umidi1", &FE, 1, 0);
	Is (USB.Wait (10000), "", "an FE from the console or a script is not the device's");

	// active sensing on cable 1; the note on cable 0 is another keyboard's
	USB.In (1, 0xFE);
	USB.In (1, 0x90, 62, 100);
	std::string Heard;
	for (int i = 0; i < 100; i++)
	{
		USB.In (1, 0xFE);
		Heard += USB.Wait (300);
	}
	Is (Heard, "", "an FE every 300 ms: held");
	for (int i = 0; i < 20; i++)
	{
		USB.In (1, 0xB0, 1, 0);
		Heard += USB.Wait (300);
	}
	Is (Heard, "", "any message will do for it");
	USB.In (1, 0xFE);
	Is (USB.Wait (400), "", "silent for 400 ms: held");
	Is (USB.Wait (200), "1:803E00 ", "for 600 ms: let go, that cable's only");
	USB.In (1, 0x90, 62, 100);
	Is (USB.Wait (10000), "", "then not until the next FE");
	Is (Gone ("umidi1"), "0:803C00 1:803E00 ", "unplugged: the rest");

	Net.In (0, 0xFE);
	Net.In (0, 0x90, 60, 100);
	Is (Net.Wait (1200), "", "the network: a gap of 1.2 s is its own");
	Is (Net.Wait (600), "0:803C00 ", "... 1.8 s is not");

	// a bank dump from a DIN socket is no message until its end
	CMIDIKeyboard Keyboard (&Synth, 1);
	auto Bytes = [&] (std::vector<u8> Data) { CMIDIDevice::InjectPacket ("umidi2", Data.data (), Data.size (), 0); };
	Bytes ({ 0xFE });
	Bytes ({ 0x90, 60, 100 });
	Bytes ({ 0xF0, 0x43, 0 });
	s_Heard.clear ();
	for (unsigned i = 0; i < 1300; i++)
	{
		Bytes ({ 1, 2, 3 });
		s_nNow += 1000;
		Keyboard.Process (false);
	}
	Is (s_Heard, "", "1.3 s in the middle of a SysEx: what is held stays");
	for (unsigned i = 0; i < 600; i++)
	{
		s_nNow += 1000;
		Keyboard.Process (false);
	}
	Is (s_Heard, "0:803C00 ", "... then silence: let go");

	// ---- sending
	Keyboard.Process (true);
	Is (s_Product, "umidi2 Keystation 49", "a USB device's own name, as it comes");
	std::vector<u8> Want;
	unsigned nWorst = 0;
	auto Drain = [&] (void)
	{
		nWorst = 0;
		for (unsigned i = 0; i < 5000; i++)
		{
			unsigned nStart = s_nNow;
			Keyboard.Process (false);
			if (s_nNow - nStart > nWorst) nWorst = s_nNow - nStart;
			s_nNow += 100;
		}
	};
	for (unsigned nSize : std::vector<unsigned> { 2, 3, 11, 12, 13, 14, 15, 24, 25, 26, 1000, 4104 })
	{
		std::vector<u8> SysEx (nSize);
		SysEx[0] = 0xF0;
		for (unsigned i = 1; i < nSize; i++) SysEx[i] = i * 7 & 0x7F;
		SysEx[nSize - 1] = 0xF7;
		Keyboard.Send (SysEx.data (), nSize, 2);
		Want.insert (Want.end (), SysEx.begin (), SysEx.end ());
		const u8 Note[3] = { 0x90, 60, 100 };
		Keyboard.Send (Note, 3, 2);
		Want.insert (Want.end (), Note, Note + 3);
	}
	Drain ();
	Is (s_USB.Got == Want && s_USB.nCables == 4 ? "all" : "not all", "all",
	    "SysEx of 2 to 4104 bytes and notes between: whole, in order, on their cable");
	Is (nWorst <= 8000 ? "ok" : std::to_string (nWorst), "ok",
	    "... and to a DIN socket 8 ms a pass at most");
	s_USB.bFails = true;
	std::vector<u8> Dump (4104, 1);
	Dump.front () = 0xF0;
	Dump.back () = 0xF7;
	unsigned nBefore = s_nNow;
	for (unsigned i = 0; i < 5; i++) Keyboard.Send (Dump.data (), Dump.size (), 0);
	Drain ();
	Is (s_nNow - nBefore < 5000000 ? "once" : "again", "once", "a device that takes nothing: waited for once");

	// ---- the serial port
	CConfig Config;
	CSerialMIDIDevice Serial (&Synth, 0, &Config);
	Want.clear ();
	auto Queue = [&] (size_t nSize)
	{
		std::vector<u8> SysEx (nSize, 0x11);
		SysEx.front () = 0xF0;
		SysEx.back () = 0xF7;
		Serial.Send (SysEx.data (), nSize);
		const u8 Note[3] = { 0x90, 60, 100 };
		Serial.Send (Note, 3);
		if (Want.size () + nSize + 3 > 30000) return;	// (the ring is full: whole messages are lost)
		Want.insert (Want.end (), SysEx.begin (), SysEx.end ());
		Want.insert (Want.end (), Note, Note + 3);
	};
	for (unsigned i = 0; i < 5; i++) Queue (4104), Queue (7);
	Serial.Process ();
	Is (s_pUART->Got.empty () ? "none" : "some", "none", "the UART's ring is full: the pass ends");
	for (unsigned i = 0; i < 2000; i++)
	{
		s_pUART->nFree = i % 40;
		Serial.Process ();
	}
	Is (s_pUART->Got == Want ? "all" : "not all", "all", "serial: whole and in order, as the UART takes it");
	s_pUART->Got.clear ();
	for (unsigned i = 0; i < 12; i++) Queue (4104);
	s_pUART->nFree = 1000000;
	for (unsigned i = 0; i < 20; i++) Serial.Process ();
	unsigned nStarts = 0, nEnds = 0;
	for (u8 b : s_pUART->Got) nStarts += b == 0xF0, nEnds += b == 0xF7;
	Is (nStarts == 7 && nEnds == 7 ? "whole" : std::to_string (nStarts), "whole", "... more than it can hold: whole messages are lost");
	s_Heard.clear ();
	s_pUART->In = { 0x90, 60, 100, 61, -1, 0x90, 62, 100, 0xFF };
	Serial.Process ();
	Is (s_Heard, "0:903C64 0:903E64 0:803C00 0:803E00 ", "a byte lost: what is held is let go; one FF is noise");
	s_Heard.clear ();
	s_pUART->In = { 70, 100, 0xFF };
	Serial.Process ();
	Is (s_Heard, "0:FF ", "... no running status after it; and a second FF is a reset");

	printf (s_nFailed == 0 ? "all ok\n" : "%d FAILED\n", s_nFailed);
	return s_nFailed != 0;
}
