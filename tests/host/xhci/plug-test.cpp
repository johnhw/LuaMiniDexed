// Circle's whole USB host stack for a Pi 4, with our patches, in a made-up world
// (world.h): each scene is a process of its own, and one that halts or takes
// over a minute fails. What was done to it, and what for, stands at each.
#include "devices.h"
#include <stdio.h>
#include <sys/wait.h>
#include <unistd.h>

static int s_nFailed = 0;		// in a scene's process
#define CHECK(c, ...) do { if (!(c)) { s_nFailed++; printf ("%s: ", #c); printf (__VA_ARGS__); printf ("\n"); } } while (0)

static CApp *Begin (bool bStart = true)
{
	new CDeviceNameService;
	CApp *a = new CApp;
	if (bStart) { a->Start (); a->Run (300); a->m_Longest = 0; }
	return a;
}

// Nothing plugged in: the hub's slot and its request are left, and nothing else
static void CheckNothingLeft (void)
{
	CHECK (SlotsUsed () == 1, "%u", SlotsUsed ());
	CHECK (g_nRequests == 1, "%d", g_nRequests);
}

// The other task of the kernel (the FTP server's, say): a drive read and written
static unsigned s_nReads = 0;
static void UseDrive (void)
{
	static u8 Buffer[8192];
	while (1)
	{
		CDevice *p = Named ("umsd1", true);
		if (p)
		{
			p->Seek (rand () % 100 * 512);
			if (rand () % 2) s_nReads += p->Read (Buffer, 4096) == 4096;
			else p->Write (Buffer, 1024);
		}
		CScheduler::Get ()->Yield ();
	}
}

// ---- Each kind of device, and what fails once in each moment of its set-up

enum { MIDI, Keyboard, Pad, Disk, HubOfTwo, Kinds };
static const char *const Name[Kinds] = { "umidi1", "ukbd1", "upad1", "umsd1", "umidi1" };

static TDevice *NewKind (int nKind, TMIDI **ppMIDI)
{
	TDevice *d;
	switch (nKind)
	{
	case Keyboard:	return NewKeyboard (2);
	case Pad:	return NewPad (PadReport ());
	case Disk:	return NewDisk ();
	case HubOfTwo:
		d = NewHub (4);
		*ppMIDI = NewMIDI ();
		Plug (d, 1, (*ppMIDI)->pDevice);
		Plug (d, 2, NewKeyboard ());
		return d;
	default:
		*ppMIDI = NewMIDI ();
		return (*ppMIDI)->pDevice;
	}
}

enum { OneError, OutForLong, Knocked };		// nWhat

static void AtMoment (int nKind, int nWhat, int nMoment)
{
	CApp *a = Begin ();
	TMIDI *m = 0;
	TDevice *d = NewKind (nKind, &m);
	if (nKind == Disk) SetTask (UseDrive);

	const u64 First = g_nMoment;
	int nFault = 0;
	u64 Back = 0;
	g_AtMoment = [&] (u64 n)
	{
		if (n - First != (u64) nMoment) return;
		if (nWhat == OneError) { nFault = Error; return; }
		Unplug (a->m_pHub, 1);
		Back = g_Now + (nWhat == Knocked ? 1 : 1000000);
	};
	g_Fault = [&] (TDevice *) { int n = nFault; nFault = 0; return n; };
	a->m_bSend = m != 0;
	Plug (a->m_pHub, 1, d);
	for (int i = 0; i < 30; i++)
	{
		a->Run (100);
		if (Back && g_Now >= Back) { Back = 0; Plug (a->m_pHub, 1, d); }
	}
	CHECK (Named (Name[nKind], nKind == Disk), "not found");
	CHECK (a->m_Longest < 2500000, "a pass took %lu ms", a->m_Longest / 1000);
	if (m)
	{
		a->m_nNotes = 0;
		m->In.push_back ({ 0x09, 0x90, 60, 100 });
		a->Run (700);
		CHECK (a->m_nNotes == 1, "%u notes came", a->m_nNotes);
	}

	g_AtMoment = nullptr;
	Unplug (a->m_pHub, 1);
	a->Run (1000);
	CheckNothingLeft ();
}

// ---- In and out at random for hours, with a task that uses the drive, notes both
// ways, keys, and one transfer in 200 failing

static void Random (int nSeed, int, int)
{
	srand (nSeed);
	CApp *a = Begin ();
	SetTask (UseDrive);
	TMIDI *m1 = NewMIDI (), *m2 = NewMIDI (USBSpeedHigh);
	TDevice *pHub2 = NewHub (4);
	TDevice *Devices[] = { m1->pDevice, m2->pDevice, NewKeyboard (1), NewKeyboard (2), NewPad (PadReport ()), NewDisk (), pHub2 };
	g_Fault = [] (TDevice *) { static const int F[] = { Stall, Error, Babble, Error }; return rand () % 200 ? 0 : F[rand () % 4]; };
	a->m_bSend = true;
	auto IsIn = [] (TDevice *d) { return d->pParent && d->pParent->Port[d->nParentPort].pDevice == d; };
	for (int i = 1; i <= 1000; i++)
	{
		TDevice *d = Devices[rand () % 7];
		TDevice *pHub = d != pHub2 && rand () % 3 == 0 ? pHub2 : a->m_pHub;
		int nPort = rand () % 4;
		if (IsIn (d)) Unplug (d->pParent, d->nParentPort);
		else if (!pHub->Port[nPort].pDevice) Plug (pHub, nPort, d);
		m1->In.push_back ({ 0x09, 0x90, (u8) (rand () & 127), 100 });
		s_uchKey = rand () % 2 ? 0 : 4 + rand () % 20;
		a->Run (rand () % (rand () % 3 ? 700 : 20));
		if (i % 100 == 0)
		{
			for (TDevice *p : Devices) if (IsIn (p)) Unplug (p->pParent, p->nParentPort);
			a->Run (4000);
			CheckNothingLeft ();
		}
	}
	CHECK (s_nReads > 100, "the drive was read %u times", s_nReads);
	CHECK (a->m_nNotes > 100, "%u notes", a->m_nNotes);
}

// ---- Descriptors and reports with a few bytes wrong: nothing halts, nothing is left

static void BadDescriptors (int nFirst, int nLast, int)
{
	auto Odd = [] { static const u8 v[] = { 0, 1, 2, 7, 8, 9, 0x20, 0x21, 0x40, 0x7F, 0x80, 0x81, 0xFF }; return rand () % 3 ? v[rand () % sizeof v] : (u8) rand (); };
	auto Damage = [&] (TBytes &v, int nFrom)
	{
		for (int n = 1 + rand () % 3; n > 0 && (int) v.size () > nFrom; n--)
		{
			int i = nFrom + rand () % (v.size () - nFrom);
			switch (rand () % 5)
			{
			case 0: v.erase (v.begin () + i); break;
			case 1: v.insert (v.begin () + i, Odd ()); break;
			case 2: v[i] ^= 1 << rand () % 8; break;
			default: v[i] = Odd ();
			}
		}
	};

	CApp *a = Begin ();
	for (int nSeed = nFirst; nSeed < nLast; nSeed++)
	{
		srand (nSeed);
		TMIDI *m = 0;
		int nKind = rand () % 7;
		TBytes Report = PadReport ();
		if (nKind == Pad) Damage (Report, 0);
		TDevice *d = nKind == Pad ? NewPad (Report, 8) : nKind == 5 ? NewPad (Report, 64, 0x054C, 0x05C4)
			   : nKind == 6 ? NewPad (Report, 49, 0x054C, 0x0268) : NewKind (nKind, &m);
		if (nKind != Pad || rand () % 4 == 0)
		{
			if (rand () % 5 == 0) Damage (d->DeviceDesc, 1);
			else
			{
				Damage (d->ConfigDesc, 9);
				d->ConfigDesc[2] = rand () % 8 ? d->ConfigDesc.size () : Odd ();
			}
		}
		if (nKind != Disk && nKind != HubOfTwo) for (auto &E : d->Endpoint)
		{
			if (E.first & 0x80) E.second.Transfer = [Odd] (u8 *p, int n)
			{
				if (rand () % 4) return (int) NAK;
				if (rand () % 3 == 0) n = rand () % (n + 1);
				for (int i = 0; i < n; i++) p[i] = Odd ();
				return n;
			};
		}
		Plug (a->m_pHub, 1, d);
		a->Run (700);
		Unplug (a->m_pHub, 1);
		a->Run (300);
		int nBefore = s_nFailed;
		CheckNothingLeft ();
		if (s_nFailed != nBefore) { printf ("seed %d\n", nSeed); break; }
	}
}

// ---- A device that never answers one kind of request: how long the main loop waits

static void Hangs (int nKind, int nRequest, int nMostMs)
{
	CApp *a = Begin ();
	TMIDI *m = 0;
	TDevice *d = NewKind (nKind, &m);
	auto Own = d->Control;
	d->Control = [=] (const TSetupData &S, u8 *p)
	{
		const bool bNames = S.bmRequestType == 0x80 && S.bRequest == 6 && S.wValue >> 8 == DESCRIPTOR_STRING;
		const bool bClass = (S.bmRequestType & 0x60) == 0x20;
		if (nRequest == 0 ? bNames : nRequest == 1 ? bClass : true) return (int) Hang;
		return Own ? Own (S, p) : (int) NAK;
	};
	Plug (a->m_pHub, 1, d);
	a->Run (20000);
	CHECK (a->m_Longest < nMostMs * 1000ul, "a pass took %lu ms, not under %d", a->m_Longest / 1000, nMostMs);
	if (nRequest == 0) CHECK (Named (Name[nKind], nKind == Disk), "its names are all that it does not tell");
}

// Two of them in as USB starts: under the 15 s of the hardware watchdog
static void HangAtBoot (int, int, int)
{
	CApp *a = Begin (false);
	for (int i = 0; i < 2; i++)
	{
		TDevice *d = NewMIDI ()->pDevice;
		d->Control = [] (const TSetupData &S, u8 *) { return S.bmRequestType == 0x80 && S.wValue >> 8 == DESCRIPTOR_STRING ? (int) Hang : (int) NAK; };
		Plug (a->m_pHub, i, d);
	}
	u64 Start = g_Now;
	a->Start ();
	a->Pass ();
	CHECK (g_Now - Start < 9000000, "USB's start took %.1f s", (g_Now - Start) / 1e6);
	CHECK (Named ("umidi2"), "both are there");
}

// ---- One fault each

// A key down as the keyboard is plugged in: Circle's own repeat of it began, and
// ran on when the keyboard had gone
static void KeyHeld (int, int, int)
{
	CApp *a = Begin ();
	TDevice *d = NewKeyboard ();
	s_uchKey = 4;
	Plug (a->m_pHub, 1, d);
	a->Run (1000);
	s_uchKey = 0;
	a->Run (500);
	CHECK (a->m_nReports >= 2, "%u reports", a->m_nReports);
	for (int i = 0; i < 5; i++)
	{
		Unplug (a->m_pHub, 1);
		a->Run (1000);
		Plug (a->m_pHub, 1, d);
		a->Run (1000);
	}
}

// An Xbox One pad's Guide button, held, while the pad does not take the answers
static void GuideHeld (int, int, int)
{
	CApp *a = Begin ();
	TDevice *d = NewPad (PadReport (), 18, 0x045E, 0x02D1, 0xFF);
	bool bGuide = false;
	u64 At = 0;
	d->Endpoint[0x81].Transfer = [&] (u8 *p, int)
	{
		if (!bGuide || g_Now - At < 20000) return (int) NAK;
		At = g_Now;
		static const u8 Guide[6] = { 0x07, 0x30 };
		memcpy (p, Guide, 6);
		return 6;
	};
	Plug (a->m_pHub, 1, d);
	a->Run (1000);
	CHECK (a->m_pPad[0], "found");
	auto Takes = d->Endpoint[0x02].Transfer;
	unsigned nAnswers = 0;
	d->Endpoint[0x02].Transfer = [] (u8 *, int) { return (int) NAK; };
	bGuide = true;
	a->Run (3000);
	CHECK (g_nRequests == 4, "%d: the hub's, the pad's, two answers", g_nRequests);
	d->Endpoint[0x02].Transfer = [&] (u8 *, int n) { nAnswers++; return n; };
	a->Run (500);
	CHECK (nAnswers > 10, "%u answers once it takes them", nAnswers);
	Unplug (a->m_pHub, 1);
	a->Run (1000);
	CheckNothingLeft ();
}

// A pad that now and then sends a longer report than the one that was worked out
static void LongReports (int, int, int)
{
	CApp *a = Begin ();
	TDevice *d = NewPad (PadReport ());
	unsigned nSent = 0;
	u64 At = 0;
	d->Endpoint[0x81].Transfer = [&] (u8 *p, int)
	{
		if (g_Now - At < 20000) return (int) NAK;
		At = g_Now;
		memset (p, 0, 8);
		p[4] = ++nSent;
		return nSent % 25 ? 6 : 8;
	};
	Plug (a->m_pHub, 1, d);
	a->Run (5000);
	CHECK (a->m_nReports * 100 > nSent * 90, "%u of %u reports", a->m_nReports, nSent);
}

// A keyboard with a drive in it, an FTP program reading the drive, and transfers of
// both failing: two tasks want its endpoint 0
static void TwoTasks (int nSeed, int, int)
{
	srand (nSeed);
	CApp *a = Begin ();
	SetTask (UseDrive);
	TMIDI m;
	m.pDevice = NewDevice (USBSpeedHigh, 0x1234, 0x5679, MIDIInterface (0, 0x81, 0x02, 512) + DiskInterface (1, 0x83, 0x04), 2);
	AddMIDI (&m, 0x81, 0x02);
	AddDisk (m.pDevice, 0x83, 0x04);
	Plug (a->m_pHub, 1, m.pDevice);
	a->Run (1000);
	CHECK (a->m_pMIDI[0] && Named ("umsd1", true), "both found");
	m.pDevice->nControlUs = 5000;
	g_Fault = [&] (TDevice *d) { return d == m.pDevice && rand () % 12 == 0 ? (int) Stall : 0; };
	a->Run (20000);
	g_Fault = nullptr;
	a->Run (500);
	s_nReads = a->m_nNotes = 0;
	for (int i = 0; i < 10; i++) m.In.push_back ({ 0x09, 0x90, 60, 100 });
	a->Run (500);
	CHECK (a->m_nNotes == 10, "%u notes after it", a->m_nNotes);
}

// A buffer that would lie across 64 KB, which xHCI does not take
static void Across64K (int, int, int)
{
	CApp *a = Begin ();
	g_bAcross64K = true;
	TMIDI *m = NewMIDI (USBSpeedHigh);
	Plug (a->m_pHub, 1, m->pDevice);
	a->Run (500);
	a->m_bSend = true;
	m->In.push_back ({ 0x09, 0x90, 60, 100 });
	a->Run (100);
	CHECK (a->m_nNotes == 1 && m->Out.size () > 100, "%u notes, %zu bytes", a->m_nNotes, m->Out.size ());
	Plug (a->m_pHub, 2, NewPad (PadReport ()));
	a->Run (500);
	u8 *pData = new u8[600];		// (a long control request's)
	CHECK (a->m_pPad[0], "found");
	int n = a->m_pUSB->GetDescriptor (a->m_pPad[0]->GetEndpoint0 (), DESCRIPTOR_DEVICE, 0, pData, 600);
	CHECK (n >= 18 && pData[0] == 18 && pData[599] == 0, "%d", n);
}

// A network adapter pulled out at any moment while its task sends and receives
static unsigned s_nFrames = 0, s_nNone = 0;
static void UseNetwork (void)
{
	static u8 Frame[FRAME_BUFFER_SIZE];
	unsigned nLength;
	while (1)
	{
		{
			CNetDeviceUse Use (NetDeviceTypeEthernet);
			CNetDevice *p = Use.Get ();
			if (p)
			{
				if (p->ReceiveFrame (Frame, &nLength))
				{
					s_nFrames++;
					CHECK (nLength == 60 && Frame[0] == 1 && Frame[59] == 1, "a frame of %u: %u %u",
					       nLength, Frame[0], Frame[59]);
				}
				p->SendFrame (Frame, 60);
				p->IsLinkUp ();
			}
			else s_nNone++;
		}
		CScheduler::Get ()->Yield ();
	}
}

// (bAcross64K: the adapter's object, and so the buffer in it, lies across 64 KB)
static void Adapter (int nSeed, int bAcross64K, int)
{
	srand (nSeed);
	CApp *a = Begin ();
	g_bAcross64K = bAcross64K;
	SetTask (UseNetwork);
	TDevice *d = NewNet ();
	for (int i = 0; i < 100; i++)
	{
		Plug (a->m_pHub, 1, d);
		a->Run (300);
		CHECK (CNetDevice::GetNetDevice (NetDeviceTypeEthernet), "found, %d", i);
		u64 At = g_nMoment + 1 + rand () % 50;
		g_AtMoment = [&] (u64 n) { if (n == At) Unplug (a->m_pHub, 1); };
		s_nNone = 0;
		a->Run (300);
		CHECK (s_nNone > 0, "the task has none, %d", i);
		CHECK (!CNetDevice::GetNetDevice (NetDeviceTypeEthernet), "gone, %d", i);
		if (s_nFailed) break;
	}
	CHECK (s_nFrames > 1000, "%u frames", s_nFrames);
	CheckNothingLeft ();
}

// ---- the scenes

typedef void TScene (int, int, int);
struct TRun { const char *pName; TScene *pScene; int a, b, c; };
struct TCount { int nRuns = 0, nFailed = 0; };

int main (int argc, char **argv)
{
	std::vector<TRun> Runs;
	for (int k = 0; k < Kinds; k++)
	{
		for (int i = 1; i <= 40; i++)
		{
			// (a drive's REQUEST SENSE: not tried again, as its 3 s are over)
			if (k != Disk || i != 27) Runs.push_back ({ "one transfer fails", AtMoment, k, OneError, i });
			if (i % 3 == 0) Runs.push_back ({ "pulled out", AtMoment, k, OutForLong, i });
			if (i % 3 == 1) Runs.push_back ({ "knocked", AtMoment, k, Knocked, i });
		}
		Runs.push_back ({ "does not tell its names", Hangs, k, 0, 4500 });
		Runs.push_back ({ "does not answer a class's requests", Hangs, k, 1, 7000 });
		Runs.push_back ({ "does not answer", Hangs, k, 2, 4000 });
	}
	for (int i = 1; i <= 3; i++) Runs.push_back ({ "in and out at random", Random, i, 0, 0 });
	for (int i = 1; i <= 4; i++) Runs.push_back ({ "two tasks", TwoTasks, i, 0, 0 });
	for (int i = 0; i < 1600; i += 100) Runs.push_back ({ "bad descriptors", BadDescriptors, i, i + 100, 0 });
	Runs.push_back ({ "two that hang, at the boot", HangAtBoot, 0, 0, 0 });
	Runs.push_back ({ "a key held", KeyHeld, 0, 0, 0 });
	Runs.push_back ({ "Guide held", GuideHeld, 0, 0, 0 });
	Runs.push_back ({ "long reports", LongReports, 0, 0, 0 });
	Runs.push_back ({ "buffers across 64 KB", Across64K, 0, 0, 0 });
	for (int i = 1; i <= 3; i++) Runs.push_back ({ "a network adapter", Adapter, i, i == 1, 0 });

	// (plug-test N: that one, with its log)
	const bool bOne = argc > 1;
	std::map<pid_t, std::pair<size_t, int>> Running;	// the run, the pipe its words come through
	std::map<std::string, TCount> Counts;
	int nFailed = 0;
	for (size_t i = bOne ? atoi (argv[1]) : 0, nEnd = bOne ? i + 1 : Runs.size (); i < nEnd || !Running.empty ();)
	{
		if (i < nEnd && Running.size () < 6)
		{
			int Pipe[2];
			assert (pipe (Pipe) == 0);
			fflush (stdout);
			pid_t nPID = fork ();
			if (nPID == 0)
			{
				alarm (60);
				if (!bOne) dup2 (Pipe[1], 1);
				g_bLog = bOne;
				Runs[i].pScene (Runs[i].a, Runs[i].b, Runs[i].c);
				fflush (stdout);
				_exit (s_nFailed != 0);
			}
			close (Pipe[1]);
			Running[nPID] = { i++, Pipe[0] };
			continue;
		}
		int nStatus;
		pid_t nPID = wait (&nStatus);
		auto [nRun, nPipe] = Running[nPID];
		Running.erase (nPID);
		char Text[4000];
		int n = read (nPipe, Text, sizeof Text - 1);
		close (nPipe);
		const TRun &R = Runs[nRun];
		TCount &C = Counts[R.pName];
		C.nRuns++;
		if (nStatus == 0) continue;
		C.nFailed++;
		if (++nFailed <= 12)
		{
			Text[std::max (n, 0)] = 0;
			printf ("FAILED %s (%zu: %d %d %d)%s\n%s", R.pName, nRun, R.a, R.b, R.c,
				WIFSIGNALED (nStatus) ? ": it does not end, or crashed" : "", Text);
		}
	}
	for (auto &C : Counts) printf ("%s: %s, %d of %d\n", C.second.nFailed ? "FAILED" : "ok", C.first.c_str (), C.second.nRuns - C.second.nFailed, C.second.nRuns);
	return nFailed != 0;
}
