// wpa-test.cpp: see wpa-test.sh
extern "C" {
#include "includes.h"
#include "common.h"
#include "eloop.h"
#include "l2_packet/l2_packet.h"
#include "wpa_supplicant_i.h"
#include "config.h"
#include "common/wpa_common.h"
#include "common/ieee802_11_defs.h"
#include "crypto/sha1.h"
#include "crypto/aes_wrap.h"
}
#include "wpa-host.h"
#include "wpasupplicant.h"
#include <functional>
#include <sys/wait.h>
#include <unistd.h>
#include <vector>

typedef std::string Bytes;
int wpa_supplicant_main (const char *confname);
int wpa_supplicant_is_connected (void);

// ---- The clock: it runs while the supplicant sleeps

static u64 s_nMicros = 1000000, s_nEnd;
static std::vector<std::pair<unsigned, std::function<void ()>>> s_Later;	// (at this s: this)
static void World ();
extern "C" int os_get_reltime (struct os_reltime *t) { t->sec = s_nMicros / 1000000; t->usec = s_nMicros % 1000000; return 0; }
extern "C" int os_get_time (struct os_time *t) { t->sec = s_nMicros / 1000000; t->usec = s_nMicros % 1000000; return 0; }
extern "C" void os_sleep (os_time_t s, os_time_t us)
{
	s_nMicros += s * 1000000ull + us;
	for (auto &l : s_Later)
		if (l.second && s_nMicros > l.first * 1000000ull) { l.second (); l.second = nullptr; }
	World ();
	if (s_nMicros > s_nEnd) eloop_terminate ();
}
extern "C" void os_hexdump (const char *, const void *, size_t) {}

// ---- The access points, and the chip

struct TNetwork
{
	Bytes Name;
	unsigned nChannel;
	bool bHidden;		// says its name only to who asks for it
	bool bPMF;		// has protected management frames
	u8 MAC[6];
};
static std::vector<TNetwork> s_Networks;
static unsigned s_nOthers;		// networks heard before these, twice each, on channel 1
static unsigned s_nCountryFails;	// the first commands for the country that fail
static bool s_bNoScanAll;		// the chip takes no scan of every channel
static bool s_bFuzz;
static std::vector<Bytes> s_Commands;
static double s_nJoinedAt;		// s: the first handshake done

static CBcm4343Device s_Chip;
CNetDevice *CNetDevice::GetNetDevice (TNetDeviceType) { return &s_Chip; }
static const u8 Station[6] = {2, 1, 1, 1, 1, 1};

static Bytes L16 (unsigned n) { return {(char) n, (char) (n >> 8)}; }
static Bytes L32 (unsigned n) { return L16 (n) + L16 (n >> 16); }

static Bytes RSN (bool bPMF)
{
	Bytes s ("\x30\x14\1\0\0\x0f\xac\4\1\0\0\x0f\xac\4\1\0\0\x0f\xac\2\0\0", 22);
	if (bPMF)
	{
		s[1] = 26;
		s[20] = (char) 0x80;				// capable, not required
		s += Bytes ("\0\0\0\x0f\xac\6", 6);		// BIP-CMAC-128
	}
	return s;
}

static void Result (const TNetwork &n, bool bNamed)
{
	// (struct brcmf_bss_info_le of driver_circle.cpp)
	struct
	{
		u32 version, length;
		u8 BSSID[6];
		u16 beacon_period, capability;
		u8 SSID_len, SSID[32];
		struct { u32 count; u8 rates[16]; } rateset;
		u16 chanspec, atim_window;
		u8 dtim_period;
		u16 RSSI;
		s8 phy_noise;
		u8 n_cap;
		u32 nbss_cap;
		u8 ctl_ch;
		u32 reserved32[1];
		u8 flags, reserved[3], basic_mcs[16];
		u16 ie_offset;
		u32 ie_length;
		u16 SNR;
	} Info = {109};
	Bytes Name = bNamed ? n.Name : "";
	Bytes Elements = Bytes (1, 0) + (char) Name.size () + Name + Bytes ("\1\4\x82\x84\x8b\x96", 6) + RSN (n.bPMF);
	memcpy (Info.BSSID, n.MAC, 6);
	Info.beacon_period = 100;
	Info.capability = 0x11;
	Info.SSID_len = Name.size ();
	memcpy (Info.SSID, Name.data (), Name.size ());
	Info.chanspec = (n.nChannel > 14 ? 0xD000 : 0x1000) | n.nChannel;
	Info.RSSI = -50;
	Info.ie_offset = sizeof Info;
	Info.ie_length = Elements.size ();
	Info.length = sizeof Info + Elements.size ();
	Bytes s =   L32 (12 + Info.length) + L32 (109) + L16 (0x1234) + L16 (1)
		  + Bytes ((const char *) &Info, sizeof Info) + Elements;
	if (s_bFuzz)
		for (int i = rand () % 4; i > 0; i--) s[12 + sizeof Info + rand () % Elements.size ()] = rand ();
	s_Chip.Results.push_back (s);
}

static Bytes Unhex (const Bytes &s)
{
	Bytes r;
	for (size_t i = 0; i + 1 < s.size (); i += 2) r += (char) strtol (s.substr (i, 2).c_str (), 0, 16);
	return r;
}

static void Scan (bool bAll, const std::vector<Bytes> &Names)
{
	if (bAll && s_bNoScanAll) return;
	for (unsigned i = 0; i < 2 * s_nOthers; i++)
	{
		unsigned n = i / 2;
		Result ({"net" + std::to_string (n), 1, false, false, {2, 7, 0, 0, (u8) (n >> 8), (u8) n}}, true);
	}
	for (const TNetwork &n : s_Networks)
	{
		if (n.nChannel > 14 && !bAll) continue;
		Result (n, !n.bHidden);
		for (const Bytes &Name : Names) if (n.bHidden && Unhex (Name) == n.Name) Result (n, true);
	}
}

// ---- The handshake (WPA2, CCMP), and a new group key every 5 s

struct l2_packet_data { void (*pReceived) (void *, const u8 *, const u8 *, size_t); void *pContext; };
static l2_packet_data s_L2;
static std::deque<Bytes> s_ToStation, s_ToAP;
static const TNetwork *s_pJoined;
static int s_nStage;
static u8 s_PMK[32], s_ANonce[32], s_nReplay;
static struct wpa_ptk s_PTK;
static u64 s_nNextKey;

static void Read (int, void *, void *)
{
	while (!s_ToStation.empty ())
	{
		Bytes f = s_ToStation.front ();
		s_ToStation.pop_front ();
		u8 *p = (u8 *) malloc (f.size ());		// (its own size: ASan sees a read past it)
		memcpy (p, f.data (), f.size ());
		s_L2.pReceived (s_L2.pContext, s_Chip.BSSID.m, p, f.size ());
		free (p);
	}
}

extern "C" {
static int s_nAuth;
l2_packet_data *l2_packet_init (const char *, const u8 *, unsigned short,
				void (*p) (void *, const u8 *, const u8 *, size_t), void *pContext, int)
{
	s_L2 = {p, pContext};
	eloop_register_read_sock (1, Read, 0, 0);
	return &s_L2;
}
l2_packet_data *l2_packet_init_bridge (const char *a, const char *, const u8 *b, unsigned short c,
				       void (*p) (void *, const u8 *, const u8 *, size_t), void *pContext, int d)
{
	return l2_packet_init (a, b, c, p, pContext, d);
}
void l2_packet_deinit (l2_packet_data *) {}
int l2_packet_get_own_addr (l2_packet_data *, u8 *p) { memcpy (p, Station, 6); return 0; }
int l2_packet_send (l2_packet_data *, const u8 *, u16, const u8 *p, size_t n) { s_ToAP.push_back (Bytes ((const char *) p, n)); return 0; }
void l2_packet_notify_auth_start (l2_packet_data *) { s_nAuth = 1; }
int l2_packet_get_ip_addr (l2_packet_data *, char *, size_t) { return -1; }
int l2_packet_set_packet_filter (l2_packet_data *, l2_packet_filter_type) { return -1; }
int l2_packet_auth_active (void) { return s_nAuth; }
}

static void SendKey (int nInfo, const Bytes &Nonce, const Bytes &Data, bool bMIC)
{
	s_nReplay++;
	Bytes Key =   Bytes (1, 2) + (char) (nInfo >> 8) + (char) nInfo + Bytes ("\0\x10", 2) + Bytes (7, 0)
		    + (char) s_nReplay + Nonce + Bytes (48, 0) + (char) (Data.size () >> 8) + (char) Data.size () + Data;
	Bytes f = Bytes ("\2\3", 2) + (char) (Key.size () >> 8) + (char) Key.size () + Key;
	if (bMIC)
	{
		u8 MIC[16];
		wpa_eapol_key_mic (s_PTK.kck, s_PTK.kck_len, WPA_KEY_MGMT_PSK, 2, (const u8 *) f.data (), f.size (), MIC);
		f.replace (4 + 77, 16, Bytes ((char *) MIC, 16));
	}
	if (s_bFuzz && rand () % 3 == 0)
		for (int n = 1 + rand () % 3; n > 0; n--)
		{
			if (rand () % 4 == 0) f.resize (rand () % (f.size () + 20));
			else if (!f.empty ()) f[rand () % f.size ()] = rand ();
		}
	s_ToStation.push_back (f);
}

static Bytes GroupKeys (int nID)			// encrypted, as a message's data
{
	auto KDE = [] (int nType, const Bytes &d) { return Bytes ("\xdd", 1) + (char) (4 + d.size ()) + Bytes ("\0\x0f\xac", 3) + (char) nType + d; };
	Bytes d = RSN (s_pJoined->bPMF) + KDE (1, Bytes (1, nID) + Bytes (1, 0) + Bytes (16, 'G' + nID));
	if (s_pJoined->bPMF) d += KDE (9, Bytes ("\4\0", 2) + Bytes (6, 0) + Bytes (16, 'I'));
	if (d.size () % 8) d += "\xdd";
	while (d.size () % 8) d += '\0';
	Bytes o (d.size () + 8, 0);
	aes_wrap (s_PTK.kek, s_PTK.kek_len, d.size () / 8, (const u8 *) d.data (), (u8 *) &o[0]);
	return o;
}

static bool s_bWantsPMF;		// the station's own element had the management cipher
static void World ()
{
	if (s_bFuzz && s_nMicros > s_nEnd - 400000000ull) s_bFuzz = false;	// (then it must recover)
	for (; !s_ToAP.empty (); s_ToAP.pop_front ())
	{
		Bytes f = s_ToAP.front ();
		if (f.size () < 99 || !s_pJoined) continue;
		bool bSecure = f[5] & 2;
		if (s_nStage == 1 && !bSecure)
		{
			wpa_pmk_to_ptk (s_PMK, 32, "Pairwise key expansion", s_pJoined->MAC, Station, s_ANonce,
					(const u8 *) &f[4 + 13], &s_PTK, WPA_KEY_MGMT_PSK, WPA_CIPHER_CCMP, 0, 0, 0);
			SendKey (0x13CA, Bytes ((char *) s_ANonce, 32), GroupKeys (1), true);
			s_nStage = 2;
		}
		else if (s_nStage == 2 && bSecure)
		{
			s_nStage = 3;
			s_nNextKey = s_nMicros + 5000000;
		}
	}
	if (s_pJoined && s_nStage == 3 && s_nMicros > s_nNextKey)
	{
		static int nID = 1;
		nID ^= 3;
		SendKey (0x1382, Bytes (32, 0), GroupKeys (nID), true);
		s_nNextKey = s_nMicros + 5000000;
	}
	if (s_bFuzz && s_pJoined && rand () % 200 == 0)
	{
		s_pJoined = 0;
		s_Chip.Event (rand () % 2 ? ether_event_disassoc : ether_event_deauth);
	}
	if (s_bFuzz && rand () % 3000 == 0)
	{
		ether_event_params_t p = {};
		p.mic_error.group = rand () % 2;
		s_Chip.Event (ether_event_mic_error, &p);
	}
	if (!s_nJoinedAt && wpa_supplicant_is_connected ()) s_nJoinedAt = s_nMicros / 1e6;
}

boolean CBcm4343Device::Control (const char *pFormat, ...)
{
	char Buffer[1000];
	va_list v;
	va_start (v, pFormat);
	vsnprintf (Buffer, sizeof Buffer, pFormat, v);
	va_end (v);
	if (getenv ("LOG")) printf ("  [%.1f s] chip: %.150s\n", s_nMicros / 1e6, Buffer);
	assert (strlen (Buffer) < 200);			// (p9cmd.h's buffer)
	s_Commands.push_back (Buffer);
	std::vector<Bytes> Words;
	for (char *p = strtok (Buffer, " "); p; p = strtok (0, " ")) Words.push_back (p);

	if (Words[0] == "country" && s_nCountryFails > 0) { s_nCountryFails--; return FALSE; }
	if (Words[0] == "escan" && Words[1] != "0")
		Scan (Words.size () > 2, std::vector<Bytes> (Words.begin () + std::min<size_t> (3, Words.size ()), Words.end ()));
	if (Words[0] == "join")
	{
		s_pJoined = 0;
		for (size_t i; (i = Words[1].find ("\\x20")) != Bytes::npos; ) Words[1].replace (i, 4, " ");
		for (const TNetwork &n : s_Networks)
		{
			char MAC[13];
			for (int i = 0; i < 6; i++) sprintf (MAC + 2*i, "%02X", n.MAC[i]);
			if (Words[2] == MAC && Words[1] == n.Name) s_pJoined = &n;
		}
		if (!s_pJoined) return FALSE;
		s_nStage = 1;
		memcpy (BSSID.m, s_pJoined->MAC, 6);
		for (u8 &c : s_ANonce) c = rand ();
		pbkdf2_sha1 ("password1", (const u8 *) s_pJoined->Name.data (), s_pJoined->Name.size (), 4096, s_PMK, 32);
		SendKey (0x008A, Bytes ((char *) s_ANonce, 32), "", false);
	}
	return s_bFuzz && rand () % 40 == 0 ? FALSE : TRUE;
}

// ---- The cases

static int s_nFailed;
static FILE *s_pOut;			// (stdout has the supplicant's log)
static void Check (bool bOK, const char *pWhat, double nGot = 0)
{
	if (!bOK) { fprintf (s_pOut, "  not so: %s (%g)\n", pWhat, nGot); s_nFailed++; }
}

static Bytes Block (const Bytes &Name, const Bytes &More = "")
{
	return "network={\n\tssid=\"" + Name + "\"\n\tpsk=\"password1\"\n\tproto=WPA2\n\tkey_mgmt=WPA-PSK\n" + More + "}\n";
}

// Runs the supplicant for a while; is it connected at the end?
static bool Runs (const Bytes &File, unsigned nSeconds = 60)
{
	FILE *f = fopen ("wpa.conf", "w");
	fputs (("country=GB\n" + File).c_str (), f);
	fclose (f);
	s_nEnd = s_nMicros + nSeconds * 1000000ull;
	bool bConnected = false;
	// (wpa_supplicant_main takes all down at its end: asked just before)
	s_Later.push_back ({nSeconds, [&] { bConnected = wpa_supplicant_is_connected (); }});
	wpa_supplicant_main ("wpa.conf");
	return bConnected;
}

static TNetwork Home (unsigned nChannel, bool bHidden = false, bool bPMF = false, const Bytes &Name = "home", u8 n = 9)
{
	return {Name, nChannel, bHidden, bPMF, {2, 9, 9, 9, 9, n}};
}
static unsigned Count (const char *pCommand)
{
	unsigned n = 0;
	for (const Bytes &s : s_Commands) n += s.compare (0, strlen (pCommand), pCommand) == 0;
	return n;
}

static void Plain ()
{
	s_Networks = {Home (6)};
	Check (Runs (Block ("home")), "joined");
	Check (s_nJoinedAt < 6, "after the first scan", s_nJoinedAt);
	Check (s_Commands[1] == "escan 5" && Count ("escan 8") == 0, "which is the one there always was");
}

// A router with protected management frames (WPA2 and WPA3, "PMF: capable")
static void PMF ()
{
	s_Networks = {Home (6, false, true)};
	Check (Runs (Block ("home")), "joined");
}
static void PMFOptional ()
{
	s_Networks = {Home (6, false, true)};
	Check (Runs (Block ("home", "\tieee80211w=1\n")), "joined with ieee80211w=1");
}
static void PMFRequired ()			// (what we cannot do: no halt)
{
	s_Networks = {Home (6, false, true)};
	Check (!Runs (Block ("home", "\tieee80211w=2\n")), "not joined with ieee80211w=2");
	Check (Count ("join") > 0, "though it is tried", Count ("join"));
}

static void Many ()
{
	s_Networks = {Home (11)};
	s_nOthers = 300;
	Check (Runs (Block ("home")), "joined, after 300 others, each reported twice");
}

static void FiveGHz ()
{
	s_Networks = {Home (100)};
	Check (Runs (Block ("home")), "a network on 5 GHz alone is joined");
	Check (s_nJoinedAt < 25, "with the second scan", s_nJoinedAt);
}
static void Hidden ()
{
	s_Networks = {Home (6, true)};
	Check (Runs (Block ("home", "\tscan_ssid=1\n")), "a hidden network is joined");
	Check (s_nJoinedAt < 25, "with the second scan", s_nJoinedAt);
}
static void HiddenFourth ()			// the fourth of the file's, with a space, the others away
{
	s_Networks = {Home (44, true, false, "my home", 5)};
	Check (Runs (  Block ("office", "\tscan_ssid=1\n") + Block ("caf", "\tscan_ssid=1\n") + Block ("plain")
		     + Block ("my home", "\tscan_ssid=1\n"), 300), "a hidden network, the fourth of the file's");
}
static void NoScanAll ()			// a chip that takes no such scan
{
	s_Networks = {};
	s_bNoScanAll = true;
	// (the network is switched on after half a minute)
	s_Later.push_back ({30, [] { s_Networks = {Home (6)}; }});
	Check (Runs (Block ("home"), 90), "joined with the scan there always was");
	Check (s_nJoinedAt < 60, "soon", s_nJoinedAt);
}

// Lost and back: what found it is tried first
static void Again ()
{
	s_Networks = {Home (100)};
	s_Later.push_back ({60, [] { s_pJoined = 0; s_Chip.Event (ether_event_disassoc); s_Commands.clear (); }});
	Check (Runs (Block ("home"), 120), "joined again");
	Check (Count ("escan 5") == 0, "without a scan of 2.4 GHz alone", Count ("escan 5"));
}

static void Country ()
{
	s_Networks = {Home (6)};
	s_nCountryFails = 3;
	Check (Runs (Block ("home")), "joined, though the chip failed the first commands");
}

// The scan of every channel, as the chip gets it
namespace Plan9
{
	typedef unsigned char uchar;
	enum { WNameLen = 32, Eaddrlen = 6 };
	struct Ctlr { char scannames[2][2*WNameLen + 1]; };
	static Bytes Sent;
	static void wlcmdint (Ctlr *, int, int) {}
	static uchar *put4 (uchar *p, long v) { p[0] = v; p[1] = v >> 8; p[2] = v >> 16; p[3] = v >> 24; return p + 4; }
	static void wlsetvar (Ctlr *, const char *, void *p, int n) { Sent.assign ((char *) p, n); }
#define nelem(x) (int) (sizeof (x) / sizeof ((x)[0]))
	static void
#include "wlscanall.inc"
}
static void Request ()
{
	Bytes Fixed =   L32 (1) + L16 (1) + L16 (0x1234) + Bytes (36, 0) + Bytes (6, '\xFF') + "\2" + Bytes (1, 0)
		      + Bytes (16, '\xFF') + L16 (0);
	Plan9::Ctlr c = {};
	wlscanall (&c);
	Check (Plan9::Sent == Fixed + L16 (1) + Bytes (36, 0), "any name", Plan9::Sent.size ());
	strcpy (c.scannames[0], "4D7920AF");
	strcpy (c.scannames[1], (Bytes (62, '4') + "5A").c_str ());
	wlscanall (&c);
	Check (Plan9::Sent ==   Fixed + L16 (3) + L32 (4) + Bytes ("My \xAF", 4) + Bytes (28, 0)
			      + L32 (32) + Bytes (31, 'D') + "Z" + Bytes (36, 0), "two names, and any", Plan9::Sent.size ());
}

static void Fuzz (unsigned nSeed)
{
	srand (nSeed);
	s_bFuzz = true;
	s_Networks = {Home (6, false, nSeed & 1), Home (100, nSeed & 2, false, "other", 4)};
	Check (Runs (Block ("home") + Block ("other", "\tscan_ssid=1\n"), 1500), "connected at the end");
}

static const struct { const char *pName; void (*pCase) (); } Cases[] =
{
	{"plain", Plain}, {"pmf", PMF}, {"pmf-optional", PMFOptional}, {"pmf-required", PMFRequired}, {"many", Many},
	{"5ghz", FiveGHz}, {"hidden", Hidden}, {"hidden-fourth", HiddenFourth}, {"no-scan-all", NoScanAll},
	{"again", Again}, {"country", Country}, {"request", Request},
};

static bool Case (const char *pName, std::function<void ()> f)
{
	fflush (s_pOut);
	pid_t nPID = fork ();
	if (nPID == 0)
	{
		if (!getenv ("LOG")) (void) !freopen ("/dev/null", "w", stdout);
		alarm (300);
		f ();
		fflush (s_pOut);
		_exit (s_nFailed != 0);
	}
	int nStatus;
	waitpid (nPID, &nStatus, 0);
	bool bOK = WIFEXITED (nStatus) && WEXITSTATUS (nStatus) == 0;
	fprintf (s_pOut, "%s %s%s\n", bOK ? "ok" : "FAILED", pName, WIFSIGNALED (nStatus) ? " (halted)" : "");
	return bOK;
}

int main (int argc, char **argv)
{
	s_pOut = fdopen (dup (1), "w");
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
		if (!Case (("damaged, seed " + std::to_string (nSeed)).c_str (), [=] { Fuzz (nSeed); })) nFailed++;
	}
	fprintf (s_pOut, nFailed ? "wpa: %u failed\n" : "wpa: all passed\n", nFailed);
	fclose (s_pOut);
	return nFailed != 0;
}
