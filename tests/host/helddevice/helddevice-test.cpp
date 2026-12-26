// Host test of what a MIDI input holds (src/midi/mididevice.cpp, built with
// the stand-ins below for Circle and the synthesizer): when it is unplugged,
// its notes, pedals and controllers are let go, once; when it sent active
// sensing (FE) and falls silent, the same, by itself, for that cable only;
// one that never sends FE holds a note for as long as it likes.

#include <stdint.h>
#include <stddef.h>
#include <stdio.h>
#include <string>
typedef uint8_t u8;
typedef uint16_t u16;
typedef uint32_t u32;

static unsigned s_nNow = 0xFFFF0000;		// (the clock wraps in the test)
static std::string s_Heard;

struct CTimer { static unsigned GetClockTicks (void) { return s_nNow; } };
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
enum { MD_EV_BYTES = 1 };
struct CMiniDexed { void Panic (const u8 *, size_t) {} };
struct CLuaAPI
{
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

#include "midiparser.cpp"
#include "mididevice.cpp"

class CDevice : public CMIDIDevice
{
public:
	CDevice (CMiniDexed *p, const char *pName, unsigned nFlags) : CMIDIDevice (p, nFlags) { AddDevice (pName); }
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
	CDevice USB (&Synth, "umidi1", CMIDIDevice::TrackHeld);
	CDevice Net (&Synth, "udp", CMIDIDevice::TrackHeld | CMIDIDevice::Network);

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

	printf (s_nFailed == 0 ? "all ok\n" : "%d FAILED\n", s_nFailed);
	return s_nFailed != 0;
}
