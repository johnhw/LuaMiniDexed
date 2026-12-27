//
// ble-test.cpp: NimBLE's host and our services on a made-up controller, with a made-up phone (ble-test.sh)
//
// 1. MIDI packets there and back (src/ble/blemidi.h), and random ones.
// 2. The controller is reset, asked, and advertises; a phone connects, finds the MIDI service, subscribes, plays, gets
//    MIDI, and goes; the console's service is there only if asked for; a pairing is refused.
// 3. A phone that sends anything: whole links of changed and random packets. Nothing may touch wrong memory (the
//    sanitizers), and the next phone must be able to play. NimBLE's own asserts are counted: each ends Bluetooth.
// 4. A controller that sends anything: the same.
//
#include <setjmp.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <deque>
#include <map>
#include <string>
#include <vector>
#include <syscfg/syscfg.h>
#include <os/os_mbuf.h>
#include <nimble/transport.h>
#include "ble/npl.h"
#include "ble/h4.h"
#include "ble/service.h"
#include "ble/blemidi.h"
#include "midiparser.h"

typedef std::vector<uint8_t> Bytes;

static int s_nFailed;
#define CHECK(expr)	do { if (!(expr)) { printf ("FAILED: line %d: %s\n", __LINE__, #expr); s_nFailed++; } } while (0)

// --- the port -----------------------------------------------------------------

static uint32_t s_nNow;
static CH4Reader s_Reader;
static std::deque<uint8_t> s_Line;	// from the controller
static jmp_buf s_Failed;
static std::map<std::string, unsigned> s_Asserts;

extern "C" uint32_t ble_port_ms (void)	{ return s_nNow; }

static void Pump (void)
{
	while (!s_Line.empty () && !s_Reader.IsLost ())
	{
		// (in pieces, as an interrupt brings them)
		uint8_t Piece[23];
		size_t n = 0;
		while (n < sizeof Piece && n < s_Line.size ())
		{
			Piece[n] = s_Line[n];
			n++;
		}
		size_t nTaken = s_Reader.Read (Piece, n);
		s_Line.erase (s_Line.begin (), s_Line.begin () + nTaken);
		if (nTaken < n)
		{
			break;
		}
	}
}

extern "C" void ble_port_wait (void)	{ s_nNow++; Pump (); }

extern "C" void ble_port_failed (const char *pFile, int nLine)
{
	s_Asserts[std::string (strrchr (pFile, '/') ? strrchr (pFile, '/') + 1 : pFile) + ":" + std::to_string (nLine)]++;
	longjmp (s_Failed, 1);
}

// --- the controller -------------------------------------------------------------

static bool s_bAdvertising, s_bLinked, s_bDead;
static Bytes s_AdvData, s_AdvAnswer;
static std::deque<Bytes> s_ToPhone;	// L2CAP packets (without the ACL header)
static const uint16_t Handle = 0x0040;
static uint8_t s_nVersion = 9;		// Bluetooth 5.0, as a Pi 4's says once its firmware is loaded

static void Event (uint8_t nCode, const Bytes &Data)
{
	s_Line.push_back (4);
	s_Line.push_back (nCode);
	s_Line.push_back (Data.size ());
	s_Line.insert (s_Line.end (), Data.begin (), Data.end ());
}

static void Complete (uint16_t nOpcode, Bytes Result)
{
	Bytes Data = {1, (uint8_t) nOpcode, (uint8_t) (nOpcode >> 8), 0};
	Data.insert (Data.end (), Result.begin (), Result.end ());
	Event (0x0E, Data);
}

static void Unlink (void)
{
	if (s_bLinked)
	{
		s_bLinked = false;
		Event (0x05, {0, Handle & 0xFF, Handle >> 8, 0x13});
	}
}

extern "C" int ble_transport_to_ll_cmd_impl (void *pBuffer)
{
	const uint8_t *p = (const uint8_t *) pBuffer;
	const uint16_t nOpcode = p[0] | p[1] << 8;
	const Bytes Data (p + 3, p + 3 + p[2]);
	ble_transport_free (pBuffer);
	if (s_bDead)
	{
		return 0;
	}
	switch (nOpcode)
	{
	case 0x0C03: s_bAdvertising = s_bLinked = false; Complete (nOpcode, {}); break;
	case 0x1001: Complete (nOpcode, {s_nVersion, 0x7E, 0x01, s_nVersion, 0x31, 0x01, 0x19, 0x61}); break;
	case 0x1002: Complete (nOpcode, Bytes (64, 0)); break;
	case 0x1003: Complete (nOpcode, {0xBF, 0xFE, 0xCF, 0xFE, 0xDB, 0xFF, 0x7B, 0x87}); break;
	case 0x1005: Complete (nOpcode, {0xFD, 0x03, 64, 8, 0, 1, 0}); break;		// ACL 1021 bytes, 8 of them
	case 0x1009: Complete (nOpcode, {0xAC, 0x1F, 0, 0xC0, 0x45, 0x43}); break;
	case 0x2002: Complete (nOpcode, {0xFB, 0, 8}); break;				// 251 bytes, 8 of them
	case 0x2003: Complete (nOpcode, {0xFF, 0, 0, 0, 0, 0, 0, 0}); break;
	case 0x2008: s_AdvData = Data; Complete (nOpcode, {}); break;
	case 0x2009: s_AdvAnswer = Data; Complete (nOpcode, {}); break;
	case 0x200A: s_bAdvertising = Data.at (0); Complete (nOpcode, {}); break;
	case 0x2007: Complete (nOpcode, {7}); break;
	case 0x2018: { Bytes r; for (int i = 0; i < 8; i++) r.push_back (rand ()); Complete (nOpcode, r); break; }
	case 0x2013: Event (0x0F, {0, 1, 0x13, 0x20}); break;				// connection update: taken
	case 0x2016: Event (0x0F, {0, 1, 0x16, 0x20}); break;				// remote features
	case 0x0406: Event (0x0F, {0, 1, 0x06, 0x04}); Unlink (); break;
	default: Complete (nOpcode, {}); break;
	}
	return 0;
}

extern "C" int ble_transport_to_ll_acl_impl (struct os_mbuf *pBuffer)
{
	Bytes Data (OS_MBUF_PKTLEN (pBuffer));
	os_mbuf_copydata (pBuffer, 0, Data.size (), Data.data ());
	os_mbuf_free_chain (pBuffer);
	CHECK (Data.size () >= 8);
	if (s_bLinked && Data.size () >= 8)
	{
		s_ToPhone.push_back (Bytes (Data.begin () + 4, Data.end ()));
		Event (0x13, {1, Handle & 0xFF, Handle >> 8, 1, 0});
	}
	return 0;
}

extern "C" int ble_transport_to_ll_iso_impl (struct os_mbuf *pBuffer)	{ os_mbuf_free_chain (pBuffer); return 0; }
extern "C" void ble_transport_ll_init (void)	{}

// --- the synth ------------------------------------------------------------------

static Bytes s_Heard, s_Typed;
static bool s_bUp;
static CBLEMIDIReader s_MIDI;
static void Message (const u8 *pMessage, size_t nLength, void *)	{ s_Heard.insert (s_Heard.end (), pMessage, pMessage + nLength); }
static CMIDIParser s_Parser (Message, 0);

extern "C" void ble_service_midi (const uint8_t *pPacket, size_t nLength)
{
	Bytes Out (CBLEMIDIReader::MaxOut (nLength) + 1);
	s_Parser.Parse (Out.data (), s_MIDI.Read (pPacket, nLength, Out.data ()));
}

extern "C" void ble_service_uart (const uint8_t *pData, size_t nLength)	{ s_Typed.insert (s_Typed.end (), pData, pData + nLength); }
extern "C" void ble_service_link (bool bUp)	{ s_bUp = bUp; s_MIDI.Reset (); s_Parser.Reset (); }

// --- the phone ------------------------------------------------------------------

static void Run (unsigned nMs = 20)
{
	for (unsigned i = 0; i < nMs; i++)
	{
		s_nNow++;
		Pump ();
		ble_port_poll ();
	}
}

extern "C" uint16_t ble_hs_max_services, ble_hs_max_attrs, ble_hs_max_client_configs;

static bool Start (bool bUART)
{
	s_Reader = CH4Reader ();		// (its buffers are forgotten with the pools)
	s_Line.clear ();
	s_ToPhone.clear ();
	s_bAdvertising = s_bLinked = s_bUp = false;
	ble_hs_max_services = ble_hs_max_attrs = ble_hs_max_client_configs = 0;	// (else each new start adds to them)
	ble_port_start ();
	bool bOK = ble_service_init ("MiniDexed", bUART);
	Run (50);
	return bOK && ble_service_ready () && s_bAdvertising;
}

static void Link (void)
{
	s_bAdvertising = false;
	s_bLinked = true;
	Event (0x3E, {1, 0, Handle & 0xFF, Handle >> 8, 1, 1, 6, 5, 4, 3, 2, 0x41, 12, 0, 0, 0, 200, 0, 0});	// 15 ms
	Run ();
}

static void SendACL (const Bytes &Data, uint16_t nFlags = 0x2000)
{
	const uint16_t nHandle = Handle | nFlags;
	const Bytes Head = {2, (uint8_t) nHandle, (uint8_t) (nHandle >> 8), (uint8_t) Data.size (), (uint8_t) (Data.size () >> 8)};
	s_Line.insert (s_Line.end (), Head.begin (), Head.end ());
	s_Line.insert (s_Line.end (), Data.begin (), Data.end ());
}

static Bytes L2CAP (uint16_t nChannel, const Bytes &Data)
{
	Bytes Packet = {(uint8_t) Data.size (), (uint8_t) (Data.size () >> 8), (uint8_t) nChannel, 0};
	Packet.insert (Packet.end (), Data.begin (), Data.end ());
	return Packet;
}

static void Send (uint16_t nChannel, const Bytes &Data)	{ SendACL (L2CAP (nChannel, Data)); }

// An ATT request, and its answer
static Bytes Ask (const Bytes &Request)
{
	s_ToPhone.clear ();
	Send (4, Request);
	Run ();
	for (const Bytes &p : s_ToPhone)
	{
		if (p[2] == 4)
		{
			return Bytes (p.begin () + 4, p.end ());
		}
	}
	return {};
}

// Finds a characteristic by the last two bytes that differ in its UUID: its value's handle
static uint16_t Find (const Bytes &UUID)
{
	uint16_t nFrom = 1;
	while (true)
	{
		Bytes r = Ask ({0x08, (uint8_t) nFrom, (uint8_t) (nFrom >> 8), 0xFF, 0xFF, 0x03, 0x28});
		if (r.size () < 2 || r[0] != 0x09)
		{
			return 0;
		}
		for (size_t i = 2; i + r[1] <= r.size (); i += r[1])
		{
			nFrom = (r[i] | r[i + 1] << 8) + 1;
			if (r[1] == 21 && Bytes (r.begin () + i + 5, r.begin () + i + 21) == UUID)
			{
				return r[i + 3] | r[i + 4] << 8;
			}
		}
	}
}

static const Bytes MIDIData = {0xF3, 0x6B, 0x10, 0x9D, 0x66, 0xF2, 0xA9, 0xA1, 0x12, 0x41, 0x68, 0x38, 0xDB, 0xE5, 0x72, 0x77};
static const Bytes UARTIn = {0x9E, 0xCA, 0xDC, 0x24, 0x0E, 0xE5, 0xA9, 0xE0, 0x93, 0xF3, 0xA3, 0xB5, 2, 0, 0x40, 0x6E};

static Bytes Write (uint16_t nHandle, const Bytes &Data, uint8_t nOp = 0x52)
{
	Bytes r = {nOp, (uint8_t) nHandle, (uint8_t) (nHandle >> 8)};
	r.insert (r.end (), Data.begin (), Data.end ());
	return r;
}

static bool Play (uint16_t nMIDI)
{
	s_Heard.clear ();
	Send (4, Write (nMIDI, {0x80, 0x80, 0x90, 60, 100}));
	Run ();
	return s_Heard == Bytes ({0x90, 60, 100});
}

// --- the tests ------------------------------------------------------------------

static void Collect (const u8 *p, size_t n, void *pTo)	{ ((std::vector<Bytes> *) pTo)->push_back (Bytes (p, p + n)); }

static Bytes ThereAndBack (const Bytes &m, size_t nMax)
{
	std::vector<Bytes> Packets;
	BLEMIDIWrite (m.data (), m.size (), 0x1234, nMax, Collect, &Packets);
	s_Heard.clear ();
	for (const Bytes &p : Packets)
	{
		CHECK (p.size () <= nMax);
		ble_service_midi (p.data (), p.size ());
	}
	return s_Heard;
}

static void TestPackets (void)
{
	auto Read = [] (const Bytes &p) { s_Heard.clear (); ble_service_midi (p.data (), p.size ()); return s_Heard; };
	CHECK (Read ({0x80, 0x81, 0x90, 60, 100, 0x82, 0x80, 60, 0}) == Bytes ({0x90, 60, 100, 0x80, 60, 0}));
	CHECK (Read ({0x80, 0x81, 0x90, 60, 100, 62, 100, 0x83, 64, 100}) == Bytes ({0x90, 60, 100, 0x90, 62, 100, 0x90, 64, 100}));
	CHECK (Read ({0x80, 0x81, 0x90, 60, 100, 0x82, 0xF8, 0x83, 62, 100}) == Bytes ({0x90, 60, 100, 0xF8, 0x90, 62, 100}));
	CHECK (Read ({0x80, 0x81, 0x90, 60, 100, 0x82, 0xF3, 5, 0x83, 62, 100}) == Bytes ({0x90, 60, 100, 0xF3, 5, 0x90, 62, 100}));
	CHECK (Read ({0x80, 0x81, 0xF0, 0x43, 1, 0x82, 0xFE, 2}) == Bytes ({0xFE}));
	CHECK (Read ({0x80, 3, 4, 0x85, 0xF7}) == Bytes ({0xF0, 0x43, 1, 2, 3, 4, 0xF7}));
	CHECK (Read ({}) == Bytes () && Read ({0x80}) == Bytes () && Read ({0x90, 60, 100}).size () <= 3);
	ble_service_link (false);
	for (size_t nMax = 5; nMax <= 253; nMax++)
	{
		Bytes SysEx = {0xF0};
		for (int i = 0; i < 4102; i++)
		{
			SysEx.push_back (i * 7 & 0x7F);
		}
		SysEx.push_back (0xF7);
		CHECK (ThereAndBack (SysEx, nMax) == SysEx);
		CHECK (ThereAndBack ({0xB0, 64, 127}, nMax) == Bytes ({0xB0, 64, 127}));
	}
	for (int i = 0; i < 300000; i++)
	{
		Bytes p (rand () % 40);
		for (uint8_t &b : p)
		{
			b = rand () % 3 ? rand () : rand () | 0x80;
		}
		if (!p.empty ())
		{
			p[0] = 0x80;
		}
		ble_service_midi (p.data (), p.size ());
	}
	ble_service_link (false);
}

static void TestLink (void)
{
	CHECK (Start (false));
	CHECK (s_AdvData.size () == 32 && s_AdvData[0] == 21 && s_AdvData[4] == 17 && s_AdvData[5] == 7);
	CHECK (s_AdvAnswer[0] == 11 && !memcmp (&s_AdvAnswer[3], "MiniDexed", 9));
	Link ();
	CHECK (s_bUp && ble_service_interval () == 15000 && ble_service_max () == 0);
	CHECK (Ask ({0x02, 185, 0}) == Bytes ({0x03, 0, 1}));		// MTU: the phone's 185, ours 256
	uint16_t nMIDI = Find (MIDIData);
	CHECK (nMIDI != 0 && Find (UARTIn) == 0);
	CHECK (Ask (Write (nMIDI, {}, 0x0A)) == Bytes ({0x0B}));	// a read gives nothing
	CHECK (Ask (Write (nMIDI + 1, {1, 0}, 0x12)) == Bytes ({0x13}));
	CHECK (ble_service_max () == 182);
	CHECK (Play (nMIDI));
	s_ToPhone.clear ();
	const uint8_t Out[] = {0x80, 0x80, 0xB0, 1, 2};
	CHECK (ble_service_send_midi (Out, sizeof Out));
	Run ();
	CHECK (s_ToPhone.size () == 1 && s_ToPhone[0] == L2CAP (4, Write (nMIDI, Bytes (Out, Out + 5), 0x1B)));
	s_ToPhone.clear ();
	Send (6, {1, 3, 0, 1, 16, 7, 7});				// pair: not supported
	Run ();
	CHECK (s_ToPhone.size () == 1 && s_ToPhone[0] == L2CAP (6, {5, 5}));
	CHECK (Play (nMIDI));

	// A packet in three pieces, and 200 at once
	Bytes Whole = L2CAP (4, Write (nMIDI, {0x80, 0x80, 0x90, 61, 99, 0x81, 0x90, 62, 98}));
	s_Heard.clear ();
	SendACL (Bytes (Whole.begin (), Whole.begin () + 5));
	SendACL (Bytes (Whole.begin () + 5, Whole.begin () + 12), 0x1000);
	SendACL (Bytes (Whole.begin () + 12, Whole.end ()), 0x1000);
	Run ();
	CHECK (s_Heard == Bytes ({0x90, 61, 99, 0x90, 62, 98}));
	s_Heard.clear ();
	for (int i = 0; i < 200; i++)
	{
		Send (4, Write (nMIDI, {0x80, 0x80, 0x90, (uint8_t) (i & 0x7F), 100}));
	}
	Run (100);
	CHECK (s_Heard.size () == 600);

	Unlink ();
	Run ();
	CHECK (!s_bUp && s_bAdvertising && ble_service_max () == 0 && !ble_service_send_midi (Out, sizeof Out));
	Link ();
	CHECK (s_bUp && Play (nMIDI));

	// The console, if it is asked for
	CHECK (Start (true));
	Link ();
	uint16_t nUART = Find (UARTIn);
	CHECK (nUART != 0);
	Send (4, Write (nUART, {'h', 'i', '\n'}));
	Run ();
	CHECK (s_Typed == Bytes ({'h', 'i', '\n'}));

	// The oldest that will do (Bluetooth 4.0), one too old, and one that says nothing
	s_nVersion = 6;
	CHECK (Start (false));
	s_nVersion = 5;
	CHECK (!Start (false));
	s_nVersion = 9;
	s_bDead = true;
	CHECK (!Start (false));
	Run (5000);
	s_bDead = false;
	Run (5000);
	CHECK (s_bAdvertising);						// (it asks again by itself)
}

static Bytes Changed (Bytes p)
{
	for (int n = rand () % 4; n >= 0 && !p.empty (); n--)
	{
		switch (rand () % 4)
		{
		case 0: p[rand () % p.size ()] = rand (); break;
		case 1: p[rand () % p.size ()] ^= 1 << rand () % 8; break;
		case 2: p.resize (rand () % (p.size () + 1)); break;
		case 3: p.insert (p.begin () + rand () % p.size (), rand () % 20, (uint8_t) rand ()); break;
		}
	}
	return p;
}

static Bytes AnyPDU (uint16_t *pChannel)
{
	static const std::vector<std::pair<uint16_t, Bytes>> Good =
	{
		{4, {0x02, 0x17, 0}}, {4, {0x04, 1, 0, 0xFF, 0xFF}}, {4, {0x06, 1, 0, 0xFF, 0xFF, 0, 0x28, 1, 0x18}},
		{4, {0x08, 1, 0, 0xFF, 0xFF, 3, 0x28}}, {4, {0x0A, 3, 0}}, {4, {0x0C, 3, 0, 2, 0}}, {4, {0x0E, 3, 0, 5, 0}},
		{4, {0x10, 1, 0, 0xFF, 0xFF, 0, 0x28}}, {4, {0x12, 13, 0, 1, 0}}, {4, {0x16, 12, 0, 0, 0, 1}}, {4, {0x18, 1}},
		{4, {0x52, 12, 0, 0x80, 0x80, 0x90, 60, 100}}, {4, {0x1B, 12, 0, 1}}, {4, {0x1D, 12, 0, 1}}, {4, {0x1E}},
		{4, {0x01, 0x08, 1, 0, 0x0A}}, {4, {0x20, 3, 0, 5, 0}}, {4, {0xD2, 12, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13}},
		{5, {0x12, 1, 8, 0, 6, 0, 12, 0, 0, 0, 200, 0}}, {5, {0x13, 1, 2, 0, 0, 0}}, {5, {0x01, 1, 2, 0, 0, 0}},
		{5, {0x14, 1, 10, 0, 0x80, 0, 0x40, 0, 0x40, 0, 0x40, 0, 1, 0}}, {5, {0x16, 1, 4, 0, 0x40, 0, 1, 0}},
		{5, {0x17, 1, 10, 0, 0x80, 0, 0x40, 0, 0x40, 0, 0x40, 0, 0x41, 0}},
		{6, {1, 3, 0, 1, 16, 7, 7}}, {6, {2, 3, 0, 1, 16, 7, 7}}, {6, {3, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16}},
		{6, {5, 8}}, {6, {11, 1}}, {6, {12}},
	};
	const auto &g = Good[rand () % Good.size ()];
	*pChannel = rand () % 20 ? g.first : rand () & 0xFF;
	Bytes p = rand () % 5 ? g.second : Bytes (rand () % 300, (uint8_t) rand ());
	if (rand () % 4)
	{
		p = Changed (p);
	}
	return p;
}

// Anything from a phone (or, bController, from the controller too), then an honest phone
static void Fuzz (unsigned nLinks, bool bController)
{
	unsigned nEnded = 0, nLost = 0, nPlayed = 0;
	for (volatile unsigned n = 0; n < nLinks; n++)
	{
		srand (n + 1);
		if (setjmp (s_Failed))
		{
			nEnded++;
		}
		else
		{
			if (n % 50 == 0 || s_Reader.IsLost ())
			{
				Start (rand () & 1);
			}
			Link ();
			for (int i = rand () % 100; i > 0 && s_bLinked; i--)
			{
				uint16_t nChannel;
				Bytes p = L2CAP (0, AnyPDU (&nChannel));
				p[2] = nChannel;
				if (rand () % 10 == 0)
				{
					p = Changed (p);
				}
				SendACL (p, rand () % 10 ? 0x2000 : (rand () & 3) << 12);
				if (bController && rand () % 3 == 0)
				{
					static const uint8_t Codes[] = {0x05, 0x08, 0x0E, 0x0F, 0x10, 0x13, 0x1A, 0x30, 0x3E, 0x3E, 0x3E};
					Bytes e (rand () % 40);
					for (uint8_t &b : e)
					{
						b = rand () % 2 ? rand () % 24 : rand () % 3 ? 0 : rand ();
					}
					if (e.size () > 3 && rand () % 2)
					{
						e[rand () % 3] = Handle & 0xFF;
					}
					Event (Codes[rand () % sizeof Codes], e);
				}
				Run (rand () % 4);
			}
			Unlink ();
			Run ();
		}
		// (after an assert, as the kernel would: all of it anew)
		if (setjmp (s_Failed))
		{
			for (auto &a : s_Asserts)
			{
				printf ("  %s: %u\n", a.first.c_str (), a.second);
			}
			printf ("FAILED: an assert at an honest phone, link %u\n", n);
			s_nFailed++;
			return;
		}
		if (n % 10 == 0 || bController)
		{
			nLost += s_Reader.IsLost ();
			CHECK (Start (false));
			Link ();
			uint16_t nMIDI = Find (MIDIData);
			CHECK (nMIDI && Play (nMIDI));
			nPlayed++;
			Unlink ();
			Run ();
		}
	}
	printf ("%s: %u links, %u ended by an assert of NimBLE's, %u lost the line; %u honest phones played\n",
		bController ? "a bad controller" : "a bad phone", nLinks, nEnded, nLost, nPlayed);
	for (auto &a : s_Asserts)
	{
		printf ("  %s: %u\n", a.first.c_str (), a.second);
	}
	if (!bController)
	{
		CHECK (nEnded == 0);
	}
	s_Asserts.clear ();
}

int main (int argc, char **argv)
{
	setvbuf (stdout, 0, _IOLBF, 0);
	unsigned nLinks = argc > 1 ? atoi (argv[1]) : 2000;
	TestPackets ();
	if (setjmp (s_Failed))
	{
		printf ("FAILED: an assert at %s\n", s_Asserts.begin ()->first.c_str ());
		return 1;
	}
	TestLink ();
	printf ("one phone at a time: %s\n", s_nFailed ? "FAILED" : "ok");
	Fuzz (nLinks, false);
	Fuzz (nLinks / 4, true);
	printf (s_nFailed ? "%d FAILED\n" : "ok\n", s_nFailed);
	return s_nFailed != 0;
}
