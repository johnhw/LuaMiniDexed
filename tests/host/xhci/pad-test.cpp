// plug-test.cpp's scenes of the game pads, a scene for each kind and way: plugged in, what the driver sends to start it, each
// button alone, sticks, triggers, the D-pad, let go, pulled out with a button down.
//
// THE BYTES ARE FROM DOCUMENTS, NOT FROM A PAD: nobody here has had a real one. What the reports hold, and what a pad waits for,
// is as Linux (xpad.c, hid-sony.c, hid-playstation.c, hid-nintendo.c) and SDL (src/joystick/hidapi) read it; the descriptors as
// GP2040-CE has them (a DualSense's: nondebug/dualsense). The rest: partsnotincluded.com (Xbox 360), dekuNukem's
// Nintendo_Switch_Reverse_Engineering. So a scene shows that the driver does what these say, no more.
#include "scenes.h"

struct TPad
{
	TDevice *pDevice;
	std::deque<TBytes> In;			// what it will send, a report a transfer
	std::vector<TBytes> Out;		// what came from the driver
	std::function<void (const TBytes &)> Got;	// what it does at each
	std::function<TBytes (void)> Stream;	// what it sends by itself, each 8 ms (none: empty)
	u64 At = 0;
};

static TPad *New (int nVendor, int nProduct, const TBytes &Interfaces, int nInterfaces, u8 nIn, u8 nOut, TBytes Report = {})
{
	TPad *p = new TPad;
	TDevice *d = p->pDevice = NewDevice (USBSpeedFull, nVendor, nProduct, Interfaces, nInterfaces);
	d->Endpoint[nIn].Transfer = [p] (u8 *pTo, int)
	{
		TBytes Next;
		if (!p->In.empty ()) { Next = p->In.front (); p->In.pop_front (); }
		else if (p->Stream && g_Now - p->At >= 8000) { p->At = g_Now; Next = p->Stream (); }
		if (Next.empty ()) return (int) NAK;
		memcpy (pTo, Next.data (), Next.size ());
		return (int) Next.size ();
	};
	d->Endpoint[nOut].Transfer = [p] (u8 *pFrom, int n)
	{
		p->Out.push_back (TBytes (pFrom, pFrom + n));
		if (p->Got) p->Got (p->Out.back ());
		return n;
	};
	d->Control = [Report] (const TSetupData &S, u8 *pTo)	// (its HID report descriptor)
	{
		if (S.bmRequestType != 0x81 || S.bRequest != 6 || S.wValue >> 8 != 0x22) return (int) NAK;
		int n = std::min ((int) Report.size (), (int) S.wLength);
		memcpy (pTo, Report.data (), n);
		return n;
	};
	return p;
}

static TBytes HID (u8 nNumber, const TBytes &Report, u8 nIn, u8 nOut)
{
	u8 nLow = Report.size (), nHigh = Report.size () >> 8;
	return { 9, 4, nNumber, 0, 2, 3, 0, 0, 0, 9, 0x21, 0x11, 1, 0, 1, 0x22, nLow, nHigh,
		 7, 5, nIn, 3, 64, 0, 4, 7, 5, nOut, 3, 64, 0, 4 };
}

static CApp *Begin (TPad *p)
{
	new CDeviceNameService;
	CApp *a = new CApp;
	a->Start ();
	a->Run (300);
	Plug (a->m_pHub, 1, p->pDevice);
	a->Run (1500);
	CHECK (a->m_pPad[0], "the pad is found");
	if (!a->m_pPad[0]) _exit (1);
	return a;
}

static const TGamePadState &Now (CApp *a) { return *a->m_pPad[0]->GetInitialState (); }

// A report sent, and what the driver makes of its buttons
static unsigned Buttons (CApp *a, TPad *p, const TBytes &Report)
{
	p->In.push_back (Report);
	a->Run (30);
	return Now (a).buttons;
}

// Each button by itself: a report at rest with that bit changed
struct TButton { u8 nByte, nMask; unsigned nButton; };
static void Each (CApp *a, TPad *p, const TBytes &Rest, const std::vector<TButton> &List)
{
	for (const TButton &B : List)
	{
		TBytes Report = Rest;
		Report[B.nByte] ^= B.nMask;
		unsigned n = Buttons (a, p, Report);
		CHECK (n == B.nButton, "byte %u, bit %02X: %X, not %X", B.nByte, B.nMask, n, B.nButton);
	}
	CHECK (Buttons (a, p, Rest) == 0, "let go");
}

// Those of a report changed that are not buttons, and the axes then
static void Axes (CApp *a, TPad *p, TBytes Report, const std::vector<std::pair<int, u8>> &Changes, const std::vector<int> &Want)
{
	for (auto &C : Changes) Report[C.first] = C.second;
	Buttons (a, p, Report);
	for (size_t i = 0; i < Want.size (); i++)
	{
		CHECK (Now (a).axes[i].value == Want[i], "axis %zu: %d, not %d", i, Now (a).axes[i].value, Want[i]);
	}
}

// Pulled out as a button is down
static void PullOut (CApp *a, TPad *p, const TBytes &Down)
{
	CHECK (Buttons (a, p, Down) != 0, "a button down");
	Unplug (a->m_pHub, 1);
	a->Run (1000);
	CHECK (!a->m_pPad[0] && !Named ("upad1"), "gone");
	CheckNothingLeft ();
}

static bool Is (const TPad *p, size_t i, const TBytes &Packet) { return i < p->Out.size () && p->Out[i] == Packet; }

// ---- Xbox 360, wired: byte 0 0, byte 1 the length (20)

static const std::vector<TButton> Buttons360 = {
	{ 2, 0x01, GamePadButtonUp }, { 2, 0x02, GamePadButtonDown }, { 2, 0x04, GamePadButtonLeft }, { 2, 0x08, GamePadButtonRight },
	{ 2, 0x10, GamePadButtonStart }, { 2, 0x20, GamePadButtonBack }, { 2, 0x40, GamePadButtonL3 }, { 2, 0x80, GamePadButtonR3 },
	{ 3, 0x01, GamePadButtonLB }, { 3, 0x02, GamePadButtonRB }, { 3, 0x04, GamePadButtonXbox },
	{ 3, 0x10, GamePadButtonA }, { 3, 0x20, GamePadButtonB }, { 3, 0x40, GamePadButtonX }, { 3, 0x80, GamePadButtonY } };

static void Xbox360 (int nVendor, int nProduct, int nLight)
{
	// The pad, the headset, the plug-in module, the security
	const TBytes Interfaces = {
		9, 4, 0, 0, 2, 0xFF, 0x5D, 1, 0, 0x11, 0x21, 0, 1, 1, 0x25, 0x81, 0x14, 0, 0, 0, 0, 0x13, 1, 8, 0, 0,
		7, 5, 0x81, 3, 32, 0, 4, 7, 5, 0x01, 3, 32, 0, 8,
		9, 4, 1, 0, 4, 0xFF, 0x5D, 3, 0, 0x1B, 0x21, 0, 1, 1, 1, 0x83, 0x40, 1, 4, 0x20, 0x16, 0x85, 0, 0, 0, 0, 0, 0, 0x16,
		6, 0, 0, 0, 0, 0, 0, 7, 5, 0x83, 3, 32, 0, 2, 7, 5, 4, 3, 32, 0, 4, 7, 5, 0x85, 3, 32, 0, 0x40, 7, 5, 6, 3, 32, 0, 0x10,
		9, 4, 2, 0, 1, 0xFF, 0x5D, 2, 0, 9, 0x21, 0, 1, 1, 0x22, 0x86, 3, 0, 7, 5, 0x86, 3, 32, 0, 0x10,
		9, 4, 3, 0, 0, 0xFF, 0xFD, 0x13, 4, 6, 0x41, 0, 1, 1, 3 };
	TPad *p = New (nVendor, nProduct, Interfaces, 4, 0x81, 0x01);
	p->pDevice->DeviceDesc[12] = 0x14;		// (its version, 1.14: an 8BitDo receiver's 1.00 is another thing)
	const bool bOther = nVendor != 0x45E;		// (another maker's: it sends nothing until it was asked this)
	bool bAsked = false;
	p->pDevice->Control = [&] (const TSetupData &S, u8 *pTo)
	{
		if (S.bmRequestType != 0xC1 || S.bRequest != 1 || S.wValue != 0x100 || S.wLength != 20) return (int) NAK;
		bAsked = true;
		memset (pTo, 0, 20);
		return 20;
	};
	CApp *a = Begin (p);
	CHECK (Is (p, 0, { 1, 3, (u8) nLight }) && p->Out.size () == 1, "its first light");
	CHECK (bAsked == bOther, "asked: %d", bAsked);

	const TBytes Rest = { 0, 20, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 };
	p->In = { { 1, 3, 0x0E }, { 2, 3, 0 }, { 3, 3, 3 }, { 8, 3, 0 } };	// (its status, as it is plugged in: not the controls)
	a->Run (100);
	CHECK (a->m_nReports == 0, "%u", a->m_nReports);
	Each (a, p, Rest, Buttons360);
	Axes (a, p, Rest, {}, { 128, 127, 128, 127, 0, 0 });
	Axes (a, p, Rest, { { 6, 0xFF }, { 7, 0x7F }, { 8, 0xFF }, { 9, 0x7F }, { 10, 0 }, { 11, 0x80 }, { 12, 0 }, { 13, 0x80 },
			    { 4, 0xFF }, { 5, 100 } }, { 255, 0, 0, 255, 255, 100 });
	CHECK (Now (a).buttons == GamePadButtonLT, "LT all the way, RT a little: %X", Now (a).buttons);
	CHECK (a->m_pPad[0]->SetRumbleMode (GamePadRumbleModeHigh) && Is (p, 1, { 0, 8, 0, 0xFF, 0, 0, 0, 0 }), "the big motor");
	TBytes Down = Rest;
	Down[3] = 0x10;
	PullOut (a, p, Down);
}

// ---- Xbox 360, the wireless receiver: the pads that come and go in it

static void Receiver (int, int, int)
{
	const TBytes Interfaces = { 9, 4, 0, 0, 2, 0xFF, 0x5D, 0x81, 0, 0x14, 0x22, 0, 1, 0x13, 0x81, 0x1D, 0, 0x17, 1, 2, 8, 0x13, 1, 0xC, 0, 0xC, 1, 2, 8,
				    7, 5, 0x81, 3, 32, 0, 1, 7, 5, 0x01, 3, 32, 0, 8 };
	TPad *p = New (0x45E, 0x719, Interfaces, 1, 0x81, 0x01);
	CApp *a = Begin (p);
	CHECK (Is (p, 0, { 8, 0, 0x0F, 0xC0, 0, 0, 0, 0, 0, 0, 0, 0 }), "asked who is there");
	p->In.push_back ({ 8, 0x80 });
	a->Run (50);
	CHECK (Is (p, 1, { 0, 0, 8, 0x42, 0, 0, 0, 0, 0, 0, 0, 0 }), "its first light");
	TBytes Rest (29);				// (4 before what a wired one sends)
	Rest[1] = 1; Rest[3] = 0xF0; Rest[5] = 0x13;
	std::vector<TButton> List = Buttons360;
	for (TButton &B : List) B.nByte += 4;
	Each (a, p, Rest, List);
	Axes (a, p, Rest, { { 10, 0xFF }, { 11, 0x7F }, { 13, 0x80 }, { 8, 200 } }, { 255, 255, 128, 127, 200, 0 });
	TBytes Down = Rest;
	Down[7] = 0x10;
	CHECK (Buttons (a, p, Down) == GamePadButtonA, "A down");
	CHECK (Buttons (a, p, { 8, 0 }) == 0, "the pad switched off: A is let go");
	PullOut (a, p, Down);
}

// ---- Xbox One and Series: 20 20 number length, then the controls

static void XboxOne (int nVendor, int nProduct, int nLength)
{
	const TBytes Audio = { 0xFF, 0x47, 0xD0, 0 };
	const TBytes Interfaces = TBytes { 9, 4, 0, 0, 2, 0xFF, 0x47, 0xD0, 0, 7, 5, 0x01, 3, 64, 0, 4, 7, 5, 0x81, 3, 64, 0, 4,
			9, 4, 1, 0, 0 } + Audio + TBytes { 9, 4, 1, 1, 2 } + Audio + TBytes { 7, 5, 2, 1, 0xE4, 0, 1, 7, 5, 0x82, 1, 0x40, 0, 1,
			9, 4, 2, 0, 0 } + Audio + TBytes { 9, 4, 2, 1, 2 } + Audio + TBytes { 7, 5, 3, 2, 64, 0, 0, 7, 5, 0x83, 2, 64, 0, 0 };
	TPad *p = New (nVendor, nProduct, Interfaces, 3, 0x81, 0x01);
	p->In.push_back ({ 2, 0x20, 1, 0x1C, 0, 0, 0, 0, 0, 0, 0, 0, 0x5E, 4, 0xDD, 2, 1, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 });
	CApp *a = Begin (p);

	// Power on; a One S that Bluetooth had last: once more, its way; its light on; "it is genuine". Each numbered
	std::vector<TBytes> Want = { { 5, 0x20, 0, 1, 0 }, { 0x0A, 0x20, 0, 3, 0, 1, 0x14 }, { 6, 0x20, 0, 2, 1, 0 } };
	if (nProduct == 0x2EA || nProduct == 0xB00) Want.insert (Want.begin () + 1, { 5, 0x20, 0, 0x0F, 6 });
	for (size_t i = 0; i < Want.size (); i++) { Want[i][2] = i; CHECK (Is (p, i, Want[i]), "to start it: %zu", i); }
	CHECK (p->Out.size () == Want.size (), "%zu", p->Out.size ());

	TBytes Rest (nLength);
	Rest[0] = 0x20; Rest[3] = nLength - 4;
	p->In.push_back ({ 3, 0x20, 4, 4, 0x80, 0, 0, 0 });		// (it says now and then that it is there)
	Each (a, p, Rest, { { 4, 0x04, GamePadButtonStart }, { 4, 0x08, GamePadButtonBack }, { 4, 0x10, GamePadButtonA },
		{ 4, 0x20, GamePadButtonB }, { 4, 0x40, GamePadButtonX }, { 4, 0x80, GamePadButtonY }, { 5, 0x01, GamePadButtonUp },
		{ 5, 0x02, GamePadButtonDown }, { 5, 0x04, GamePadButtonLeft }, { 5, 0x08, GamePadButtonRight }, { 5, 0x10, GamePadButtonLB },
		{ 5, 0x20, GamePadButtonRB }, { 5, 0x40, GamePadButtonL3 }, { 5, 0x80, GamePadButtonR3 } });
	CHECK (a->m_nReports == 15, "%u: nothing else is one", a->m_nReports);
	Axes (a, p, Rest, {}, { 128, 127, 128, 127, 0, 0 });
	Axes (a, p, Rest, { { 10, 0 }, { 11, 0x80 }, { 12, 0xFF }, { 13, 0x7F }, { 14, 0xFF }, { 15, 0x7F }, { 16, 0 }, { 17, 0x80 },
			    { 6, 0xFF }, { 7, 3 }, { 8, 0 }, { 9, 1 } }, { 0, 0, 255, 255, 255, 64 });
	CHECK (Now (a).buttons == GamePadButtonLT, "LT all the way, RT a little: %X", Now (a).buttons);

	// The Xbox button: a packet of its own, answered by its number, and held on while others come
	Buttons (a, p, Rest);
	p->Out.clear ();
	CHECK (Buttons (a, p, { 7, 0x30, 9, 2, 1, 0x5B }) == GamePadButtonXbox, "the Xbox button");
	CHECK (Is (p, 0, { 1, 0x20, 9, 9, 0, 7, 0x20, 2, 0, 0, 0, 0, 0 }), "it is answered");
	TBytes Down = Rest;
	Down[4] = 0x10;
	CHECK (Buttons (a, p, Down) == (GamePadButtonXbox | GamePadButtonA), "with A: %X", Now (a).buttons);
	Buttons (a, p, Rest);
	CHECK (Buttons (a, p, { 7, 0x30, 10, 2, 0, 0x5B }) == 0, "let go");
	PullOut (a, p, Down);
}

// ---- PlayStation 3: turned on by a feature report; its lights by an output report

static void PS3 (int, int, int)
{
	const TBytes Tail = { 0x75, 8, 0x95, 0x30, 9, 1, 0xB1, 2, 0xC0 };
	const TBytes Report = TBytes { 5, 1, 9, 4, 0xA1, 1, 0xA1, 2, 0x85, 1, 0x75, 8, 0x95, 1, 0x15, 0, 0x26, 0xFF, 0, 0x81, 3, 0x75, 1, 0x95, 0x13,
		0x15, 0, 0x25, 1, 0x35, 0, 0x45, 1, 5, 9, 0x19, 1, 0x29, 0x13, 0x81, 2, 0x75, 1, 0x95, 0x0D, 6, 0, 0xFF, 0x81, 3,
		0x15, 0, 0x26, 0xFF, 0, 5, 1, 9, 1, 0xA1, 0, 0x75, 8, 0x95, 4, 0x35, 0, 0x46, 0xFF, 0, 9, 0x30, 9, 0x31, 9, 0x32, 9, 0x35, 0x81, 2, 0xC0,
		5, 1, 0x75, 8, 0x95, 0x27, 9, 1, 0x81, 2, 0x75, 8, 0x95, 0x30, 9, 1, 0x91, 2 } + Tail + TBytes { 0xA1, 2, 0x85, 2 } + Tail
		+ TBytes { 0xA1, 2, 0x85, 0xEE } + Tail + TBytes { 0xA1, 2, 0x85, 0xEF } + Tail + TBytes { 0xC0 };
	CHECK (Report.size () == 148, "%zu", Report.size ());
	TPad *p = New (0x54C, 0x268, HID (0, Report, 0x81, 0x02), 1, 0x81, 0x02, Report);
	bool bOn = false;
	TBytes Lights;
	auto Own = p->pDevice->Control;
	p->pDevice->Control = [&, Own] (const TSetupData &S, u8 *pData)
	{
		if (S.bmRequestType != 0x21 || S.bRequest != 9) return Own (S, pData);
		if (S.wValue == 0x3F4) bOn = S.wLength == 4 && memcmp (pData, "\x42\x0C\0", 4) == 0;
		if (S.wValue == 0x201) Lights.assign (pData, pData + S.wLength);
		return 0;
	};
	CApp *a = Begin (p);
	CHECK (bOn, "turned on");
	CHECK (Lights.size () == 48 && Lights[9] == 2, "its first light");

	TBytes Rest (49);
	Rest[0] = 1;
	for (int i = 6; i < 10; i++) Rest[i] = 0x80;
	Each (a, p, Rest, { { 2, 0x01, GamePadButtonSelect }, { 2, 0x02, GamePadButtonL3 }, { 2, 0x04, GamePadButtonR3 }, { 2, 0x08, GamePadButtonStart },
		{ 2, 0x10, GamePadButtonUp }, { 2, 0x20, GamePadButtonRight }, { 2, 0x40, GamePadButtonDown }, { 2, 0x80, GamePadButtonLeft },
		{ 3, 0x01, GamePadButtonL2 }, { 3, 0x02, GamePadButtonR2 }, { 3, 0x04, GamePadButtonL1 }, { 3, 0x08, GamePadButtonR1 },
		{ 3, 0x10, GamePadButtonTriangle }, { 3, 0x20, GamePadButtonCircle }, { 3, 0x40, GamePadButtonCross },
		{ 3, 0x80, GamePadButtonSquare }, { 4, 0x01, GamePadButtonPS } });
	Axes (a, p, Rest, { { 6, 255 }, { 7, 0 }, { 8, 1 }, { 9, 254 }, { 18, 200 }, { 19, 100 }, { 24, 77 } }, { 255, 0, 1, 254, 200, 100 });
	CHECK (Now (a).axes[GamePadAxisButtonCross].value == 77, "how hard Cross is pressed");
	TBytes Down = Rest;
	Down[3] = 0x40;
	PullOut (a, p, Down);
}

// ---- PlayStation 4: 64 bytes, id 1, from the start; the light bar by an output report

static void PS4 (int nProduct, int bSoundFirst, int)
{
	// (the later ones have three interfaces for sound first)
	const TBytes Sound = { 9, 4, 0, 0, 0, 1, 1, 0, 0, 9, 4, 1, 0, 0, 1, 2, 0, 0, 9, 4, 2, 0, 0, 1, 2, 0, 0 };
	const TBytes Pad = HID (bSoundFirst ? 3 : 0, TBytes (507), 0x84, 0x03);
	TPad *p = New (0x54C, nProduct, bSoundFirst ? Sound + Pad : Pad, bSoundFirst ? 4 : 1, 0x84, 0x03);
	CApp *a = Begin (p);
	CHECK (p->Out.size () == 2 && p->Out[1].size () == 32 && p->Out[1][0] == 5 && p->Out[1][1] == 7, "its light");

	TBytes Rest (64);
	Rest[0] = 1;
	for (int i = 1; i < 5; i++) Rest[i] = 0x80;
	Rest[5] = 8;
	Rest[35] = Rest[39] = 0x80;			// (no finger on the touchpad)
	static const unsigned Hat[8] = { GamePadButtonUp, GamePadButtonUp | GamePadButtonRight, GamePadButtonRight, GamePadButtonDown | GamePadButtonRight,
		GamePadButtonDown, GamePadButtonDown | GamePadButtonLeft, GamePadButtonLeft, GamePadButtonUp | GamePadButtonLeft };
	std::vector<TButton> List = { { 5, 0x10, GamePadButtonSquare }, { 5, 0x20, GamePadButtonCross }, { 5, 0x40, GamePadButtonCircle },
		{ 5, 0x80, GamePadButtonTriangle }, { 6, 0x01, GamePadButtonL1 }, { 6, 0x02, GamePadButtonR1 }, { 6, 0x04, GamePadButtonL2 },
		{ 6, 0x08, GamePadButtonR2 }, { 6, 0x10, GamePadButtonShare }, { 6, 0x20, GamePadButtonOptions }, { 6, 0x40, GamePadButtonL3 },
		{ 6, 0x80, GamePadButtonR3 }, { 7, 0x01, GamePadButtonPS }, { 7, 0x02, GamePadButtonTouchpad } };
	for (u8 i = 0; i < 8; i++) List.push_back ({ 5, (u8) (8 ^ i), Hat[i] });
	Each (a, p, Rest, List);
	Axes (a, p, Rest, { { 1, 255 }, { 2, 0 }, { 3, 1 }, { 4, 254 }, { 8, 200 }, { 9, 100 }, { 7, 0xFC } }, { 255, 0, 1, 254, 200, 100 });
	CHECK (Now (a).buttons == 0, "%X: byte 7 counts the reports, too", Now (a).buttons);
	TBytes Down = Rest;
	Down[5] = 0x28;
	PullOut (a, p, Down);
}

// ---- Switch Pro: started by a talk of its own, then 64 bytes, id 30, 12 bits an axis

enum { AsIs, SendsAlready, NoBaudrate };

static void SwitchPro (int nWay, int, int)
{
	TPad *p = New (0x57E, 0x2009, HID (0, TBytes (203), 0x81, 0x01), 1, 0x81, 0x01);
	TBytes Rest (64);
	Rest[0] = 0x30; Rest[2] = 0x91;
	Rest[7] = 0x08; Rest[8] = 0x80; Rest[10] = 0x08; Rest[11] = 0x80;	// (800, 800: the middle, more or less)
	bool bUSB = nWay == SendsAlready, bFull = false;	// (that: the Pi was started again, and the pad was not)
	p->In.push_back (TBytes { 0x81, 1, 0, 3, 1, 2, 3, 4, 5, 6 } + TBytes (54));
	p->Got = [&] (const TBytes &C)
	{
		if (C[0] == 0x80 && (C[1] == 2 || (C[1] == 3 && nWay != NoBaudrate))) p->In.push_back (TBytes { 0x81, C[1] } + TBytes (62));
		if (C[0] == 0x80 && C[1] == 4) bUSB = true;
		if (C[0] != 1 || !bUSB) return;
		if (C[10] == 3) bFull = C[11] == 0x30;
		TBytes Answer = Rest;
		Answer[0] = 0x21; Answer[13] = 0x80; Answer[14] = C[10];
		p->In.push_back (Answer);
	};
	p->Stream = [&] { return bUSB ? Rest : TBytes (); };
	if (nWay == SendsAlready) for (int i = 0; i < 3; i++) p->In.push_front (Rest);
	new CDeviceNameService;
	CApp *a = new CApp;
	a->Start ();
	a->Run (300);
	Plug (a->m_pHub, 1, p->pDevice);
	a->Run (nWay == NoBaudrate ? 5000 : 1500);
	CHECK (a->m_pPad[0], "the pad is found");
	if (!a->m_pPad[0]) return;
	CHECK (bUSB && bFull, "told to stay with USB, and to send its full reports: %d %d", bUSB, bFull);
	CHECK (p->Out.back ()[10] == 0x30 && p->Out.back ()[11] == 1, "its first light");

	p->Stream = nullptr;
	a->Run (50);
	Each (a, p, Rest, { { 3, 0x01, GamePadButtonY }, { 3, 0x02, GamePadButtonX }, { 3, 0x04, GamePadButtonB }, { 3, 0x08, GamePadButtonA },
		{ 3, 0x40, GamePadButtonR }, { 3, 0x80, GamePadButtonRZ }, { 4, 0x01, GamePadButtonMinus }, { 4, 0x02, GamePadButtonPlus },
		{ 4, 0x04, GamePadButtonR3 }, { 4, 0x08, GamePadButtonL3 }, { 4, 0x10, GamePadButtonHome }, { 4, 0x20, GamePadButtonCapture },
		{ 5, 0x01, GamePadButtonDown }, { 5, 0x02, GamePadButtonUp }, { 5, 0x04, GamePadButtonRight }, { 5, 0x08, GamePadButtonLeft },
		{ 5, 0x40, GamePadButtonL }, { 5, 0x80, GamePadButtonLZ } });
	// 3500 and 500 of 4096 are a stick's ends, as Linux has it for one whose flash it cannot read
	const auto &Ax = Now (a).axes;
	Axes (a, p, Rest, { { 6, 0xAC }, { 7, 0xCD }, { 8, 0xDA }, { 9, 0xF4 }, { 10, 0x41 }, { 11, 0x1F } },
	      { Ax[0].maximum, Ax[1].minimum, Ax[2].minimum, Ax[3].maximum });
	TBytes Down = Rest;
	Down[3] = 8;
	PullOut (a, p, Down);
}

// ---- Not known by a driver of its own: by its HID report descriptor

// PlayStation 5 DualSense: gamepad.lua's M.Maps gives these buttons and axes their names
static void DualSense (int, int, int)
{
	const TBytes Report = { 5, 1, 9, 5, 0xA1, 1, 0x85, 1, 9, 0x30, 9, 0x31, 9, 0x32, 9, 0x35, 9, 0x33, 9, 0x34, 0x15, 0, 0x26, 0xFF, 0, 0x75, 8,
		0x95, 6, 0x81, 2, 6, 0, 0xFF, 9, 0x20, 0x95, 1, 0x81, 2, 5, 1, 9, 0x39, 0x15, 0, 0x25, 7, 0x35, 0, 0x46, 0x3B, 1, 0x65, 0x14, 0x75, 4,
		0x95, 1, 0x81, 0x42, 0x65, 0, 5, 9, 0x19, 1, 0x29, 0x0F, 0x15, 0, 0x25, 1, 0x75, 1, 0x95, 0x0F, 0x81, 2, 6, 0, 0xFF, 9, 0x21, 0x95, 0x0D,
		0x81, 2, 6, 0, 0xFF, 9, 0x22, 0x15, 0, 0x26, 0xFF, 0, 0x75, 8, 0x95, 0x34, 0x81, 2, 0x85, 2, 9, 0x23, 0x95, 0x2F, 0x91, 2, 0xC0 };
	const TBytes Sound = { 9, 4, 0, 0, 0, 1, 1, 0, 0, 9, 4, 1, 0, 0, 1, 2, 0, 0, 9, 4, 2, 0, 0, 1, 2, 0, 0 };
	TPad *p = New (0x54C, 0xCE6, Sound + HID (3, Report, 0x84, 0x03), 4, 0x84, 0x03, Report);
	CApp *a = Begin (p);
	CHECK (a->m_pPad[0]->GetProperties () == 0, "no driver knows it");
	TBytes Rest (64);
	Rest[0] = 1;
	for (int i = 1; i < 5; i++) Rest[i] = 0x80;
	Rest[8] = 8;
	std::vector<TButton> List;
	for (unsigned i = 0; i < 15; i++) List.push_back ({ (u8) (8 + (i + 4) / 8), (u8) (1 << (i + 4) % 8), 1u << i });
	Each (a, p, Rest, List);
	Axes (a, p, Rest, { { 1, 255 }, { 2, 0 }, { 3, 1 }, { 4, 254 }, { 5, 200 }, { 6, 100 } }, { 255, 0, 1, 254, 200, 100 });
	for (u8 i = 0; i <= 8; i++)
	{
		TBytes Turned = Rest;
		Turned[8] = i;
		Buttons (a, p, Turned);
		CHECK (Now (a).nhats == 1 && Now (a).hats[0] == i, "the D-pad: %d", Now (a).hats[0]);
	}
	TBytes Down = Rest;
	Down[8] = 0x28;
	PullOut (a, p, Down);
}

// A pad whose hat counts from 1 (0: let go), and a report that is lost: the D-pad is let go, too
static void HatFromOne (int, int, int)
{
	const TBytes Report = { 5, 1, 9, 5, 0xA1, 1, 9, 0x39, 0x15, 1, 0x25, 8, 0x75, 4, 0x95, 1, 0x81, 0x42, 0x75, 4, 0x95, 1, 0x81, 3,
				5, 9, 0x19, 1, 0x29, 8, 0x15, 0, 0x25, 1, 0x75, 1, 0x95, 8, 0x81, 2, 0xC0 };
	TPad *p = New (0x79, 7, HID (0, Report, 0x81, 0x02), 1, 0x81, 0x02, Report);
	CApp *a = Begin (p);
	for (int i = 8; i >= 0; i--)
	{
		Buttons (a, p, { (u8) i, 0 });
		CHECK (Now (a).hats[0] == i - 1, "%d: %d", i, Now (a).hats[0]);
	}
	Buttons (a, p, { 1, 1 });
	CHECK (Now (a).hats[0] == 0 && Now (a).buttons == 1, "up and a button");
	g_Fault = [&] (TDevice *d) { return d == p->pDevice ? (int) Error : 0; };
	p->In.push_back ({ 0, 0 });
	a->Run (50);
	g_Fault = nullptr;
	CHECK (Now (a).hats[0] == 8 && Now (a).buttons == 0, "%d %X: both let go", Now (a).hats[0], Now (a).buttons);
	a->Run (1000);
	PullOut (a, p, { 0, 1 });
}

void PadScenes (std::vector<TRun> &Runs)
{
	Runs.push_back ({ "pad: Xbox 360", Xbox360, 0x45E, 0x28E, 6 });
	Runs.push_back ({ "pad: Xbox 360, other makers'", Xbox360, 0x46D, 0xC21D, 6 });		// (Logitech F310)
	Runs.push_back ({ "pad: Xbox 360, other makers'", Xbox360, 0xE6F, 0x213, 6 });		// (Afterglow)
	for (int n : { 0x3106, 0x310B }) Runs.push_back ({ "pad: 8BitDo, as an Xbox 360's", Xbox360, 0x2DC8, n, 2 });
	Runs.push_back ({ "pad: Xbox 360, wireless receiver", Receiver, 0, 0, 0 });
	Runs.push_back ({ "pad: Xbox One", XboxOne, 0x45E, 0x2D1, 18 });
	Runs.push_back ({ "pad: Xbox One", XboxOne, 0x45E, 0x2E3, 33 });			// (Elite)
	Runs.push_back ({ "pad: Xbox One S", XboxOne, 0x45E, 0x2EA, 18 });
	Runs.push_back ({ "pad: Xbox One S", XboxOne, 0x45E, 0xB00, 50 });			// (Elite 2)
	for (int n : { 36, 44, 48 }) Runs.push_back ({ "pad: Xbox Series", XboxOne, 0x45E, 0xB12, n });	// (by its firmware)
	Runs.push_back ({ "pad: Xbox One, other makers'", XboxOne, 0xE6F, 0x2AB, 18 });		// (PDP)
	Runs.push_back ({ "pad: Xbox One, other makers'", XboxOne, 0x44F, 0xD01E, 64 });	// (ThrustMaster)
	Runs.push_back ({ "pad: PS3", PS3, 0, 0, 0 });
	Runs.push_back ({ "pad: PS4", PS4, 0x5C4, 0, 0 });
	Runs.push_back ({ "pad: PS4", PS4, 0x9CC, 1, 0 });
	for (int n : { AsIs, SendsAlready, NoBaudrate }) Runs.push_back ({ "pad: Switch Pro", SwitchPro, n, 0, 0 });
	Runs.push_back ({ "pad: DualSense, as any HID pad", DualSense, 0, 0, 0 });
	Runs.push_back ({ "pad: a D-pad that counts from 1", HatFromOne, 0, 0, 0 });
}
