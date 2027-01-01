// tcpip-test.cpp: see tcpip-test.sh
#include "circle-host.h"
#include <circle/net/in.h>
#include <circle/net/netsubsystem.h>
#include <circle/net/socket.h>
#include <circle/netdevice.h>
#include <sys/wait.h>
#include <unistd.h>
#include "applemidi.h"
#include "ftpdaemon.h"
#include "midiparser.h"
#include "openport.h"
#include "telnet.h"
#include "webmidi.h"

extern unsigned g_nStep;
typedef std::string Bytes;

static const u8 OwnIP[4] = {192, 168, 1, 100}, OwnMAC[6] = {2, 0, 0, 0, 0, 1};
static const u8 Mask[4] = {255, 255, 255, 0}, Router[4] = {192, 168, 1, 1};

static struct CTestDevice : CNetDevice
{
	std::deque<Bytes> Rx, Tx;		// to the unit, from it
	CMACAddress MAC;
	bool bUp = true;
	CTestDevice () { MAC.Set (OwnMAC); AddNetDevice (); }
	const CMACAddress *GetMACAddress () const override { return &MAC; }
	boolean IsLinkUp () override { return bUp; }
	boolean SendFrame (const void *p, unsigned n) override { Tx.push_back (Bytes ((const char *) p, n)); return TRUE; }
	boolean ReceiveFrame (void *p, unsigned *n) override
	{
		if (Rx.empty ()) return FALSE;
		memcpy (p, Rx.front ().data (), Rx.front ().size ());
		*n = Rx.front ().size ();
		Rx.pop_front ();
		return TRUE;
	}
	boolean SetMulticastFilter (const u8 [][MAC_ADDRESS_SIZE]) override { return TRUE; }
} *s_pDev;
static CNetSubSystem *s_pNet;

static int s_nFailed = 0;
static bool Case (const char *pName, std::function<void ()> f);
static void Check (bool bOK, const char *pWhat, long nGot = 0)
{
	if (!bOK) { printf ("  not so: %s (%ld)\n", pWhat, nGot); s_nFailed++; }
}

static void Run (unsigned nMs)
{
	for (u64 nEnd = g_nMicros + nMs * 1000ull; g_nMicros < nEnd; ) CScheduler::Get ()->Yield ();
}

struct CFunctionTask : CTask
{
	std::function<void ()> f;
	CFunctionTask (std::function<void ()> f_) : f (f_) {}
	void Run () override { f (); }
};

static CDevice *s_pTee;
CDevice *LogInsertDevice (CDevice *p) { s_pTee = p; return nullptr; }

// ---- The simulated hosts

static Bytes B16 (u16 n) { return {(char) (n >> 8), (char) n}; }
static Bytes B32 (u32 n) { return B16 (n >> 16) + B16 (n); }
static Bytes Raw (const u8 *p, int n) { return Bytes ((const char *) p, n); }
static u16 Sum (const Bytes &d, u32 s = 0)
{
	for (size_t i = 0; i < d.size (); i++) s += (u8) d[i] << (i & 1 ? 0 : 8);
	while (s >> 16) s = (s & 0xFFFF) + (s >> 16);
	return ~s;
}

struct THost { u8 IP[4], MAC[6]; };
static THost Host (u8 n) { return {{192, 168, 1, n}, {2, 0, 0, 0, 0, n}}; }

static Bytes ARP (const THost &h, int nOp, const u8 *pTarget)
{
	return   (nOp == 1 ? Bytes (6, '\xFF') : Raw (OwnMAC, 6)) + Raw (h.MAC, 6) + B16 (0x806)
	       + B16 (1) + B16 (0x800) + "\6\4" + B16 (nOp) + Raw (h.MAC, 6) + Raw (h.IP, 4)
	       + Raw (OwnMAC, 6) + Raw (pTarget, 4);
}

static Bytes IPHeader (const THost &h, const u8 *pTo, int nProtocol, int nLength)
{
	Bytes s =   Bytes ("\x45\0", 2) + B16 (nLength) + Bytes ("\0\1\0\0\x40", 5) + (char) nProtocol + B16 (0)
		  + Raw (h.IP, 4) + Raw (pTo, 4);
	s.replace (10, 2, B16 (Sum (s)));
	return s;
}

static Bytes IP (const THost &h, const u8 *pTo, int nProtocol, const Bytes &Data)
{
	u8 Multicast[6] = {1, 0, 0x5E, pTo[1], pTo[2], pTo[3]};
	return   Raw (pTo[0] == 224 ? Multicast : pTo[0] == 255 ? (const u8 *) "\xFF\xFF\xFF\xFF\xFF\xFF" : OwnMAC, 6)
	       + Raw (h.MAC, 6) + B16 (0x800) + IPHeader (h, pTo, nProtocol, 20 + Data.size ()) + Data;
}

static u16 PseudoSum (const THost &h, const u8 *pTo, int nProtocol, const Bytes &Data)
{
	return Sum (Raw (h.IP, 4) + Raw (pTo, 4) + B16 (nProtocol) + B16 (Data.size ()) + Data);
}

static Bytes UDP (const THost &h, const u8 *pTo, u16 nFrom, u16 nPort, const Bytes &Data)
{
	Bytes s = B16 (nFrom) + B16 (nPort) + B16 (8 + Data.size ()) + B16 (0) + Data;
	s.replace (6, 2, B16 (PseudoSum (h, pTo, 17, s)));
	return IP (h, pTo, 17, s);
}

static Bytes Ping (const THost &h)
{
	Bytes s ("\x08\0\0\0\0\1\0\1abcd", 12);
	s.replace (2, 2, B16 (Sum (s)));
	return IP (h, OwnIP, 1, s);
}

enum { FIN = 1, SYN = 2, RST = 4, PSH = 8, ACK = 16 };
static Bytes Segment (const THost &h, u16 nFrom, u16 nPort, u32 nSeq, u32 nAck, int nFlags, u16 nWindow,
		      const Bytes &Data, const Bytes &Options = "", int nOffset = -1)
{
	if (nOffset < 0) nOffset = 5 + Options.size () / 4;
	Bytes s =   B16 (nFrom) + B16 (nPort) + B32 (nSeq) + B32 (nAck) + (char) (nOffset << 4) + (char) nFlags
		  + B16 (nWindow) + B32 (0) + Options + Data;
	s.replace (16, 2, B16 (PseudoSum (h, OwnIP, 6, s)));
	return IP (h, OwnIP, 6, s);
}

static u16 W16 (const Bytes &f, int i) { return (u8) f[i] << 8 | (u8) f[i + 1]; }
static u32 W32 (const Bytes &f, int i) { return (u32) W16 (f, i) << 16 | W16 (f, i + 2); }

// A client: takes what is for it from the device's frames (Poll), answers
// unless mute
static unsigned s_nLoss = 0;			// of 1000 frames of the unit's
struct CClient
{
	THost h;
	u16 nFrom, nPort, nWindow = 65535;
	u32 nSeq = 1000, nAck = 0;
	Bytes Got;
	bool bOpen = false, bFIN = false, bRST = false, bMute = false;
	unsigned nFINs = 0;
	int nTakes = 65535;			// of each segment, so many bytes
	std::function<bool (int nFlags, unsigned nData)> Drop = [] (int, unsigned) { return false; };

	CClient (const THost &h_, u16 nPort_) : h (h_), nPort (nPort_) { static u16 s_n = 2000; nFrom = s_n++; }

	void Send (int nFlags, const Bytes &Data = "")
	{
		s_pDev->Rx.push_back (Segment (h, nFrom, nPort, nSeq, nFlags & ACK ? nAck : 0, nFlags, nWindow, Data));
		nSeq += Data.size () + (nFlags & (SYN | FIN) ? 1 : 0);
	}

	void Poll ()
	{
		for (size_t i = 0; i < s_pDev->Tx.size (); )
		{
			Bytes f = s_pDev->Tx[i];
			if (W16 (f, 12) == 0x806 && f[21] == 1 && !memcmp (&f[38], h.IP, 4))
			{
				if (!bMute) s_pDev->Rx.push_back (ARP (h, 2, OwnIP));
			}
			else if (W16 (f, 12) == 0x800 && f[23] == 6 && !memcmp (&f[30], h.IP, 4)
				 && W16 (f, 34) == nPort && W16 (f, 36) == nFrom)
			{
				if (!bMute) Take (f);
			}
			else { i++; continue; }
			s_pDev->Tx.erase (s_pDev->Tx.begin () + i);
		}
	}

	void Take (const Bytes &f)
	{
		int nFlags = f[47], nAt = 34 + ((u8) f[46] >> 4) * 4, nData = 14 + W16 (f, 16) - nAt;
		if ((unsigned) rand () % 1000 < s_nLoss || Drop (nFlags, nData)) return;
		if (nFlags & RST) { bRST = true; return; }
		if (nFlags & SYN)
		{
			nAck = W32 (f, 38) + 1;
			bOpen = true;
			Send (ACK);
			return;
		}
		if (nData == 0 && !(nFlags & FIN)) return;
		if (W32 (f, 38) == nAck && (nData == 0 || nWindow > 0))
		{
			if (nData > nTakes) { nData = nTakes; nFlags &= ~FIN; }
			Got.append (f, nAt, nData);
			nAck += nData;
			if (nFlags & FIN) { nAck++; bFIN = true; }
		}
		Send (ACK);
	}
};

static void Run (std::vector<CClient *> Clients, unsigned nMs)
{
	for (unsigned i = 0; i < nMs; i += 5) { Run (5); for (CClient *p : Clients) p->Poll (); }
}

static unsigned Connections (const char *pState = "")
{
	struct CText : CDevice
	{
		Bytes s;
		int Write (const void *p, size_t n) override { s.append ((const char *) p, n); return n; }
	} Text;
	s_pNet->GetTransportLayer ()->ListConnections (&Text);
	unsigned n = 0;
	for (size_t i = Text.s.find ("\n"); (i = Text.s.find ("\ntcp", i)) != Bytes::npos; i++)
	{
		size_t nEnd = Text.s.find ("\n", i + 1);
		if (Text.s.substr (i, nEnd - i).find (pState) != Bytes::npos) n++;
	}
	return n;
}

static bool Alive (const THost &h)			// does it answer a ping, at h's MAC address?
{
	s_pDev->Rx.push_back (ARP (h, 1, OwnIP));
	s_pDev->Rx.push_back (Ping (h));
	s_pDev->Tx.clear ();
	Run (30);
	for (Bytes &f : s_pDev->Tx)
		if (W16 (f, 12) == 0x800 && f[23] == 1 && f[34] == 0) return (u8) f[5] == h.MAC[5];
	return false;
}

static void Start (bool bDHCP = false)
{
	s_pDev = new CTestDevice;
	s_pNet = bDHCP ? new CNetSubSystem (0, 0, 0, 0, "md", NetDeviceTypeEthernet)
		       : new CNetSubSystem (OwnIP, Mask, Router, Router, "md", NetDeviceTypeEthernet);
	s_pNet->GetConfig ()->SetLocalOnly (TRUE);	// (network.local_only, as the kernel has it)
	s_pNet->Initialize (FALSE);
	Run (50);
}

// A server that takes each connection and does as told with it
static void Serve (u16 nPort, std::function<void (CSocket *)> f)
{
	new CFunctionTask ([=] {
		CSocket Listener (s_pNet, IPPROTO_TCP);
		Listener.Bind (nPort);
		Listener.Listen ();
		while (true)
		{
			CIPAddress From;
			u16 nFrom;
			if (CSocket *p = Listener.Accept (&From, &nFrom)) f (p);
		}
	});
	Run (10);
}

static void Sleep (unsigned nMs) { CScheduler::Get ()->MsSleep (nMs); }

// ---- The cases

static void Packets ()
{
	Start ();
	Serve (23, [] (CSocket *p) { delete p; });
	THost h = Host (50);
	const u8 All[4] = {224, 0, 0, 1};
	Bytes Pad (26, '\0'), Ethernet = Raw (OwnMAC, 6) + Raw (h.MAC, 6) + B16 (0x800);
	Bytes Bad[] = {
		IP (h, OwnIP, 4, "") + Pad, IP (h, All, 4, "") + Pad, IP (h, OwnIP, 1, "") + Pad,
		Ethernet + IPHeader (h, OwnIP, 6, 12) + Pad, Ethernet + IPHeader (h, OwnIP, 17, 0) + Pad,
		UDP (h, OwnIP, 9, 9, ""), IP (h, OwnIP, 17, "abc"), IP (h, OwnIP, 6, "abc"), IP (h, OwnIP, 2, "a"),
		Ethernet + "E", Raw (OwnMAC, 6) + Raw (h.MAC, 6) + B16 (0x806) + "x",
		Segment (h, 9, 23, 1, 0, SYN, 1000, "", Bytes ("\5\0\0\0", 4)),		// an option of length 0
		Segment (h, 9, 23, 1, 0, SYN, 1000, "", Bytes ("\5\1\0\0", 4)),
		Segment (h, 9, 23, 1, 0, SYN, 1000, "", "", 15),			// a header past the end
		Segment (h, 9, 23, 1, 0, SYN, 1000, "", "", 2),
		Segment (h, 9, 99, 1, 0, SYN, 1000, "", "", 15),
	};
	for (Bytes &f : Bad)
	{
		s_pDev->Rx.push_back (f);
		Run (30);
		Check (Alive (h), "alive after bad packet", &f - Bad);
	}
}

static void Damaged ()
{
	Start ();
	g_Disk["SD:/a"] = Bytes (3000, 'a');
	new CFTPDaemon (OpenPort (IPPROTO_TCP, 21), "u", "p", "SD:w", 9000, 9015);
	CSocket Socket (s_pNet, IPPROTO_UDP);
	Socket.Bind (5353);
	THost h = Host (50);
	const u8 All[4] = {224, 0, 0, 1};
	Bytes Embedded = IPHeader (h, OwnIP, 17, 40) + Bytes (8, '\1');
	std::vector<Bytes> Seeds = {
		ARP (h, 1, OwnIP), ARP (h, 2, OwnIP), Ping (h), UDP (h, OwnIP, 5353, 5353, "some text"),
		IP (h, OwnIP, 1, Bytes ("\3\1\0\0\0\0\0\0", 8) + Embedded),
		IP (h, OwnIP, 1, Bytes ("\5\1\0\0\xC0\xA8\1\2", 8) + Embedded),
		IP (h, All, 2, Bytes ("\x11\0\0\0\0\0\0\0", 8)),
		Segment (h, 9, 21, 1, 0, SYN, 1000, "", "\2\4\5\xB4"), Segment (h, 9, 21, 2, 1, ACK, 1000, "USER u\r\n"),
		Segment (h, 9, 21, 2, 1, RST | ACK, 0, ""), Segment (h, 9, 21, 10, 1, FIN | ACK, 0, ""),
	};
	u8 Buffer[FRAME_BUFFER_SIZE];
	for (unsigned i = 0; i < 40000; i++)
	{
		Bytes f = Seeds[rand () % Seeds.size ()];
		for (unsigned n = rand () % 4; n > 0; n--)
		{
			unsigned nAt = rand () % f.size ();
			if (rand () % 4) f[nAt] = rand (); else f.resize (nAt + 1 + rand () % 40);
		}
		// The checksums put right, else nothing gets far
		if (f.size () > 42 && W16 (f, 12) == 0x800 && rand () % 8)
		{
			unsigned nHeader = 14 + (f[14] & 15) * 4;
			f.replace (24, 2, B16 (0));
			f.replace (24, 2, B16 (Sum (f.substr (14, nHeader - 14))));
			unsigned nSum = nHeader + (f[23] == 6 ? 16 : f[23] == 17 ? 6 : 2);
			unsigned nEnd = 14 + W16 (f, 16);
			if (nSum + 2 <= nEnd && nEnd <= f.size ())
			{
				f.replace (nSum, 2, B16 (0));
				Bytes Data = f.substr (nHeader, nEnd - nHeader);
				Bytes Pseudo = f.substr (26, 8) + B16 ((u8) f[23]) + B16 (Data.size ());
				bool bPseudo = f[23] == 6 || f[23] == 17;
				f.replace (nSum, 2, B16 (Sum ((bPseudo ? Pseudo : "") + Data)));
			}
		}
		s_pDev->Rx.push_back (f);
		if (i % 4 == 0) Run (1 + (rand () % 50 == 0) * 500);
		while (Socket.Receive (Buffer, sizeof Buffer, MSG_DONTWAIT) > 0) ;
		s_pDev->Tx.clear ();
	}
	Run (5000);
	Check (Alive (Host (60)), "alive");
}

// A listener that is over has no foreign address: a packet to its port
static void ClosedListener ()
{
	Start ();
	THost h = Host (50);
	s_pDev->Rx.push_back (ARP (h, 1, OwnIP));
	new CFunctionTask ([] {
		while (true)
		{
			CSocket Listener (s_pNet, IPPROTO_TCP);
			CIPAddress From;
			u16 nFrom;
			Listener.Bind (9000);
			Listener.Listen ();
			delete Listener.AcceptWithTimeout (&From, &nFrom, 3000);
		}
	});
	for (unsigned i = 0; i < 2000; i++)
	{
		s_pDev->Rx.push_back (Segment (h, 1000 + i, 9000, 1, 1, i % 3 ? ACK : SYN, 1000, ""));
		Run (1);
		s_pDev->Tx.clear ();
	}
	Check (Alive (h), "alive");
}

// Clients that go at any point of the handshake: the next one is served, and
// nothing of them stays
static void Vanish ()
{
	Start ();
	g_nStep = 5000;
	unsigned nServed = 0;
	Serve (21, [&] (CSocket *p) {
		nServed++;
		p->SetOptionSendTimeout (1000000);
		p->Send ("hello", 5, 0);
		u8 Buffer[FRAME_BUFFER_SIZE];
		for (unsigned i = 0; i < 100 && p->Receive (Buffer, sizeof Buffer, MSG_DONTWAIT) >= 0; i++) Sleep (10);
		delete p;
	});
	unsigned nListening = Connections ();
	for (unsigned i = 0; i < 24; i++)
	{
		CClient c (Host (50 + i % 3), 21);
		s_pDev->Rx.push_back (ARP (c.h, 1, OwnIP));
		c.Send (SYN);
		if (i % 4 == 0) c.Send (RST);			// at once
		else if (i % 4 == 1) { Run (20); c.bMute = true; }	// no more of it
		else if (i % 4 == 2) { Run ({&c}, 20); c.Send (RST | ACK); }
		else { Run ({&c}, 20); c.Send (FIN | ACK); c.bMute = true; }
		Run (100);
	}
	Run (300);
	CClient c (Host (60), 21);
	s_pDev->Rx.push_back (ARP (c.h, 1, OwnIP));
	c.Send (SYN);
	Run ({&c}, 30000);
	Check (c.Got == "hello", "the next client is served", c.Got.size ());
	c.Send (FIN | ACK);
	Run ({&c}, 500000);
	Check (Connections () == nListening, "all freed but the listeners", Connections ());
}

// A SYN|ACK lost is sent again
static void LostSYNACK ()
{
	Start ();
	Serve (21, [] (CSocket *p) { p->Send ("hello", 5, 0); Sleep (1000); delete p; });
	CClient c (Host (50), 21);
	unsigned n = 0;
	c.Drop = [&] (int nFlags, unsigned) { return (nFlags & SYN) && ++n == 1; };
	s_pDev->Rx.push_back (ARP (c.h, 1, OwnIP));
	c.Send (SYN);
	Run ({&c}, 10000);
	Check (c.Got == "hello", "connected all the same", c.Got.size ());
}

// A connection reset while its owner is busy; the owner closes it later, when
// another has its place
static void StaleHandle ()
{
	Start ();
	Serve (21, [] (CSocket *p) {
		new CFunctionTask ([p] { Sleep (3000); u8 b[FRAME_BUFFER_SIZE]; p->Receive (b, sizeof b, MSG_DONTWAIT); delete p; });
	});
	std::vector<CClient *> Clients;
	for (unsigned i = 0; i < 30; i++)
	{
		CClient *p = new CClient (Host (50), 21);
		s_pDev->Rx.push_back (ARP (p->h, 1, OwnIP));
		p->Send (SYN);
		Clients.push_back (p);
		Run (Clients, 100);
		if (i % 3 != 2) p->Send (RST | ACK);
	}
	Run (Clients, 2000);
	for (unsigned i = 0; i < 30; i++)
		if (i > 25 && i % 3 == 2) Check (Clients[i]->bOpen && !Clients[i]->bRST, "a connection closed by another's owner", i);
	Run (Clients, 10000);
	CClient c (Host (50), 21);
	c.Send (SYN);
	Run ({&c}, 100);
	Check (c.bOpen, "still listening");
}

// A download: reset while the sender waits; the end lost; a loss now and then;
// the window shut, and the client gone or its update lost
static Bytes s_File;
static int s_nSent;
static void Download (CClient &c, unsigned nSize)
{
	Start ();
	s_File.resize (nSize);
	for (char &b : s_File) b = rand ();
	Serve (20, [] (CSocket *p) {
		p->SetOptionSendTimeout (60000000);
		s_nSent = 0;
		for (size_t i = 0; i < s_File.size () && s_nSent >= 0; i += 1500)
			s_nSent = p->Send (s_File.data () + i, std::min<size_t> (1500, s_File.size () - i), 0);
		delete p;
	});
	s_pDev->Rx.push_back (ARP (c.h, 1, OwnIP));
	c.Send (SYN);
}

static void ResetInSend ()
{
	CClient c (Host (50), 20);
	Download (c, 1000000);
	Run ({&c}, 50);
	c.bMute = true;
	Run ({&c}, 200);
	c.Send (RST | ACK);
	Run (100);
	Check (s_nSent < 0, "Send says so", s_nSent);
}

static void LostFIN ()
{
	CClient c (Host (50), 20);
	c.Drop = [&] (int nFlags, unsigned) { return (nFlags & FIN) && ++c.nFINs <= 2; };
	Download (c, 5000);
	Run ({&c}, 10000);
	Check (c.Got == s_File, "the file", c.Got.size ());
	Check (c.bFIN, "its end, sent again", c.nFINs);
}

static void Losses ()
{
	CClient c (Host (50), 20);
	s_nLoss = 10;
	Download (c, 3000000);
	for (unsigned i = 0; i < 3000 && !c.bFIN && !c.bRST; i++) Run ({&c}, 200);
	Check (c.Got == s_File && c.bFIN, "the file, with 1% lost", c.Got.size ());
}

// A client with little room: its window is smaller than a segment, and of one it takes a part
static void SmallWindow ()
{
	CClient c (Host (50), 20);
	c.nWindow = c.nTakes = 100;
	Download (c, 5000);
	Run ({&c}, 200000);
	Check (c.Got == s_File && c.bFIN, "the file, 100 bytes at a time", c.Got.size ());
}

// A SYN from nowhere for a connection, which gives another size for its segments
static void LateSYN ()
{
	CClient c (Host (50), 20);
	Download (c, 300000);
	Run ({&c}, 50);
	for (unsigned i = 0; i < 20; i++)
	{
		Run ({&c}, 5);
		s_pDev->Rx.push_back (Segment (c.h, c.nFrom, c.nPort, c.nSeq - 70000, 0, SYN, 1000, "", Bytes ("\2\4\0\12", 4)));
	}
	Run ({&c}, 60000);
	Check (c.Got == s_File && c.bFIN, "the file, SYNs in between", c.Got.size ());
}

// What is refused, dropped or given up leaves nothing in memory
extern "C" size_t __sanitizer_get_current_allocated_bytes ();
static void Memory ()
{
	Start ();
	Serve (21, [] (CSocket *p) { delete p; });
	CSocket Socket (s_pNet, IPPROTO_UDP);
	Socket.Bind (5000);
	THost h = Host (50);
	s_pDev->Rx.push_back (ARP (h, 1, OwnIP));
	const u8 Far[4] = {1, 1, 1, 1};
	auto Round = [&] (unsigned n)
	{
		for (unsigned i = 0; i < n; i++)
		{
			Socket.SendTo ("x", 1, 0, CIPAddress (Far), 5000);		// beyond our network
			THost f = {{1, 1, 1, 1}, {2, 0, 0, 0, 0, 9}};
			s_pDev->Rx.push_back (UDP (f, OwnIP, 5000, 5000, "x"));
			s_pDev->Rx.push_back (ARP (Host (51), 1, h.IP));		// (another's)
			s_pDev->Rx.push_back (Segment (h, 9, 21, 1, 0, SYN, 1000, "", "", 15));
			s_pDev->Rx.push_back (Segment (h, 9, 99, 1, 0, SYN, 1000, "", "", 15));
			s_pDev->Rx.push_back (UDP (h, OwnIP, 9, 5001, "x"));		// (no one listens)
			s_pDev->Rx.push_back (IP (h, OwnIP, 47, "x"));
			// a port scan: the handshake reset
			s_pDev->Rx.push_back (Segment (h, 1000 + i, 21, 1, 0, SYN, 1000, ""));
			Run (5);
			s_pDev->Rx.push_back (Segment (h, 1000 + i, 21, 2, 0, RST, 1000, ""));
			Run (5);
			s_pDev->Tx.clear ();
		}
		Run (2000);
		s_pDev->Tx.clear ();
	};
	Round (100);
	size_t nBefore = __sanitizer_get_current_allocated_bytes ();
	Round (500);
	long nMore = (long) (__sanitizer_get_current_allocated_bytes () - nBefore);
	Check (nMore < 50000, "bytes more after 500 rounds", nMore);
}

static void ShutWindow ()
{
	CClient c (Host (50), 20);
	Download (c, 300000);
	Run ({&c}, 20);
	for (unsigned i = 0; i < 5; i++)		// shut a while, and the update lost
	{
		c.nWindow = 0;
		Run ({&c}, 15000);
		c.nWindow = 20000;
		Run ({&c}, 9000);
	}
	Run ({&c}, 60000);
	Check (c.Got == s_File && c.bFIN, "the file, the window shut at times", c.Got.size ());

	CClient d (Host (51), 20);
	s_pDev->Rx.push_back (ARP (d.h, 1, OwnIP));
	d.Send (SYN);
	Run ({&d}, 20);
	d.nWindow = 0;
	Run ({&d}, 1000);
	d.bMute = true;					// and gone
	g_nStep = 5000;
	Run ({&d}, 1200000);
	Check (Connections ("ESTABLISHED") == 0, "a client gone with its window shut: freed", Connections ());
}

// Connect to a host that is there but does not answer (a firewall)
static void Connect ()
{
	Start ();
	THost h = Host (50);
	s_pDev->Rx.push_back (ARP (h, 1, OwnIP));
	int nResult = 1;
	u64 nTook = 0;
	new CFunctionTask ([&] {
		CSocket Socket (s_pNet, IPPROTO_TCP);
		u64 nStart = g_nMicros;
		nResult = Socket.Connect (CIPAddress (h.IP), 20);
		nTook = g_nMicros - nStart;
	});
	Run (15000);
	Check (nResult < 0 && nTook < 11000000, "given up in 10 s", nTook / 1000);
}

static void AddressResolution ()
{
	Start ();
	CSocket Socket (s_pNet, IPPROTO_UDP);
	Socket.Bind (7000);
	auto Send = [&] (u8 n) { return Socket.SendTo ("x", 1, MSG_DONTWAIT, CIPAddress (Host (n).IP), 9); };
	// More absent hosts than the table holds
	for (u8 n = 100; n < 140; n++) Send (n);
	Run (5000);
	Check (Alive (Host (50)), "alive after 40 absent hosts");

	// A late answer takes no one else's timer
	static bool s_bFired;
	s_bFired = false;
	Send (150);
	g_nStep = 850000;				// (the main loop held up: the timer runs, no task does)
	CScheduler::Get ()->Yield ();
	s_pDev->Rx.push_back (ARP (Host (150), 2, OwnIP));
	CTimer::Get ()->StartKernelTimer (100, [] (TKernelTimerHandle, void *, void *) { s_bFired = true; });
	g_nStep = 1000;
	Run (3000);
	Check (s_bFired, "another's timer runs on");

	// A host with another MAC address now
	THost h = Host (50);
	h.MAC[5] = 99;
	Check (Alive (h), "answered at its new MAC address");

	// The address goes while a packet waits for an answer
	Send (160);
	Run (500);
	s_pNet->GetConfig ()->Reset ();
	Run (4000);
}

// A socket no one reads, and a device that takes nothing
static void Unread ()
{
	Start ();
	CSocket Socket (s_pNet, IPPROTO_UDP);
	Socket.Bind (5353);
	THost h = Host (50);
	for (unsigned i = 0; i < 5000; i++)
	{
		s_pDev->Rx.push_back (UDP (h, OwnIP, 9, 5353, "x"));
		if (i % 100 == 0) Run (2);
	}
	Run (10);
	u8 Buffer[FRAME_BUFFER_SIZE];
	unsigned n = 0;
	while (Socket.Receive (Buffer, sizeof Buffer, MSG_DONTWAIT) > 0) n++;
	Check (0 < n && n < 1000, "datagrams kept", n);
	s_pDev->Rx.push_back (UDP (h, OwnIP, 9, 5353, "y"));
	Run (10);
	Check (Socket.Receive (Buffer, sizeof Buffer, MSG_DONTWAIT) == 1, "then read again");
}

// network.local_only: hosts beyond the router, whose packets come from its MAC address
static void LocalOnly ()
{
	Start ();
	CNetConfig *pConfig = s_pNet->GetConfig ();
	Serve (21, [] (CSocket *p) { delete p; });
	CSocket Socket (s_pNet, IPPROTO_UDP);
	Socket.Bind (7000);
	Socket.SetOptionBroadcast (TRUE);
	THost r = Host (1);
	s_pDev->Rx.push_back (ARP (r, 1, OwnIP));
	Run (20);
	auto Far = [&] (u8 a, u8 b, u8 c, u8 d) { THost h = r; const u8 IP[4] = {a, b, c, d}; memcpy (h.IP, IP, 4); return h; };
	auto Answers = [&] (const Bytes &f) {			// frames sent for f
		s_pDev->Tx.clear ();
		s_pDev->Rx.push_back (f);
		Run (100);
		return s_pDev->Tx.size ();
	};
	auto Takes = [&] (const THost &h, const u8 *pTo) {	// is a datagram from h given to its socket?
		u8 Buffer[FRAME_BUFFER_SIZE];
		s_pDev->Rx.push_back (UDP (h, pTo, 9, 7000, "x"));
		Run (20);
		return Socket.Receive (Buffer, sizeof Buffer, MSG_DONTWAIT) == 1;
	};
	auto Sends = [&] (const u8 *pTo) {			// the MAC address it goes to, "" if to none
		s_pDev->Tx.clear ();
		int nResult = Socket.SendTo ("x", 1, MSG_DONTWAIT, CIPAddress (pTo), 9);
		Run (20);
		Check ((nResult == 1) == !s_pDev->Tx.empty (), "SendTo says if it was sent", nResult);
		return s_pDev->Tx.empty () ? Bytes () : s_pDev->Tx[0].substr (0, 6);
	};
	const u8 All[4] = {255, 255, 255, 255}, Subnet[4] = {192, 168, 1, 255}, Group[4] = {224, 0, 0, 251};
	const THost Beyond[] = {Far (8, 8, 8, 8), Far (192, 168, 0, 255), Far (192, 168, 2, 0), Far (10, 0, 0, 1)};

	for (const THost &h : Beyond)
	{
		long n = &h - Beyond;
		Check (Answers (Ping (h)) == 0, "a ping from beyond is not answered", n);
		Check (Answers (Segment (h, 9, 21, 1, 0, SYN, 1000, "")) == 0, "nor a connection", n);
		Check (Answers (Segment (h, 9, 99, 1, 0, SYN, 1000, "")) == 0, "nor one refused", n);
		Check (!Takes (h, OwnIP) && !Takes (h, Subnet), "nor a datagram taken", n);
		Check (Sends (h.IP) == "", "nothing is sent there, nor asked of the router", n);
	}
	// (a router that says another one is the way there)
	Bytes Redirect =   Bytes ("\5\1\0\0\xC0\xA8\1\2", 8) + IPHeader (Host (233), Beyond[0].IP, 17, 28)
			 + Bytes (8, '\0');
	Redirect.replace (2, 2, B16 (Sum (Redirect)));
	Check (Answers (IP (r, OwnIP, 1, Redirect)) == 0 && Sends (Beyond[0].IP) == "", "nor after a redirect");
	int nResult = 1;
	new CFunctionTask ([&] { nResult = CSocket (s_pNet, IPPROTO_TCP).Connect (CIPAddress (Beyond[0].IP), 80); });
	s_pDev->Tx.clear ();
	Run (15000);
	Check (nResult < 0 && s_pDev->Tx.empty (), "no connection to beyond is made", s_pDev->Tx.size ());

	Check (Alive (r) && Alive (Host (254)), "the router and the last host here are answered");
	Check (Answers (Segment (r, 9, 21, 1, 0, SYN, 1000, "")) > 0, "and connect");
	Check (Takes (r, OwnIP) && Takes (r, Subnet) && Takes (r, All), "and are heard");
	Check (Takes (Beyond[3], All), "as is what is sent to all on this link, whoever sent it");
	Check (Sends (r.IP) == Raw (r.MAC, 6) && Sends (Subnet) == Bytes (6, '\xFF') && Sends (All) == Bytes (6, '\xFF')
	       && Sends (Group) == Bytes ("\1\0\x5E\0\0\xFB", 6), "and sent to");

	pConfig->SetLocalOnly (FALSE);
	Check (Answers (Ping (Beyond[3])) == 1 && Takes (Beyond[3], OwnIP) && Sends (Beyond[3].IP) == Raw (r.MAC, 6),
	       "with local_only off, through the router");
}

// A DHCP server at 192.168.NET.1, or elsewhere (pServer: behind a relay);
// answers what the unit sent, returns how much
static unsigned DHCPServer (u8 nNet, bool bRouter, const u8 *pServer = nullptr, unsigned nLease = 86400)
{
	unsigned n = 0;
	const u8 All[4] = {255, 255, 255, 255};
	THost h = {{192, 168, nNet, 1}, {2, 0, 0, 0, nNet, 1}};
	Bytes Net = Raw (h.IP, 3);
	if (pServer) memcpy (h.IP, pServer, 4);
	for (Bytes &f : s_pDev->Tx)
	{
		if (f.size () < 300 || f[23] != 17 || W16 (f, 36) != 67) continue;
		bool bDiscover = f[34 + 8 + 240 + 2] == 1;
		if (bDiscover) Check (W32 (f, 26) == 0, "a DISCOVER comes from 0.0.0.0", W32 (f, 26));
		Bytes m = f.substr (42, 240);
		m[0] = 2;
		m.replace (16, 4, Net + "\x64");
		m +=   Bytes ("\x35\1", 2) + (bDiscover ? "\2" : "\5") + "\x36\4" + Raw (h.IP, 4) + "\1\4" + Raw (Mask, 4)
		     + "\x33\4" + B32 (nLease) + (bRouter ? "\3\4" + Raw (h.IP, 4) + "\6\4" + Raw (h.IP, 4) : "") + "\xFF";
		s_pDev->Rx.push_back (UDP (h, All, 67, 68, m));
		n++;
	}
	s_pDev->Tx.clear ();
	return n;
}

static void DHCP ()
{
	Start (true);
	auto Address = [] { return Raw (s_pNet->GetConfig ()->GetIPAddress ()->Get (), 4); };
	for (unsigned i = 0; i < 100; i++) { Run (100); DHCPServer (7, false); }
	Check (Address () == "\xC0\xA8\x07\x64", "an address from a server with no router");
	Serve (21, [] (CSocket *p) { Sleep (100); delete p; });
	unsigned n = 0;
	for (unsigned i = 0; i < 300; i++) { Run (100); n += DHCPServer (8, true); }
	Check (n == 0, "not asked again at once", n);
	s_pDev->bUp = false;				// the cable to another router
	Run (3000);
	s_pDev->bUp = true;
	for (unsigned i = 0; i < 100; i++) { Run (100); DHCPServer (8, true); }
	Check (Address () == "\xC0\xA8\x08\x64", "another network's address, once the link is back");
	// ... where what listened before is reached
	THost h = {{192, 168, 8, 50}, {2, 0, 0, 0, 0, 50}};
	const u8 Now[4] = {192, 168, 8, 100};
	s_pDev->Rx.push_back (ARP (h, 1, Now));
	Bytes s = B16 (999) + B16 (21) + B32 (1) + B32 (0) + Bytes ("\x50\2\4\0\0\0\0\0", 8);
	s.replace (16, 2, B16 (PseudoSum (h, Now, 6, s)));
	s_pDev->Rx.push_back (IP (h, Now, 6, s));
	Run (20);
	bool bAnswered = false;
	for (Bytes &f : s_pDev->Tx) bAnswered |= f[23] == 6 && f[47] == (SYN | ACK);
	Check (bAnswered, "a listener from before the new address answers");
}

// A server on another network, behind a relay: the address is kept, though the
// server itself is not spoken to (its lease is renewed by a broadcast)
static void DHCPRelay ()
{
	Start (true);
	const u8 Server[4] = {10, 0, 0, 1};
	unsigned nAsked = 0, nLost = 0;
	for (unsigned i = 0; i < 25000; i++)
	{
		Run (100);
		nAsked += DHCPServer (7, false, Server, 800);
		if (i > 200 && s_pNet->GetConfig ()->GetIPAddress ()->IsNull ()) nLost++;
	}
	Check (nAsked >= 4 && nLost == 0, "the lease renewed, the address never lost", nAsked * 10000 + nLost);
}

// Its lease half over and the server silent, the unit is taken to another network
static void DHCPMoved ()
{
	Start (true);
	auto Address = [] { return Raw (s_pNet->GetConfig ()->GetIPAddress ()->Get (), 4); };
	for (unsigned i = 0; i < 100; i++) { Run (100); DHCPServer (7, true); }
	Check (Address () == "\xC0\xA8\x07\x64", "an address");
	g_nStep = 200000;
	for (unsigned i = 0; i < 43400; i++) { Run (1000); s_pDev->Tx.clear (); }
	s_pDev->bUp = false;
	Run (10000);
	s_pDev->bUp = true;
	g_nStep = 20000;
	unsigned nSeconds = 0;
	for (; nSeconds < 3600 && Address () != "\xC0\xA8\x08\x64"; nSeconds++)
	{
		Run (1000);
		// (this server knows nothing of the old address)
		for (Bytes &f : s_pDev->Tx) if (f.size () > 300 && W16 (f, 36) == 67 && W32 (f, 42 + 12) != 0) f.resize (100);
		DHCPServer (8, true);
	}
	Check (nSeconds < 300, "the other network's address within 5 minutes", nSeconds);
}

// A SYN that comes twice: the second goes to the connection it made, not to a
// listener in a lower place, which would answer for the client
static void RepeatedSYN ()
{
	Start ();
	Serve (21, [] (CSocket *p) {
		new CFunctionTask ([p] {
			u8 b[FRAME_BUFFER_SIZE];
			for (int n; (n = p->Receive (b, sizeof b, 0)) > 0; ) p->Send (b, n, 0);
			delete p;
		});
	});
	for (unsigned i = 0; i < 6; i++)
	{
		CClient a (Host (51), 21), b (Host (50), 21);
		s_pDev->Rx.push_back (ARP (a.h, 1, OwnIP));
		a.Send (SYN);
		Run ({&a}, 50);
		a.Send (FIN | ACK);
		Run ({&a}, 70000);			// (its place is free again)
		b.Send (SYN);
		Run ({&b}, 50);
		b.Drop = [] (int nFlags, unsigned) { return (nFlags & SYN) != 0; };	// (it is connected)
		s_pDev->Rx.push_back (Segment (b.h, b.nFrom, 21, b.nSeq - 1, 0, SYN, 60000, ""));
		Run ({&b}, 300);
		b.Got.clear ();
		b.Send (PSH | ACK, "hello");
		Run ({&b}, 300);
		Check (b.Got == "hello" && !b.bRST, "a connection goes on after its SYN comes again", i);
		b.Send (RST | ACK);
		Run (100);
	}
}

// Closed by us, with more to send, to one that is there and reads no more
static void Unreading ()
{
	Start ();
	Serve (23, [] (CSocket *p) {
		p->SetOptionSendTimeout (1000000);
		Bytes s (1400, 'x');
		for (unsigned i = 0; i < 100 && p->Send (s.data (), s.size (), MSG_DONTWAIT) > 0; i++) Sleep (20);
		delete p;
	});
	unsigned nListening = Connections ();
	CClient c (Host (50), 23);
	s_pDev->Rx.push_back (ARP (c.h, 1, OwnIP));
	c.Send (SYN);
	Run ({&c}, 100);
	c.nWindow = 0;
	g_nStep = 5000;
	Run ({&c}, 900000);
	Check (Connections () == nListening, "given up", Connections ());
}

// No one listens yet: the next datagram is sent all the same
static void Unreachable ()
{
	Start ();
	THost h = Host (50);
	s_pDev->Rx.push_back (ARP (h, 1, OwnIP));
	Run (20);
	CSocket Connected (s_pNet, IPPROTO_UDP), Bound (s_pNet, IPPROTO_UDP);
	Connected.Connect (CIPAddress (h.IP), 1999);
	Bound.Bind (5005);
	for (CSocket *p : {&Connected, &Bound})
	{
		auto Send = [&] { return p == &Bound ? p->SendTo ("abc", 3, MSG_DONTWAIT, CIPAddress (h.IP), 1999) : p->Send ("abc", 3, MSG_DONTWAIT); };
		s_pDev->Tx.clear ();
		Send ();
		Run (20);
		Bytes s = Bytes ("\3\3\0\0\0\0\0\0", 8) + s_pDev->Tx.back ().substr (14, 28);	// (port unreachable)
		s.replace (2, 2, B16 (Sum (s)));
		s_pDev->Rx.push_back (IP (h, OwnIP, 1, s));
		Run (1000);
		s_pDev->Tx.clear ();
		int nResult = Send ();
		Run (20);
		Check (nResult == 3 && s_pDev->Tx.size () == 1, "sent after an answer that no one listens", nResult);
	}
}

// ---- Our services

static void StartFTP ()
{
	Start ();
	g_Disk["SD:/a.lua"] = Bytes (50000, 'K');
	new CFTPDaemon (OpenPort (IPPROTO_TCP, 21), "u", "p", "SD:w.conf", 9000, 9015);
	new CTelnetConsole (OpenPort (IPPROTO_TCP, 23));
	Run (20);
}

struct CFTPClient : CClient
{
	CFTPClient (u8 n = 50) : CClient (Host (n), 21)
	{
		s_pDev->Rx.push_back (ARP (h, 1, OwnIP));
		Send (SYN);
		Run ({this}, 50);
		Do ("USER u");
		Do ("PASS p");
	}
	Bytes Do (const char *p, unsigned nMs = 50)
	{
		Got.clear ();
		Send (PSH | ACK, Bytes (p) + "\r\n");
		Run ({this}, nMs);
		return Got.substr (0, 3);
	}
	u16 PASV ()
	{
		int n[6] = {};
		Do ("PASV");
		sscanf (Got.c_str (), "227 Entering passive mode (%d,%d,%d,%d,%d,%d)", n, n + 1, n + 2, n + 3, n + 4, n + 5);
		return n[4] * 256 + n[5];
	}
};

static void FTPUpload ()
{
	StartFTP ();
	const char *Ends[] = {"whole", "killed", "ABOR", "reset"};
	for (unsigned i = 0; i < 4; i++)
	{
		CFTPClient c;
		CClient d (c.h, c.PASV ());
		d.Send (SYN);
		Run ({&c, &d}, 20);
		Check (c.Do ("STOR SD/a.lua") == "150", "STOR", i);
		for (unsigned n = 0; n < 20; n++) { d.Send (PSH | ACK, Bytes (1000, 'n')); Run ({&c, &d}, 5); }
		c.Got.clear ();
		if (i == 2) c.Send (PSH | ACK, "\xFF\xF4\xFF\xF2" "ABOR\r\n");
		d.Send (i == 3 ? RST | ACK : FIN | ACK);
		if (i == 1) c.Send (FIN | ACK);
		Run ({&c, &d}, 300);
		Bytes Is = g_Disk["SD:/a.lua"];
		Check (g_Disk.size () == 1 && (i == 0 ? Is == Bytes (20000, 'n') : Is == Bytes (50000, 'K')), Ends[i], Is.size ());
		if (i == 0) Check (c.Got.substr (0, 3) == "226", "stored: 226");
		if (i == 2) Check (c.Got.substr (0, 3) == "451" && c.Got.find ("\n226") != Bytes::npos, "ABOR's replies");
		if (i != 1) c.Send (RST | ACK);
		Run (200);
		g_Disk["SD:/a.lua"] = Bytes (50000, 'K');
	}
}

static void FTPData ()
{
	StartFTP ();
	{
		CFTPClient c;				// behind NAT: its PORT is refused
		c.PASV ();
		Check (c.Do ("PORT 172,20,0,5,200,10") == "501", "PORT of another");
		Check (c.Do ("LIST") == "150" && c.Got.find ("\r\n425") != Bytes::npos, "then LIST: 425 at once");
		c.PASV ();				// passive ports shut; the client killed, then opened again
		c.Do ("RETR SD/a.lua", 1000);
		c.Send (RST | ACK);
		Run (300);
	}
	{
		CFTPClient c;
		Check (c.Do ("PWD") == "257", "in again at once");
		c.Do ("PORT 192,168,1,50,200,10");	// active, and a firewall
		c.Do ("LIST", 12000);
		Check (c.Got.find ("\r\n425") != Bytes::npos, "active, a firewall: 425 in 10 s");
		CClient d (c.h, c.PASV ());
		d.Send (SYN);
		Run ({&c, &d}, 20);
		c.Do ("RETR SD/a.lua", 20);
		Run ({&c, &d}, 500);
		Check (d.Got == g_Disk["SD:/a.lua"] && d.bFIN, "RETR", d.Got.size ());
	}
}

// Names: a rename to another volume, the folder itself by any other name; a
// folder that is not there, or cannot be read to its end
static void FTPFiles ()
{
	StartFTP ();
	g_Disk["SD:/lua/b.lua"] = g_Disk["SD:/lua/c.lua"] = "x";
	CFTPClient c;
	Check (c.Do ("RNFR /SD/a.lua") == "350" && c.Do ("RNTO /USB/b.lua") == "553", "a rename to another volume is refused");
	Check (g_Disk.count ("SD:/a.lua") && !g_Disk.count ("SD:/b.lua"), "and the file is where it was");
	Check (c.Do ("RNFR /SD/a.lua") == "350" && c.Do ("RNTO /sd/z.lua") == "250" && g_Disk.count ("SD:/z.lua"), "renamed");
	c.Do ("CWD /SD");
	for (const char *p : {"lua/.", "lua\\.", "lua\\x\\..", "lua\\", "lua/", "", "."})
		Check (c.Do ((Bytes ("RNFR ") + p).c_str ()) == "550", p);
	Check (c.Do ("RNFR lua\\b.lua") == "350", "a file, with a backslash");

	auto List = [&] (const char *pFolder) {
		CClient d (c.h, c.PASV ());
		d.Send (SYN);
		Run ({&c, &d}, 20);
		c.Do ((Bytes ("NLST ") + pFolder).c_str (), 20);
		Run ({&c, &d}, 500);
		size_t n = c.Got.find ("\r\n");
		return d.Got + (n == Bytes::npos ? "" : c.Got.substr (n + 2, 3));
	};
	Check (List ("/SD/lua") == "b.lua\r\nc.lua\r\n226", "a folder listed");
	Check (List ("/SD/nowhere") == "451", "one that is not there is no empty folder");
	g_BadFile = "SD:/lua/c.lua";
	Check (List ("/SD/lua") == "b.lua\r\n451", "one read half way is not whole");
}

// A client resets as it takes the console over, at each ms of the end
static void Telnet ()
{
	StartFTP ();
	for (unsigned nMs = 985; nMs < 1015; nMs++)
	{
		CClient a (Host (50), 23), b (Host (51), 23);
		s_pDev->Rx.push_back (ARP (a.h, 1, OwnIP));
		s_pDev->Rx.push_back (ARP (b.h, 1, OwnIP));
		a.Send (SYN);
		Run ({&a, &b}, 30);
		b.Send (SYN);
		for (unsigned i = 0; i < nMs; i++) { Run (1); b.Poll (); a.Poll (); }
		b.Send (RST | ACK);
		Run ({&a, &b}, 50);
		a.Send (RST | ACK);
		Run (1200);
	}
	CClient c (Host (52), 23);
	s_pDev->Rx.push_back (ARP (c.h, 1, OwnIP));
	c.Send (SYN);
	Run ({&c}, 2000);
	Check (c.Got.find ("MiniDexed console") != Bytes::npos, "the console answers");
}

// What the RTP-MIDI server gives on, and its sessions' ends
static std::vector<Bytes> s_Played;
static unsigned s_nEnds;
static struct : CNetMIDIHandler
{
	CMIDIParser Parser {[] (const u8 *p, size_t n, void *) { s_Played.push_back (Bytes ((const char *) p, n)); }, 0};
	void OnMIDIData (const u8 *p, size_t n) override { Parser.Parse (p, n); }
	void OnMIDISessionEnd () override { Parser.Reset (); s_nEnds++; }
	void OnMIDIPoll () override {}
} s_Handler;
static CAppleMIDIParticipant *s_pRTP;

// An RTP-MIDI program: control from nPort, MIDI from the next
struct CInitiator
{
	THost h;
	u16 nPort, nSequence = 100;
	u32 nSSRC;
	unsigned nOK = 0, nNo = 0, nCK = 0;
	CInitiator (u16 nPort_, u32 nSSRC_) : h (Host (50)), nPort (nPort_), nSSRC (nSSRC_)
	{
		s_pDev->Rx.push_back (ARP (h, 1, OwnIP));
	}
	void Send (int n, const Bytes &Data) { s_pDev->Rx.push_back (UDP (h, OwnIP, nPort + n, 5004 + n, Data)); }
	void Invite (int n) { Send (n, Bytes ("\xFF\xFFIN\0\0\0\2", 8) + B32 (nSSRC * 7) + B32 (nSSRC) + Bytes ("Mac\0", 4)); Wait (20); }
	void Connect () { Invite (0); Invite (1); }
	void Sync () { Send (1, Bytes ("\xFF\xFF" "CK", 4) + B32 (nSSRC) + Bytes (4, '\0') + Bytes (24, '\1')); Wait (20); }
	Bytes Packet (const Bytes &Command, const Bytes &Journal = "")
	{
		return   Bytes ("\x80\x61", 2) + B16 (nSequence++) + B32 (0) + B32 (nSSRC)
		       + (char) ((Journal.empty () ? 0 : 0x40) | Command.size ()) + Command + Journal;
	}
	bool Note () { s_Played.clear (); Send (1, Packet ("\x90\x3C\x64")); Wait (20); return !s_Played.empty (); }
	void Wait (unsigned nMs)
	{
		Run (nMs);
		for (Bytes &f : s_pDev->Tx)
		{
			if (f.size () < 46 || W16 (f, 12) != 0x800 || f[23] != 17 || (W16 (f, 36) & ~1) != nPort) continue;
			Bytes What = f.substr (44, 2);
			nOK += What == "OK"; nNo += What == "NO"; nCK += What == "CK";
		}
		s_pDev->Tx.clear ();
	}
};

static void StartRTP ()
{
	Start ();
	s_pRTP = new CAppleMIDIParticipant (OpenPort (IPPROTO_UDP, 5004), OpenPort (IPPROTO_UDP, 5005),
					    new CBcmRandomNumberGenerator, &s_Handler, "md");
	Run (10);
}

static void RTP ()
{
	StartRTP ();
	CInitiator a (5004, 7);
	a.Connect ();
	Check (a.nOK == 2 && a.Note (), "invited, and played");
	a.Invite (1);
	Check (a.nOK == 3, "the answer lost: again");
	a.Invite (0);				// (late, or repeated on the way)
	a.Sync ();
	Check (a.nOK == 4 && a.nCK == 1 && s_nEnds == 0 && a.Note (), "the first invitation again: the same session");

	// Another program of that computer: refused while the first is there
	CInitiator b (6004, 9);
	b.Invite (0);
	Check (b.nOK == 0 && b.nNo == 1 && a.Note (), "a second program is refused, the first plays on");
	CInitiator c (5004, 8);			// (the first, started again)
	c.Connect ();
	Check (c.nOK == 2 && s_nEnds == 1 && c.Note (), "the first with a new session: at once");
	c.Wait (16000);
	b.Connect ();
	Check (b.nOK == 2 && s_nEnds == 2 && b.Note (), "the first silent for a while: the second is let in");
}

// A client that syncs once a minute, as the protocol asks at least, and plays
static void RTPSync ()
{
	StartRTP ();
	CInitiator a (5004, 7);
	a.Connect ();
	a.Sync ();
	for (unsigned i = 0; i < 4; i++)
	{
		g_nStep = 5000;
		a.Wait (60200);
		g_nStep = 1000;
		a.Sync ();
	}
	Check (a.nCK == 5 && s_nEnds == 0, "the session goes on with a sync a minute", a.nCK);
	for (unsigned i = 0; i < 200; i++) { g_nStep = 5000; a.Wait (980); g_nStep = 1000; a.Note (); }
	Check (s_nEnds == 0 && a.Note (), "and with notes alone");

	// The Wi-Fi gone for longer than a session lasts
	g_nStep = 5000;
	a.Wait (100000);
	g_nStep = 1000;
	Check (s_nEnds == 1 && !s_pRTP->IsConnected (), "ended when nothing comes");
	CInitiator Other (5004, 99);
	Other.Sync ();
	Check (Other.nCK == 0 && !s_pRTP->IsConnected (), "one that never had it does not take it up");
	Check (a.Note (), "its notes play again when it is back");
	a.Sync ();
	Check (a.nCK == 6, "and its syncs are answered", a.nCK);
	a.Send (0, Bytes ("\xFF\xFF" "BY\0\0\0\2", 8) + B32 (7 * 7) + B32 (7));
	a.Wait (20);
	Check (s_nEnds == 2 && !a.Note (), "but not after its goodbye");
}

// Notes and pedals over a network that loses, repeats and reorders, from a
// sender with a recovery journal (chapters C and N, from the session's start)
static void RTPLossy (unsigned nSeed)
{
	srand (nSeed);
	auto R = [] (unsigned n) { return (unsigned) rand () % n; };
	StartRTP ();
	CInitiator a (5004, 7);
	a.Connect ();
	std::map<int, bool> Notes;		// as last sent
	int nPedal = -1;
	std::multimap<u64, Bytes> OnTheWay;
	unsigned nLoss = 50 + R (4) * 50, nRepeat = R (3) * 50, nLate = R (3) * 100;
	auto Journal = [&] {
		Bytes Logs, C;
		u8 Off[16] = {};
		int nLow = 15, nHigh = 0, nLogs = 0;
		for (auto &n : Notes)
		{
			if (n.second) { Logs += Bytes (1, n.first) + "\x64"; nLogs++; continue; }
			Off[n.first / 8] |= 0x80 >> n.first % 8;
			nLow = std::min (nLow, n.first / 8);
			nHigh = std::max (nHigh, n.first / 8);
		}
		if (nPedal >= 0) C = Bytes ("\0\x40", 2) + (char) nPedal;
		Bytes N = Bytes (1, nLogs) + (char) (nLow << 4 | nHigh) + Logs;
		for (int i = nLow; i <= nHigh; i++) N += (char) Off[i];
		if (Notes.empty ()) N = "";
		unsigned nLength = 3 + C.size () + N.size ();
		return   Bytes ("\x20\0\x64", 3) + B16 (nLength)
		       + (char) ((C.empty () ? 0 : 0x40) | (N.empty () ? 0 : 8)) + C + N;
	};
	auto Send = [&] (const Bytes &Command) {
		Bytes f = a.Packet (Command, nPedal < 0 && Notes.empty () ? Bytes () : Journal ());
		u64 nAt = g_nMicros + (R (1000) < nLate ? R (60000) : 0);
		if (R (1000) >= nLoss) OnTheWay.insert ({nAt, f});
		if (R (1000) < nRepeat) OnTheWay.insert ({nAt + R (90000), f});
	};
	auto Pass = [&] (unsigned nMs) {
		for (; nMs > 0; nMs--)
		{
			for (; !OnTheWay.empty () && OnTheWay.begin ()->first <= g_nMicros; OnTheWay.erase (OnTheWay.begin ()))
				a.Send (1, OnTheWay.begin ()->second);
			a.Wait (1);
		}
	};
	std::vector<int> Down;
	bool bPedal = false;
	auto Off = [&] (unsigned i) {
		int n = Down[i];
		Down.erase (Down.begin () + i);
		Send (Bytes ("\x80", 1) + (char) n + "\x40");
		Notes[n] = false;
	};
	auto Pedal = [&] { bPedal = !bPedal; Send (Bytes ("\xB0\x40", 2) + (char) (bPedal ? 127 : 0)); nPedal = bPedal ? 127 : 0; };
	for (unsigned i = 0; i < 400; i++)
	{
		int n = 40 + R (30);
		if (R (10) == 0) Pedal ();
		else if (!Down.empty () && R (2)) Off (R (Down.size ()));
		else if (!Notes[n]) { Down.push_back (n); Send (Bytes ("\x90", 1) + (char) n + "\x64"); Notes[n] = true; }
		Pass (R (20));
	}
	while (!Down.empty ()) { Off (0); Pass (2); }
	if (bPedal) Pedal ();
	Pass (200);
	a.Send (1, a.Packet ("\xD0\x01", Journal ()));	// (one that comes: its journal has the rest)
	a.Wait (20);
	std::map<int, bool> Held;
	int nHeld = 0, nPedalIs = 0;
	for (Bytes &m : s_Played)
	{
		u8 s = m[0];
		if (s == 0x90 || s == 0x80) Held[m[1]] = s == 0x90;
		if (s == 0xB0) nPedalIs = m[2];
	}
	for (auto &n : Held) nHeld += n.second;
	Check (nHeld == 0, "notes held at the end", nHeld);
	Check (nPedalIs == 0, "the pedal down at the end", nPedalIs);
}
static void RTPLosses () { for (unsigned i = 1; i <= 12; i++) s_nFailed += !Case (("rtp-losses, seed " + std::to_string (i)).c_str (), [=] { RTPLossy (i); }); }

// A page in a browser: its request, and its frames, masked
static CWebMIDIServer *s_pWeb;
struct CPage : CClient
{
	CPage (u8 n, const char *pOrigin = "file://", const char *pKey = "dGhlIHNhbXBsZSBub25jZQ==") : CClient (Host (n), 8080)
	{
		s_pDev->Rx.push_back (ARP (h, 1, OwnIP));
		Send (SYN);
		Run ({this}, 30);
		Bytes Request = Bytes ("GET / HTTP/1.1\r\nHost: x\r\nupgrade: WebSocket\r\nConnection: Upgrade\r\n") + (pOrigin ? Bytes ("Origin: ") + pOrigin + "\r\n" : "")
			+ "Sec-WebSocket-Version: 13\r\nSec-WebSocket-Key: " + pKey + "\r\n\r\n";
		Send (PSH | ACK, Request.substr (0, 40));		// (in two parts)
		Run ({this}, 30);
		Send (PSH | ACK, Request.substr (40));
		Run ({this}, 60);
	}
	bool Yes () { return Got.find ("101 Switching") != Bytes::npos; }
	static Bytes Frame (int nCode, const Bytes &Data, bool bFinal = true)
	{
		Bytes f (1, (char) ((bFinal ? 0x80 : 0) | nCode)), Mask ("\x11\xF2\x33\x84", 4);
		if (Data.size () < 126) f += (char) (0x80 | Data.size ());
		else f += (char) (0x80 | 126) + B16 (Data.size ());
		f += Mask;
		for (size_t i = 0; i < Data.size (); i++) f += (char) (Data[i] ^ Mask[i & 3]);
		return f;
	}
	void Says (const Bytes &f) { Got.clear (); Send (PSH | ACK, f); Run ({this}, 30); }
};

static void StartWeb (const char *pOrigins)
{
	Start ();
	s_pWeb = new CWebMIDIServer (OpenPort (IPPROTO_TCP, 8080), &s_Handler, pOrigins);
	Run (30);
}

static void Web ()
{
	StartWeb ("https://b.example https://a.example");
	{
		CPage p (50);
		Check (p.Yes () && p.Got.find ("Sec-WebSocket-Accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo=\r\n\r\n") != Bytes::npos, "RFC 6455's own example");
		Check (s_pWeb->IsConnected (), "connected");
		s_Played.clear ();
		p.Says (CPage::Frame (2, "\x90\x3C\x64"));
		Check (s_Played.size () == 1 && s_Played[0] == "\x90\x3C\x64", "a note");
		// a message over frames and segments, a ping between its parts
		Bytes SysEx = "\xF0" + Bytes (3000, 'a') + "\xF7", All = CPage::Frame (2, SysEx.substr (0, 200), false) + CPage::Frame (9, "hey")
			+ CPage::Frame (0, SysEx.substr (200, 1000), false) + CPage::Frame (0, "", false) + CPage::Frame (0, SysEx.substr (1200));
		s_Played.clear ();
		p.Got.clear ();
		for (size_t i = 0; i < All.size (); i += 701) { p.Send (PSH | ACK, All.substr (i, 701)); Run ({&p}, 10); }
		Check (s_Played.size () == 1 && s_Played[0] == SysEx, "a long SysEx in parts", s_Played.size ());
		Check (p.Got == "\x8A\3hey", "a pong", p.Got.size ());
		p.Got.clear ();
		s_pWeb->SendMIDI ((const u8 *) SysEx.data (), SysEx.size ());
		Run ({&p}, 30);
		Check (p.Got.size () == SysEx.size () + 3 * 4 - 0 && p.Got.substr (0, 4) == Bytes ("\x82\x7E\4\0", 4), "sent in frames", p.Got.size ());

		// another takes it; what the first held is let go
		unsigned nEnds = s_nEnds;
		CPage q (51, nullptr);
		Run ({&p, &q}, 50);
		Check (q.Yes () && s_nEnds == nEnds + 1, "taken by a new one");
		Check (p.bFIN || p.bRST, "the first is told");
		q.Says (CPage::Frame (8, "\3\xE8"));
		Run ({&q}, 50);
		Check (!s_pWeb->IsConnected () && s_nEnds == nEnds + 2, "closed by the page");
	}
	const struct { const char *p; bool b; } Origins[] = { {"https://a.example", true}, {"HTTPS://A.example", true}, {"null", true}, {"http://localhost:8000", true},
		{"http://127.0.0.1", true}, {"https://a.example.evil.example", false}, {"http://localhost.evil.example", false}, {"https://evil.example", false}, {"https://a.exampl", false},
		{"file://evil", false} };
	for (auto &o : Origins)
	{
		CPage p (52, o.p);
		Check (p.Yes () == o.b, o.p);
		if (!o.b) Check (p.Got.find ("403") != Bytes::npos && p.bFIN, "refused and closed");
		p.Send (RST | ACK);
		Run ({&p}, 50);
	}
	// one that is there, and another that is refused or says nothing: the first plays on
	CPage p (50);
	{ CPage evil (53, "https://evil.example"); }
	CClient slow (Host (54), 8080);
	s_pDev->Rx.push_back (ARP (slow.h, 1, OwnIP));
	slow.Send (SYN);
	Run ({&p, &slow}, 20);
	slow.Send (PSH | ACK, "GET / HTTP/1.1\r\n");
	Run ({&p, &slow}, 200);
	s_Played.clear ();
	p.Says (CPage::Frame (2, "\x90\x3C\x64"));
	Check (s_Played.size () == 1, "plays on beside them");
	Run ({&p, &slow}, 5500);
	Check (slow.bFIN || slow.bRST, "one that never ends its request is closed");
	// a page that goes without a word: its notes are let go
	unsigned nEnds = s_nEnds;
	p.bMute = true;
	Run ({&p}, 31000);
	Check (!s_pWeb->IsConnected () && s_nEnds == nEnds + 1, "one that has vanished");
	CPage last (55);
	Check (last.Yes (), "and the next is served");
}

// What no browser sends: the connection ends, and nothing else
static void WebFrames ()
{
	StartWeb ("*");
	const Bytes Bad[] = { "\x82\3abc", "\xC2\x80\1\2\3\4", CPage::Frame (1, "text"), CPage::Frame (3, ""), CPage::Frame (9, Bytes (126, 'x')), CPage::Frame (9, "x", false) };
	for (const Bytes &f : Bad)
	{
		CPage p (50);
		Check (p.Yes (), "open");
		p.Says (f);
		Run ({&p}, 50);
		Check (!s_pWeb->IsConnected () && (p.bFIN || p.bRST), "ended");
	}
	{ CPage p (50, "x", "short"); Check (p.Got.find ("426") != Bytes::npos, "a bad key"); }
	{ CClient p (Host (51), 8080); s_pDev->Rx.push_back (ARP (p.h, 1, OwnIP)); p.Send (SYN); Run ({&p}, 30);
	  for (unsigned i = 0; i < 3; i++) { p.Send (PSH | ACK, Bytes (1000, 'x')); Run ({&p}, 30); }
	  Check (p.bFIN || p.bRST, "a request with no end"); }
	// a length of 64 bits: taken as it comes, never stored
	CPage p (52);
	s_Played.clear ();
	p.Says (Bytes ("\x82\xFF\xFF\xFF\xFF\xFF\xFF\xFF\xFF\xFF\0\0\0\0\x90\x3C\x64", 17));
	Check (s_Played.size () == 1 && s_pWeb->IsConnected (), "a frame said to be endless");

	// the reader alone, with noise
	struct : CWebSocketReader::CHandler { size_t n = 0; void OnData (const u8 *, size_t k) override { n += k; } void OnPing (const u8 *, size_t k) override { n += k; } } Sink;
	srand (1);
	for (unsigned i = 0; i < 200000; i++)
	{
		CWebSocketReader r;
		u8 *b = new u8[40];
		for (unsigned k = 0; k < 40; k++) b[k] = rand ();
		b[0] = (b[0] & 0x8F) % 11 | 0x80; b[1] |= 0x80;
		for (unsigned k = 0, n; k < 40; k += n) { n = 1 + rand () % (40 - k); if (!r.Read (b + k, n, &Sink)) break; }
		delete [] b;
	}
}

// Random clients of FTP, telnet and the page's port, with losses, resets, repeated and
// reordered packets
static void Fuzz (unsigned nSeed)
{
	srand (nSeed);
	StartFTP ();
	s_pWeb = new CWebMIDIServer (OpenPort (IPPROTO_TCP, 8080), &s_Handler, "");
	auto R = [] (unsigned n) { return (unsigned) rand () % n; };
	const char *Lines[] = { "USER u\r\n", "PASS p\r\n", "USER u\r\nPASS p\r\nPASV\r\n", "PASV\r\n", "RETR SD/a.lua\r\n",
		"STOR SD/a.lua\r\n", "PORT 192,168,1,50,20,20\r\n", "LIST\r\n", "QUIT\r\n", "help\r\n", "\4",
		"NOOP\r\nPORT 192,168,1,50,20,20\r\nRETR SD/a.lua\r\n", "ABOR\r\n", "GET / HTTP/1.1\r\nUpgrade: websocket\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n\r\n",
		"\x82\x83\1\2\3\4\x91\x3E\x67", "\x89\x81\1\2\3\4x", "\x82\xFE\x10" };
	for (u8 n = 50; n < 53; n++) s_pDev->Rx.push_back (ARP (Host (n), 1, OwnIP));
	unsigned nLoss = R (3) ? R (15) : 0;
	std::vector<Bytes> Seen;
	std::deque<CClient *> Clients;
	for (unsigned i = 0; i < 1500; i++)
	{
		if (Clients.empty () || R (100) < 8)
		{
			u16 Ports[] = {21, 21, 23, 8080, (u16) (9000 + R (16))};
			Clients.push_back (new CClient (Host (50 + R (3)), Ports[R (5)]));
			Clients.back ()->Send (SYN);
		}
		CClient *c = Clients[Clients.size () - 1 - R (std::min<size_t> (Clients.size (), 6))];
		switch (R (12))
		{
		case 0: case 1: case 2: case 3:
			if (c->bOpen) c->Send (PSH | ACK, Lines[R (sizeof Lines / sizeof *Lines)]);
			break;
		case 4: if (c->bOpen) c->Send (PSH | ACK, Bytes (1 + R (1400), 'x')); break;
		case 5: if (c->bOpen && R (3) == 0) c->Send (FIN | ACK); break;
		case 6: if (R (3) == 0) c->Send (R (2) ? RST : RST | ACK); break;
		case 7: if (R (4) == 0) c->bMute = !c->bMute; break;
		case 8: c->nWindow = R (2) ? 0 : R (65536); break;
		case 9: for (unsigned n = R (40); n > 0; n--) s_pTee->Write ("a line of the log\n", 18); break;
		case 10: if (!Seen.empty ()) s_pDev->Rx.push_back (Seen[R (Seen.size ())]); break;
		case 11: if (R (6) == 0) c->Send (SYN); break;
		}
		if (R (60) == 0) { g_nStep = 20000; Run (R (70000)); g_nStep = 1000; } else Run (1 + R (30));
		s_nLoss = nLoss * 10;
		for (CClient *p : Clients) p->Poll ();
		for (size_t n = 0; n < s_pDev->Rx.size (); )
		{
			if (R (10) == 0 && Seen.size () < 200) Seen.push_back (s_pDev->Rx[n]);
			if (R (100) < nLoss) s_pDev->Rx.erase (s_pDev->Rx.begin () + n); else n++;
		}
		if (R (8) == 0 && s_pDev->Rx.size () > 1) std::swap (s_pDev->Rx.front (), s_pDev->Rx.back ());
		if (s_pDev->Tx.size () > 3000) s_pDev->Tx.clear ();
		if (Clients.size () > 60) { delete Clients.front (); Clients.pop_front (); }
	}
	// They all go; what is left after a while: the listeners; and FTP and telnet serve
	s_nLoss = 0;
	for (CClient *p : Clients) p->Send (RST | ACK);
	g_nStep = 20000;
	for (unsigned i = 0; i < 700; i++) { Run (1000); s_pDev->Tx.clear (); }
	g_nStep = 1000;
	// (and the console's client, if it went without a word: the next takes it over)
	unsigned nLeft = Connections () - Connections ("LISTEN");
	Check (nLeft == 0 || (nLeft == 1 && Connections (":23 ") > 4), "only listeners left", nLeft);
	CFTPClient c (60);
	Check (c.Do ("PWD") == "257", "FTP serves");
}

static const struct { const char *pName; void (*pCase) (); } Cases[] =
{
	{"packets", Packets}, {"damaged", Damaged}, {"closed-listener", ClosedListener}, {"vanish", Vanish},
	{"lost-synack", LostSYNACK}, {"stale-handle", StaleHandle}, {"reset-in-send", ResetInSend}, {"lost-fin", LostFIN},
	{"losses", Losses}, {"shut-window", ShutWindow}, {"small-window", SmallWindow}, {"late-syn", LateSYN}, {"memory", Memory}, {"connect", Connect}, {"arp", AddressResolution},
	{"unread", Unread}, {"dhcp", DHCP}, {"dhcp-relay", DHCPRelay}, {"dhcp-moved", DHCPMoved},
	{"repeated-syn", RepeatedSYN}, {"unreading", Unreading}, {"unreachable", Unreachable},
	{"local-only", LocalOnly}, {"ftp-upload", FTPUpload}, {"ftp-data", FTPData}, {"ftp-files", FTPFiles}, {"telnet", Telnet}, {"rtp", RTP}, {"rtp-sync", RTPSync},
	{"rtp-losses", RTPLosses}, {"web", Web}, {"web-frames", WebFrames},
};

static bool Case (const char *pName, std::function<void ()> f)
{
	fflush (stdout);
	pid_t nPID = fork ();
	if (nPID == 0)
	{
		alarm (300);
		s_nFailed = 0;
		f ();
		fflush (stdout);
		_exit (s_nFailed != 0);
	}
	int nStatus;
	waitpid (nPID, &nStatus, 0);
	bool bOK = WIFEXITED (nStatus) && WEXITSTATUS (nStatus) == 0;
	printf ("%s %s\n", bOK ? "ok" : "FAILED", pName);
	return bOK;
}

int main (int argc, char **argv)
{
	unsigned nFailed = 0;
	bool bFuzz = argc > 1 && strcmp (argv[1], "fuzz") == 0;
	for (auto &c : Cases)
	{
		bool bRun = argc == 1;
		for (int i = 1; i < argc; i++) bRun |= !bFuzz && strcmp (argv[i], c.pName) == 0;
		if (bRun && !Case (c.pName, c.pCase)) nFailed++;
	}
	for (int i = bFuzz ? 2 : 1; i < (bFuzz ? argc : argc == 1 ? 5 : 1); i++)
	{
		unsigned nSeed = bFuzz ? atoi (argv[i]) : i;
		if (!Case (("random clients, seed " + std::to_string (nSeed)).c_str (), [=] { Fuzz (nSeed); })) nFailed++;
	}
	printf (nFailed ? "tcpip: %u failed\n" : "tcpip: all passed\n", nFailed);
	return nFailed != 0;
}
