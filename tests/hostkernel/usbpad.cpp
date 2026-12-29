// usbpad.cpp: a wired Xbox 360 game pad in the simulated Pi's USB port (HOST_PANEL: panel.cpp). Circle's own driver
// for it, compiled, reads the 20-byte reports made up here, and src/midi/gamepad.cpp finds the pad and reads it, as
// on a Pi. What is not real is below the driver: the USB device, its requests and what is sent to it.
//
// The console has a command for it (this kernel's only), so a person, a pipe, telnet and a test's .cmd file all
// work it the same way:
//
//   pad on | off         plugged in; pulled out, whatever is held
//   pad NAME...          each button in turn, pressed for 60 ms (gamepad.lua's names: a, up, lb, guide, lt, ...)
//   pad +NAME | -NAME    pressed and held; let go:  pad +y up -y
//   pad NAME=VALUE       a stick (left_x left_y right_x right_y: -1 to 1, right and up +) or a trigger (lt rt: 0 to 1)
//
// It returns at once, and the pad does each 20 ms after the last: "wait" for what comes of it. Its lights and its
// rumble are said on the terminal. HOST_PAD=1 in the environment: plugged in at the start (and after a reboot, as it was).
//
// Licence: GPL 3, as MiniDexed. Ours.
#include "host.h"
#include "luaengine.h"
#include <circle/usb/usbdevice.h>
#include <circle/usb/usbgamepadxbox360.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// ------------------------------------------------------------- what is below the driver
static TUSBDeviceDescriptor s_Descriptor;		// (all that gamepad.cpp asks of the device)
static u64 s_Device[64];				// (a CUSBDevice, of which nothing is read)
const TUSBDeviceDescriptor *CUSBDevice::GetDeviceDescriptor (void) const { return &s_Descriptor; }
CUSBFunction::CUSBFunction (CUSBFunction *) : m_pDevice ((CUSBDevice *) s_Device), m_pConfigParser (0), m_pInterfaceDesc (0) {}
CUSBFunction::~CUSBFunction (void) {}
CUSBDevice *CUSBFunction::GetDevice (void) const { return m_pDevice; }
CUSBHIDDevice::CUSBHIDDevice (CUSBFunction *p, unsigned) : CUSBFunction (p) {}
CUSBHIDDevice::~CUSBHIDDevice (void) {}
boolean CUSBHIDDevice::ConfigureHID (unsigned, boolean) { return TRUE; }
boolean CUSBHIDDevice::StartRequest (void) { return TRUE; }
void CUSBHIDDevice::ReleaseAll (void) {}
boolean CUSBHIDDevice::SendToEndpointOut (const void *pBuffer, unsigned, unsigned)
{
	const u8 *p = (const u8 *) pBuffer;
	if (p[0] == 1) printf ("game pad: light %u\n", p[2] ? p[2] - 5 : 0);
	else printf ("game pad: rumble %s\n", p[3] ? "high" : p[4] ? "low" : "off");
	return TRUE;
}

// ------------------------------------------------------------- the pad
// Its controls: the buttons by their bit in the report, then the axes in its order. A button is down from 0.5 on
static const char *const Names[] = { "up", "down", "left", "right", "start", "back", "l3", "r3", "lb", "rb", "guide", "",
	"a", "b", "x", "y", "lt", "rt", "left_x", "left_y", "right_x", "right_y" };
static const unsigned Triggers = 16, Sticks = 18, Controls = sizeof Names / sizeof Names[0], Plug = Controls;
static float s_Now[Controls];
struct TChange { u64 nAt; unsigned nControl; float fValue; };
static TChange s_Changes[256];				// (in time: nRead is the next)
static unsigned s_nRead = 0, s_nWritten = 0;
static bool s_bPlugged = false;				// (once all of them are done)
static bool s_bWanted = false, s_bReport = false;	// (plugged in, from the next pass on; a report is due)
static CUSBGamePadXbox360Device *s_pPad = 0;

static void Report (void)
{
	struct __attribute__ ((packed)) { u16 nHeader, nButtons; u8 Trigger[2]; s16 Axis[4]; u8 Unused[6]; } R = { 0x1400 };
	for (unsigned i = 0; i < Triggers; i++) if (s_Now[i] >= 0.5f) R.nButtons |= 1 << i;
	for (unsigned i = 0; i < 2; i++) R.Trigger[i] = (u8) (s_Now[Triggers + i] * 255 + 0.5f);
	for (unsigned i = 0; i < 4; i++) R.Axis[i] = (s16) (s_Now[Sticks + i] * 32767);
	s_pPad->ReportHandler ((const u8 *) &R, sizeof R);
}

void PadTick (u64 nNow)
{
	for (; s_nRead != s_nWritten && s_Changes[s_nRead % 256].nAt <= nNow; s_nRead++)
	{
		const TChange &C = s_Changes[s_nRead % 256];
		if (C.nControl == Plug) s_bWanted = C.fValue != 0;
		else { s_Now[C.nControl] = C.fValue; s_bReport = true; }
	}
	if (s_bReport && s_pPad != 0 && s_pPad->m_pStatusHandler != 0) { s_bReport = false; Report (); }
}

bool PadPlugged (void)
{
	if (s_bWanted == (s_pPad != 0)) return false;
	setenv ("HOST_PAD", s_bWanted ? "1" : "", 1);
	memset (s_Now, 0, sizeof s_Now);		// (nobody holds what lies there)
	s_bReport = false;
	if (!s_bWanted) { delete s_pPad; s_pPad = 0; return true; }
	s_Descriptor.idVendor = 0x045E;
	s_Descriptor.idProduct = 0x028E;
	s_pPad = new CUSBGamePadXbox360Device (0);
	return s_pPad->Configure ();
}

// The command's words, each put in its time. What is wrong with them, or 0 (then none is done)
static const char *PadCommand (const char *pWords)
{
	static char Why[160];
	TChange New[sizeof s_Changes / sizeof s_Changes[0]];
	unsigned nNew = 0;
	u64 nAt = s_nRead != s_nWritten ? s_Changes[(s_nWritten - 1) % 256].nAt + 20000 : HostNow ();
	char Word[32];
	bool bIn = s_bPlugged;
	for (int n; sscanf (pWords, " %31s%n", Word, &n) == 1; pWords += n)
	{
		char *pName = Word + (*Word == '+' || *Word == '-'), *pEnd = 0;
		char *pValue = strchr (pName, '=');
		if (pValue) *pValue++ = '\0';
		float fValue = pValue ? strtof (pValue, &pEnd) : 1;
		unsigned i = 0;
		while (i < Controls && (!*Names[i] || strcmp (Names[i], pName))) i++;
		bool bPlug = i == Controls && pName == Word && !pValue && (!strcmp (Word, "on") || !strcmp (Word, "off"));
		if ((i == Controls && !bPlug) || (pValue && (pEnd == pValue || *pEnd || !(fValue >= (i < Sticks ? 0 : -1) && fValue <= 1))))
		{
			snprintf (Why, sizeof Why, "%s: not on, off, a button (+ held, - let go), a stick (=-1 to 1) or a trigger (=0 to 1)", Word);
			return Why;
		}
		if (bPlug) bIn = Word[1] == 'n';
		else if (!bIn) return "it is not plugged in (pad on)";
		if (nNew + 2 > 256 - (s_nWritten - s_nRead)) return "too much at once";
		if (bPlug) New[nNew++] = { nAt, Plug, (float) bIn };
		else if (pValue || pName != Word) New[nNew++] = { nAt, i, *Word == '-' ? 0 : fValue };
		else { New[nNew++] = { nAt, i, 1 }; nAt += 60000; New[nNew++] = { nAt, i, 0 }; }
		nAt += 20000;
	}
	if (nNew == 0) return bIn ? "it is plugged in" : "it is not plugged in (pad on)";
	for (unsigned i = 0; i < nNew; i++) s_Changes[s_nWritten++ % 256] = New[i];
	s_bPlugged = bIn;
	return 0;
}

void PadCommandAdd (CLuaEngine *pLua)
{
	static bool bFirst = true;
	const char *p = getenv ("HOST_PAD");
	if (bFirst) s_bWanted = s_bPlugged = p && *p && strcmp (p, "0");
	bFirst = false;
	char Code[512];
	snprintf (Code, sizeof Code, "local ffi = require 'ffi'\n"
		"local pad = ffi.cast('const char *(*)(const char *)', %luULL)\n"
		"require('console').add('pad', function(_, words)\n"
		"  local why = pad(words)\n"
		"  if why ~= nil then return nil, ffi.string(why) end\n"
		"end, 'on|off|[+|-]BUTTON|AXIS=VALUE ...', 'the simulated game pad (tests/hostkernel/usbpad.cpp)')\n", (unsigned long) PadCommand);
	pLua->RunString (Code, "=usbpad");
}
