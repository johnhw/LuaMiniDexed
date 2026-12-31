//
// hostnet-test.cpp: the simulated Pi's sockets (tests/hostkernel/hostnet.cpp) wait as Circle's do. In a task, and in
// the main loop, on a clock of the test's:
//
//   a receive   with nothing sent ends after its timeout, not before, with Circle's error (TCP: WOULD_BLOCK, UDP: -1);
//               data in time is received; without a timeout, or with it set to 0 again, it waits on
//   a send      to a peer that does not read ends its timeout after the last byte went; it ends well if the peer reads on
//   MSG_DONTWAIT  never waits, whatever the timeouts
//   another task goes on meanwhile; a socket made where another was has none of its timeouts
//
#include "host.h"
#include <circle/logger.h>
#include <circle/net/dnsclient.h>
#include <circle/net/error.h>
#include <circle/net/in.h>
#include <circle/net/socket.h>
#include <circle/sched/scheduler.h>
#include <circle/sched/task.h>
#include <functional>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include <vector>

static u64 s_nNow = 1000000;
u64 HostNow (void)			{ return s_nNow; }
void HostAdvance (unsigned nUs)		{ s_nNow += nUs; }
CLogger *CLogger::Get (void)		{ return 0; }
void CLogger::Write (const char *, TLogSeverity, const char *p, ...)	{ puts (p); }

// (of Circle's: what a task and a socket have in them, and is not used here)
CSynchronizationEvent::CSynchronizationEvent (boolean) {}
CSynchronizationEvent::~CSynchronizationEvent (void) {}
CDNSClient::CDNSClient (CNetSubSystem *) {}
CDNSClient::~CDNSClient (void) {}
boolean CDNSClient::Resolve (const char *, CIPAddress *) { return FALSE; }
extern "C" void assertion_failed (const char *p, const char *pFile, unsigned n)	{ printf ("FAILED: assert (%s), %s:%u\n", p, pFile, n); exit (1); }

static unsigned s_nFailed = 0;
static void Check (bool bOK, const char *pWhere, const char *pWhat, long n = 0)
{
	if (!bOK) s_nFailed++, printf ("FAILED: %s: %s (%ld)\n", pWhere, pWhat, n);
}

struct CRun : public CTask
{
	std::function<void ()> fn;
	bool *pDone;
	CRun (std::function<void ()> f, bool *p) : fn (f), pDone (p) {}
	void Run (void)			{ fn (); *pDone = true; }
};

static const u8 Own[] = { 127, 0, 0, 1 };
static const unsigned Ms = 1000;
static u64 s_nTicks = 0;			// (of a task that only sleeps, 1 ms at a time)

static void Sockets (const char *pWhere, u16 nPort)
{
	CNetSubSystem *pNet = (CNetSubSystem *) &s_nNow;	// (only looked at for 0)
	CIPAddress IP (Own);
	CSocket Listener (pNet, IPPROTO_TCP);
	Check (Listener.Bind (nPort) == 0 && Listener.Listen () == 0, pWhere, "a listener");
	CSocket Client (pNet, IPPROTO_TCP);
	Check (Client.Connect (IP, nPort) == 0, pWhere, "connected");
	CSocket *pServer = Listener.Accept (0, 0);
	Check (pServer != 0, pWhere, "accepted");
	if (!pServer) exit (1);
	u8 Buffer[2000];

	// What fn returns, and how long it took
	auto Timed = [&] (const char *pWhat, long nWant, unsigned nLeast, unsigned nMost, std::function<long ()> fn)
	{
		const u64 nFrom = s_nNow, nTicks = s_nTicks;
		const long n = fn ();
		const u64 nTook = s_nNow - nFrom;
		Check (n == nWant, pWhere, pWhat, n);
		Check (nTook >= nLeast && nTook <= nMost, pWhere, pWhat, nTook);
		Check (s_nTicks - nTicks >= nLeast / Ms / 2, pWhere, "another task goes on meanwhile", s_nTicks - nTicks);
	};
	// ... and is waiting still after 5 s, until fnThen
	auto Waits = [&] (const char *pWhat, std::function<long ()> fn, std::function<void ()> fnThen)
	{
		bool bDone = false, bWaited = false, bOther = false;
		new CRun ([&] { CScheduler::Get ()->MsSleep (5000); bWaited = !bDone; fnThen (); }, &bOther);
		const long n = fn ();
		bDone = true;
		while (!bOther) CScheduler::Get ()->MsSleep (1);
		Check (bWaited && n > 0, pWhere, pWhat, n);
	};

	Waits ("TCP: no timeout", [&] { return pServer->Receive (Buffer, 10, 0); }, [&] { Client.Send ("abc", 3, 0); });
	Check (pServer->SetOptionReceiveTimeout (50 * Ms) == 0, pWhere, "a timeout set");
	Timed ("TCP: nothing received in time", -NET_ERROR_WOULD_BLOCK, 50 * Ms, 55 * Ms, [&] { return pServer->Receive (Buffer, 10, 0); });
	Timed ("TCP: not to wait", 0, 0, 0, [&] { return pServer->Receive (Buffer, 10, MSG_DONTWAIT); });
	Timed ("TCP: the other end has none", 0, 0, 0, [&] { return Client.Receive (Buffer, 10, MSG_DONTWAIT); });
	Client.Send ("abc", 3, 0);
	Timed ("TCP: received in time", 3, 0, 50 * Ms, [&] { return pServer->Receive (Buffer, 10, 0); });
	pServer->SetOptionReceiveTimeout (0);
	Waits ("TCP: the timeout taken off", [&] { return pServer->Receive (Buffer, 10, 0); }, [&] { Client.Send ("abc", 3, 0); });

	// A peer that does not read
	static u8 Much[32 << 20];
	pServer->SetOptionSendTimeout (80 * Ms);
	Timed ("TCP: not all sent in time", -NET_ERROR_WOULD_BLOCK, 80 * Ms, 2000 * Ms, [&] { return pServer->Send (Much, sizeof Much, 0); });
	Timed ("TCP: no room at all in time", -NET_ERROR_WOULD_BLOCK, 80 * Ms, 85 * Ms, [&] { return pServer->Send (Much, 100000, 0); });
	Timed ("TCP: no room, not to wait", 0, 0, 0, [&] { return pServer->Send (Much, 100000, MSG_DONTWAIT); });
	// (one that reads slowly: longer than the timeout in all, but never so long with nothing gone)
	bool bRead = false, bEnd = false;
	new CRun ([&]
	{
		static u8 Read[1 << 20];
		while (!bEnd)
		{
			while (Client.Receive (Read, sizeof Read, MSG_DONTWAIT) > 0) {}
			CScheduler::Get ()->MsSleep (40);
		}
	}, &bRead);
	const u64 nFrom = s_nNow;
	Check (pServer->Send (Much, sizeof Much, 0) == (int) sizeof Much, pWhere, "TCP: all sent to a slow reader");
	Check (s_nNow - nFrom > 80 * Ms, pWhere, "TCP: which took longer than the timeout", s_nNow - nFrom);
	bEnd = true;
	while (!bRead) CScheduler::Get ()->MsSleep (1);
	delete pServer;

	alignas (CSocket) char Place[sizeof (CSocket)];
	CSocket *pUDP = new (Place) CSocket (pNet, IPPROTO_UDP);
	Check (pUDP->Bind (nPort) == 0, pWhere, "UDP: bound");
	pUDP->SetOptionReceiveTimeout (30 * Ms);
	Timed ("UDP: nothing received in time", -1, 30 * Ms, 35 * Ms, [&] { return pUDP->Receive (Buffer, 10, 0); });
	Timed ("UDP: nor from anyone", -1, 30 * Ms, 35 * Ms, [&] { return pUDP->ReceiveFrom (Buffer, 10, 0, 0, 0); });
	Timed ("UDP: not to wait", 0, 0, 0, [&] { return pUDP->ReceiveFrom (Buffer, 10, MSG_DONTWAIT, 0, 0); });
	pUDP->SetOptionSendTimeout (30 * Ms);		// (which does nothing)
	Timed ("UDP: sent", 4, 0, 0, [&] { return pUDP->SendTo ("abcd", 4, 0, IP, nPort); });
	Timed ("UDP: received", 4, 0, 30 * Ms, [&] { return pUDP->ReceiveFrom (Buffer, 10, 0, 0, 0); });
	pUDP->~CSocket ();
	pUDP = new (Place) CSocket (pNet, IPPROTO_UDP);
	pUDP->Bind (nPort + 1);
	Waits ("a new socket in its place has no timeout", [&] { return pUDP->ReceiveFrom (Buffer, 10, 0, 0, 0); },
	       [&] { CSocket S (pNet, IPPROTO_UDP); S.SendTo ("abc", 3, 0, IP, nPort + 1); });
	pUDP->~CSocket ();
}

// The first of four ports side by side that nobody on this computer has: other tests, simulated Pis and any program's
// connections have some of them
static u16 FreePorts (void)
{
	for (unsigned nTry = 0; nTry < 1000; nTry++)
	{
		const u16 nPort = 20000 + (getpid () + nTry) % 3000 * 4;	// (four to each process, below those that Linux gives out itself)
		CNetSubSystem *pNet = (CNetSubSystem *) &s_nNow;
		unsigned n = 0;
		for (; n < 4; n++)
		{
			CSocket TCP (pNet, IPPROTO_TCP), UDP (pNet, IPPROTO_UDP);
			if (TCP.Bind (nPort + n) != 0 || UDP.Bind (nPort + n) != 0) break;
		}
		if (n == 4) return nPort;
	}
	puts ("FAILED: no four free ports");
	exit (1);
}

int main (void)
{
	setenv ("HOST_NET", "local", 1);
	Check (NetStart (), "main", "the network");
	const u16 nPort = FreePorts ();
	bool bTicks = false, bDone = false;
	new CRun ([] { for (;;) { CScheduler::Get ()->MsSleep (1); s_nTicks++; } }, &bTicks);
	Sockets ("in the main loop", nPort);
	new CRun ([&] { Sockets ("in a task", nPort + 2); }, &bDone);
	while (!bDone) { CScheduler::Get ()->Yield (); HostAdvance (100); }
	printf (s_nFailed ? "%u FAILED\n" : "ok\n", s_nFailed);
	return s_nFailed != 0;
}
