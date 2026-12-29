// hostnet.cpp: the network of the simulated Pi (tests/hostkernel/sim.sh), from Circle's sockets down: they are this
// computer's, and Circle's tasks run on ucontexts, so the kernel's own telnet console, FTP server, UDP and RTP MIDI,
// OSC and mDNS answer here, to tools/deploy.py, tests/hw's tools and docker/mdx as to a Pi. Circle's TCP/IP stack is
// not in it (tests/host/tcpip tests that), nor Wi-Fi: the card says network.type = "ethernet".
//
// In the environment:
//   HOST_NET    local: on 127.0.0.1 only (sim.sh's: the console has no password); lan: on every address of this
//               computer, as a Pi on the network; unset (the tests): no network, as before
//   HOST_PORTS  added to a port below 1024 that the kernel listens on (default 10000): telnet is 10023, FTP 10021
//
// Licence: GPL 3, as MiniDexed. Ours.
// (this computer's sockets first: Circle's in.h makes macros of their names, with the same values)
#include <arpa/inet.h>
#include <errno.h>
#include <netinet/in.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <ucontext.h>
#include <unistd.h>
#include <map>
#include <vector>
#ifndef EWOULDBLOCK		// (Circle's addon/linux/errno.h is first on the build's path, in place of Linux's: its values)
#define EWOULDBLOCK EAGAIN
#endif
#ifndef EADDRINUSE
#define EADDRINUSE 98
#endif
#ifndef EINPROGRESS
#define EINPROGRESS 115
#endif
#include "host.h"
#include <circle/net/netsubsystem.h>
#include <circle/net/socket.h>
#include <circle/net/in.h>
#include <circle/net/error.h>
#include <circle/logger.h>
#include <circle/sched/scheduler.h>
#include <circle/sched/task.h>

static int s_nNet = 0;			// 0 none, 1 local, 2 lan
static u32 s_nOwnIP = 0;		// (network order)
static unsigned s_nPortOffset = 10000;

bool NetStart (void)
{
	const char *p = getenv ("HOST_NET");
	s_nNet = !p ? 0 : !strcmp (p, "local") ? 1 : !strcmp (p, "lan") ? 2 : 0;
	if (getenv ("HOST_PORTS")) s_nPortOffset = atoi (getenv ("HOST_PORTS"));
	s_nOwnIP = htonl (INADDR_LOOPBACK);
	if (s_nNet == 2)		// (this computer's address on the way out: a route asked, nothing sent)
	{
		int f = socket (AF_INET, SOCK_DGRAM, 0);
		sockaddr_in To = { AF_INET, htons (9), { inet_addr ("192.0.2.1") }, {} }, Own = {};
		socklen_t n = sizeof Own;
		if (f >= 0 && connect (f, (sockaddr *) &To, sizeof To) == 0 && getsockname (f, (sockaddr *) &Own, &n) == 0)
			s_nOwnIP = Own.sin_addr.s_addr;
		if (f >= 0) close (f);
	}
	return s_nNet != 0;
}

// ------------------------------------------------------------------ the tasks
// Main and the tasks in turn: main's Yield runs each task that may run until it gives way, a task's goes back to
// main. A sleep is in the kernel's clock. A task whose Run returns is deleted, as Circle's scheduler does
#if defined (__SANITIZE_ADDRESS__)
extern "C" void __sanitizer_start_switch_fiber (void **, const void *, size_t);
extern "C" void __sanitizer_finish_switch_fiber (void *, const void **, size_t *);
#else
static void __sanitizer_start_switch_fiber (void **, const void *, size_t) {}
static void __sanitizer_finish_switch_fiber (void *, const void **, size_t *) {}
#endif
static const unsigned StackSize = 0x40000;	// (the sanitizers' frames are big)
struct TTask { CTask *p; ucontext_t Context; u64 nWake; void *pFake; };
static std::vector<TTask *> s_Tasks;
static TTask *s_pCurrent = 0;			// (0: main)
static ucontext_t s_Main;
static const void *s_pMainStack;
static size_t s_nMainStack;

static void ToMain (bool bDone = false)
{
	TTask *t = s_pCurrent;
	__sanitizer_start_switch_fiber (bDone ? 0 : &t->pFake, s_pMainStack, s_nMainStack);
	swapcontext (&t->Context, &s_Main);
	__sanitizer_finish_switch_fiber (t->pFake, 0, 0);
}
static void Entry (void)
{
	__sanitizer_finish_switch_fiber (0, &s_pMainStack, &s_nMainStack);
	s_pCurrent->p->Run ();
	s_pCurrent->p->m_State = TaskStateTerminated;
	ToMain (true);
}

CTask::CTask (unsigned, boolean bSuspended)
:	m_State (bSuspended ? TaskStateNew : TaskStateReady), m_bSuspended (FALSE), m_nStackSize (StackSize),
	m_pStack (new u8[StackSize]), m_pWaitListNext (0)
{
	TTask *t = new TTask { this, {}, 0, 0 };
	getcontext (&t->Context);
	t->Context.uc_stack.ss_sp = m_pStack;
	t->Context.uc_stack.ss_size = StackSize;
	t->Context.uc_link = 0;
	makecontext (&t->Context, Entry, 0);
	s_Tasks.push_back (t);
}
CTask::~CTask (void) { delete [] m_pStack; }
void CTask::Run (void) {}
void CTask::Start (void) { if (m_State == TaskStateNew) m_State = TaskStateReady; else m_bSuspended = FALSE; }
void CTask::Suspend (void) { m_bSuspended = TRUE; }
void CTask::Terminate (void) { m_State = TaskStateTerminated; ToMain (true); }
void CTask::SetName (const char *p) { m_Name = p; }
const char *CTask::GetName (void) const { return m_Name; }

static char s_Scheduler[sizeof (CScheduler)];
CScheduler *CScheduler::Get (void) { return (CScheduler *) s_Scheduler; }
CTask *CScheduler::GetCurrentTask (void) { return s_pCurrent ? s_pCurrent->p : 0; }

void CScheduler::Yield (void)
{
	if (s_pCurrent) { ToMain (); return; }
	for (size_t i = 0; i < s_Tasks.size (); )
	{
		TTask *t = s_Tasks[i];
		if (t->p->m_State == TaskStateTerminated)
		{
			s_Tasks.erase (s_Tasks.begin () + i);
			delete t->p;
			delete t;
			continue;
		}
		i++;
		if (t->p->m_State == TaskStateNew || t->p->m_bSuspended || t->nWake > HostNow ()) continue;
		s_pCurrent = t;
		void *pFake = 0;
		__sanitizer_start_switch_fiber (&pFake, t->p->m_pStack, StackSize);
		swapcontext (&s_Main, &t->Context);
		__sanitizer_finish_switch_fiber (pFake, 0, 0);
		s_pCurrent = 0;
	}
}

void CScheduler::usSleep (unsigned nUs)
{
	u64 nEnd = HostNow () + nUs;
	if (s_pCurrent) { s_pCurrent->nWake = nEnd; ToMain (); return; }
	while (HostNow () < nEnd)		// (main: the tasks run, and the clock goes on)
	{
		Yield ();
		HostAdvance (nEnd - HostNow () < 1000 ? nEnd - HostNow () : 1000);
	}
}
void CScheduler::MsSleep (unsigned nMs) { usSleep (nMs * 1000); }
void CScheduler::Sleep (unsigned nSeconds) { usSleep (nSeconds * 1000000); }

// What waits for a socket: a task gives way; main lets the tasks run, and the clock go on a millisecond
static void Wait (void)
{
	CScheduler::Get ()->Yield ();
	if (!s_pCurrent) HostAdvance (1000);
}

// ------------------------------------------------------------------ the sockets
static std::map<const CSocket *, u32> s_Foreign;	// (its peer's address, for GetForeignIP)
static sockaddr_in Address (u32 nIP, u16 nPort) { sockaddr_in a = {}; a.sin_family = AF_INET; a.sin_addr.s_addr = nIP; a.sin_port = htons (nPort); return a; }
static std::map<const CSocket *, std::pair<unsigned, unsigned>> s_Timeouts;	// (us to receive, to send: only if set; 0 waits for ever)
static u64 Deadline (unsigned nTimeout) { return nTimeout ? HostNow () + nTimeout : ~0ull; }
static u32 IP (const CIPAddress &r) { u32 n; r.CopyTo ((u8 *) &n); return n; }

CSocket::CSocket (CNetSubSystem *pNet, int nProtocol)
:	CNetSocket (pNet), m_nProtocol (nProtocol), m_nOwnPort (0), m_hConnection (-1), m_nBackLog (0), m_bEnableBroadcast (FALSE)
{
	if (!s_nNet) return;
	m_hConnection = socket (AF_INET, (nProtocol == IPPROTO_TCP ? SOCK_STREAM : SOCK_DGRAM) | SOCK_NONBLOCK | SOCK_CLOEXEC, 0);
	int nOne = 1;
	setsockopt (m_hConnection, SOL_SOCKET, SO_REUSEADDR, &nOne, sizeof nOne);
	if (nProtocol != IPPROTO_TCP) setsockopt (m_hConnection, SOL_SOCKET, SO_REUSEPORT, &nOne, sizeof nOne);	// (mDNS: beside this computer's)
}
CSocket::CSocket (CSocket &r, int h) : CNetSocket (r.m_pNetSubSystem), m_nProtocol (r.m_nProtocol), m_nOwnPort (r.m_nOwnPort), m_hConnection (h), m_nBackLog (0), m_bEnableBroadcast (FALSE) {}
CSocket::~CSocket (void) { if (m_hConnection >= 0) close (m_hConnection); s_Foreign.erase (this); s_Timeouts.erase (this); }
int CSocket::GetProtocol (void) const { return m_nProtocol; }
u16 CSocket::GetOwnPort (void) const { return m_nOwnPort; }

int CSocket::Bind (u16 nPort)
{
	// (UDP on every address: a multicast is not heard on one)
	u32 nOn = s_nNet == 1 && m_nProtocol == IPPROTO_TCP ? htonl (INADDR_LOOPBACK) : htonl (INADDR_ANY);
	sockaddr_in a = Address (nOn, nPort && nPort < 1024 ? nPort + s_nPortOffset : nPort);
	if (m_hConnection < 0) return -1;
	if (bind (m_hConnection, (sockaddr *) &a, sizeof a) < 0)
	{
		// (on a Pi only the kernel has ports: here another program may hold one, as another simulated Pi)
		if (errno == EADDRINUSE)
			CLogger::Get ()->Write ("host", LogWarning, "port %u is another program's on this computer (another simulated Pi? HOST_PORTS)",
						(unsigned) ntohs (a.sin_port));
		return -1;
	}
	m_nOwnPort = nPort;
	return 0;
}

int CSocket::Connect (const CIPAddress &rIP, u16 nPort)
{
	sockaddr_in a = Address (IP (rIP), nPort);
	if (m_hConnection < 0 || (connect (m_hConnection, (sockaddr *) &a, sizeof a) < 0 && errno != EINPROGRESS)) return -1;
	for (unsigned i = 0; i < 10000; i++, Wait ())		// (10 s)
	{
		int nError = 0; socklen_t n = sizeof nError;
		getsockopt (m_hConnection, SOL_SOCKET, SO_ERROR, &nError, &n);
		if (nError) return -1;
		sockaddr_in Peer; n = sizeof Peer;
		if (getpeername (m_hConnection, (sockaddr *) &Peer, &n) == 0) { s_Foreign[this] = Peer.sin_addr.s_addr; return 0; }
	}
	return -1;
}

int CSocket::Listen (unsigned nBackLog) { return m_hConnection >= 0 && listen (m_hConnection, nBackLog) == 0 ? 0 : -1; }

CSocket *CSocket::AcceptWithTimeout (CIPAddress *pIP, u16 *pPort, unsigned nTimeoutMicros)
{
	u64 nEnd = nTimeoutMicros ? HostNow () + nTimeoutMicros : ~0ull;
	while (m_hConnection >= 0)
	{
		sockaddr_in a; socklen_t n = sizeof a;
		int h = accept4 (m_hConnection, (sockaddr *) &a, &n, SOCK_NONBLOCK | SOCK_CLOEXEC);
		if (h >= 0)
		{
			CSocket *p = new CSocket (*this, h);
			s_Foreign[p] = a.sin_addr.s_addr;
			if (pIP) pIP->Set ((const u8 *) &a.sin_addr.s_addr);
			if (pPort) *pPort = ntohs (a.sin_port);
			return p;
		}
		if ((errno != EAGAIN && errno != EWOULDBLOCK) || HostNow () >= nEnd) return 0;
		Wait ();
	}
	return 0;
}
CSocket *CSocket::Accept (CIPAddress *pIP, u16 *pPort) { return AcceptWithTimeout (pIP, pPort, 0); }

// (all of it, as Circle's TCP queues all it is given: its callers do not look at the count. The timeout is of a wait for
// room, as there: it begins again when some went. Circle's UDP has none to send)
int CSocket::Send (const void *p, unsigned n, int nFlags)
{
	unsigned nSent = 0;
	auto i = s_Timeouts.find (this);
	const unsigned nTimeout = i == s_Timeouts.end () || m_nProtocol != IPPROTO_TCP ? 0 : i->second.second;
	u64 nEnd = Deadline (nTimeout);
	while (nSent < n)
	{
		ssize_t r = m_hConnection < 0 ? -1 : send (m_hConnection, (const u8 *) p + nSent, n - nSent, MSG_NOSIGNAL | MSG_DONTWAIT);
		if (r > 0) { nSent += r; nEnd = Deadline (nTimeout); continue; }
		if (r < 0 && errno != EAGAIN && errno != EWOULDBLOCK) return -1;
		if (nFlags & MSG_DONTWAIT) break;
		if (HostNow () >= nEnd) return -NET_ERROR_WOULD_BLOCK;
		Wait ();
	}
	return nSent;
}

// (no data with MSG_DONTWAIT is 0. TCP's end, as Circle's with circle-tcp-fin.diff: the peer's FIN is
// -NET_ERROR_NOT_CONNECTED, all done; a reset another error, cut short. Nothing in time: Circle's TCP says WOULD_BLOCK, its UDP -1)
int CSocket::Receive (void *p, unsigned n, int nFlags)
{
	auto i = s_Timeouts.find (this);
	const u64 nEnd = Deadline (i == s_Timeouts.end () ? 0 : i->second.first);
	for (;;)
	{
		ssize_t r = m_hConnection < 0 ? -1 : recv (m_hConnection, p, n, MSG_DONTWAIT);
		if (r > 0 || (r == 0 && m_nProtocol != IPPROTO_TCP)) return r;
		if (r == 0) return -NET_ERROR_NOT_CONNECTED;
		if (errno != EAGAIN && errno != EWOULDBLOCK) return -NET_ERROR_CONNECTION_RESET;
		if (nFlags & MSG_DONTWAIT) return 0;
		if (HostNow () >= nEnd) return m_nProtocol == IPPROTO_TCP ? -NET_ERROR_WOULD_BLOCK : -1;
		Wait ();
	}
}

int CSocket::SendTo (const void *p, unsigned n, int, const CIPAddress &rIP, u16 nPort)
{
	sockaddr_in a = Address (IP (rIP), nPort);
	ssize_t r = m_hConnection < 0 ? -1 : sendto (m_hConnection, p, n, MSG_NOSIGNAL | MSG_DONTWAIT, (sockaddr *) &a, sizeof a);
	return r >= 0 ? (int) r : errno == EAGAIN ? 0 : -1;
}

int CSocket::ReceiveFrom (void *p, unsigned n, int nFlags, CIPAddress *pIP, u16 *pPort)
{
	auto i = s_Timeouts.find (this);
	const u64 nEnd = Deadline (i == s_Timeouts.end () ? 0 : i->second.first);
	for (;;)
	{
		sockaddr_in a; socklen_t k = sizeof a;
		ssize_t r = m_hConnection < 0 ? -1 : recvfrom (m_hConnection, p, n, MSG_DONTWAIT, (sockaddr *) &a, &k);
		if (r >= 0)
		{
			if (pIP) pIP->Set ((const u8 *) &a.sin_addr.s_addr);
			if (pPort) *pPort = ntohs (a.sin_port);
			return r;
		}
		if (errno != EAGAIN && errno != EWOULDBLOCK) return -1;
		if (nFlags & MSG_DONTWAIT) return 0;
		if (HostNow () >= nEnd) return m_nProtocol == IPPROTO_TCP ? -NET_ERROR_WOULD_BLOCK : -1;
		Wait ();
	}
}

int CSocket::SetOptionReceiveTimeout (unsigned n) { if (m_hConnection < 0) return -NET_ERROR_NOT_CONNECTED; s_Timeouts[this].first = n; return 0; }
int CSocket::SetOptionSendTimeout (unsigned n) { if (m_hConnection < 0) return -NET_ERROR_NOT_CONNECTED; s_Timeouts[this].second = n; return 0; }
int CSocket::SetOptionBroadcast (boolean b)
{
	int n = b; m_bEnableBroadcast = b;
	return setsockopt (m_hConnection, SOL_SOCKET, SO_BROADCAST, &n, sizeof n) == 0 ? 0 : -1;
}
static int Membership (int h, const CIPAddress &rGroup, int nOption)
{
	ip_mreq m = {}; m.imr_multiaddr.s_addr = IP (rGroup); m.imr_interface.s_addr = htonl (INADDR_ANY);
	return setsockopt (h, IPPROTO_IP, nOption, &m, sizeof m) == 0 ? 0 : -1;
}
int CSocket::SetOptionAddMembership (const CIPAddress &r) { return Membership (m_hConnection, r, IP_ADD_MEMBERSHIP); }
int CSocket::SetOptionDropMembership (const CIPAddress &r) { return Membership (m_hConnection, r, IP_DROP_MEMBERSHIP); }
const u8 *CSocket::GetForeignIP (void) const { auto i = s_Foreign.find (this); return i == s_Foreign.end () ? 0 : (const u8 *) &i->second; }

CSocket::TStatus CSocket::GetStatus (void) const
{
	TStatus S = {};
	char c;
	ssize_t r = m_hConnection < 0 ? 0 : recv (m_hConnection, &c, 1, MSG_PEEK | MSG_DONTWAIT);
	bool bWouldBlock = r < 0 && (errno == EAGAIN || errno == EWOULDBLOCK);
	S.bConnected = r > 0 || bWouldBlock;
	S.bRxReady = r >= 0 || !bWouldBlock;		// (data, or the end: as Circle's)
	S.bTxReady = TRUE;
	S.bPeerClosed = m_nProtocol == IPPROTO_TCP && !S.bConnected;
	return S;
}

// ------------------------------------------------------------------ the subsystem
// An Ethernet link that is up, with this computer's address (HOST_NET), and no DHCP
CNetSubSystem *CNetSubSystem::s_pThis = 0;
CNetSubSystem::CNetSubSystem (const u8 *, const u8 *, const u8 *, const u8 *, const char *pHostname, TNetDeviceType Type)
:	m_Hostname (pHostname ? pHostname : ""), m_NetDevLayer (&m_Config, Type), m_LinkLayer (&m_Config, &m_NetDevLayer),
	m_NetworkLayer (&m_Config, &m_LinkLayer), m_TransportLayer (&m_Config, &m_NetworkLayer),	// (Circle's layers: not here)
	m_bUseDHCP (FALSE), m_pDHCPClient (0)
{
	s_pThis = this;
}
CNetSubSystem::~CNetSubSystem (void) { s_pThis = 0; }
boolean CNetSubSystem::Initialize (boolean)
{
	if (!s_nNet) return FALSE;
	u32 nMask = s_nNet == 1 ? htonl (0xFF000000) : htonl (0xFFFFFF00);
	m_Config.SetIPAddress ((const u8 *) &s_nOwnIP);
	m_Config.SetNetMask ((const u8 *) &nMask);
	return TRUE;
}
void CNetSubSystem::Process (void) {}
CNetConfig *CNetSubSystem::GetConfig (void) { return &m_Config; }
CNetDeviceLayer *CNetSubSystem::GetNetDeviceLayer (void) { return &m_NetDevLayer; }
boolean CNetSubSystem::IsRunning (void) const { return s_nNet != 0; }
const char *CNetSubSystem::GetHostname (void) const { return m_Hostname; }
boolean CNetSubSystem::GetDHCPInfo (TDHCPInfo *) const { return FALSE; }
CNetSubSystem *CNetSubSystem::Get (void) { return s_pThis; }
const CMACAddress *CNetDeviceLayer::GetMACAddress (void) const { return &m_MACAddress; }
boolean CNetDeviceLayer::IsRunning (void) const { return s_nNet != 0; }
