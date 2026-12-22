// Host test of src/net/dnsscan.cpp (dnsscan-test.sh builds and runs it)
#include "dnsscan.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>
#include <string>

static int nFailed = 0;
static void Check (const char *pName, bool bGot, bool bWant)
{
	if (bGot != bWant)
	{
		printf ("FAILED %s: got %d, want %d\n", pName, bGot, bWant);
		nFailed++;
	}
	else
	{
		printf ("ok: %s\n", pName);
	}
}

typedef std::vector<uint8_t> Msg;
static void Word (Msg &m, unsigned w) { m.push_back (w >> 8); m.push_back (w & 0xFF); }
static void Name (Msg &m, const char *p)
{
	std::string s (p);
	size_t i = 0;
	while (i <= s.size ())
	{
		size_t j = s.find ('.', i);
		if (j == std::string::npos) j = s.size ();
		m.push_back (j - i);
		for (size_t k = i; k < j; k++) m.push_back (s[k]);
		i = j + 1;
	}
	m.push_back (0);
}
static Msg Header (bool bResponse, unsigned q, unsigned an, unsigned ns = 0, unsigned ar = 0)
{
	Msg m;
	Word (m, 0); Word (m, bResponse ? 0x8400 : 0);
	Word (m, q); Word (m, an); Word (m, ns); Word (m, ar);
	return m;
}
static void A (Msg &m, const char *pName, const uint8_t ip[4], unsigned ttl = 120)
{
	Name (m, pName);
	Word (m, 1); Word (m, 0x8001); Word (m, ttl >> 16); Word (m, ttl & 0xFFFF); Word (m, 4);
	m.insert (m.end (), ip, ip + 4);
}

static const uint8_t Own[4] = {192, 168, 1, 233};
static const uint8_t Other[4] = {192, 168, 1, 117};

static TDNSScan Scan (const Msg &m, bool *pOK = nullptr, const char *pName = "MiniDexed.local")
{
	TDNSScan r;
	bool bOK = DNSScan (m.data (), m.size (), pName, Own, &r);
	if (pOK) *pOK = bOK;
	return r;
}

int main ()
{
	bool bOK;

	// A query for the name, type A, any case
	Msg q = Header (false, 1, 0);
	Name (q, "minidexed.LOCAL"); Word (q, 1); Word (q, 1);
	TDNSScan r = Scan (q, &bOK);
	Check ("query: parsed", bOK, true);
	Check ("query: a query", r.bQuery, true);
	Check ("query: asked", r.bAsked, true);
	Check ("query: no address", r.bOtherAddress, false);
	Check ("query: another name not asked", Scan (q, nullptr, "MiniDexed-Llama.local").bAsked, false);

	// ... type ANY; type AAAA (28) does not count
	Msg q2 = Header (false, 2, 0);
	Name (q2, "MiniDexed.local"); Word (q2, 28); Word (q2, 1);
	Name (q2, "other.local"); Word (q2, 255); Word (q2, 1);
	Check ("AAAA: not asked", Scan (q2).bAsked, false);
	Msg q3 = Header (false, 1, 0);
	Name (q3, "MiniDexed.local"); Word (q3, 255); Word (q3, 0x8001);
	Check ("ANY: asked", Scan (q3).bAsked, true);

	// A response giving the name another address: a conflict; ours: none
	Msg a = Header (true, 0, 1);
	A (a, "MiniDexed.local", Other);
	r = Scan (a, &bOK);
	Check ("response: parsed", bOK, true);
	Check ("response: not a query", r.bQuery, false);
	Check ("response: other address", r.bOtherAddress, true);
	Msg b = Header (true, 0, 1);
	A (b, "MiniDexed.local", Own);
	Check ("response: our address", Scan (b).bOtherAddress, false);
	Msg g = Header (true, 0, 1);
	A (g, "MiniDexed.local", Other, 0);
	Check ("response: a goodbye", Scan (g).bOtherAddress, false);
	Check ("response: another name", Scan (a, nullptr, "MiniDexed-Llama.local").bOtherAddress, false);

	// The record in the additional section, its name by a pointer
	Msg p = Header (true, 0, 1, 0, 1);
	size_t nAt = p.size ();
	Name (p, "MiniDexed.local"); Word (p, 12); Word (p, 1); Word (p, 0); Word (p, 120); Word (p, 2);
	Word (p, 0xC000 | nAt);					// (PTR data: the name)
	Word (p, 0xC000 | nAt); Word (p, 1); Word (p, 0x8001); Word (p, 0); Word (p, 120); Word (p, 4);
	p.insert (p.end (), Other, Other + 4);
	r = Scan (p, &bOK);
	Check ("pointer: parsed", bOK, true);
	Check ("pointer: other address", r.bOtherAddress, true);

	// Malformed: cut short, a pointer loop, a reserved label type, a count
	// past the message
	Msg cut (a.begin (), a.end () - 2);
	Scan (cut, &bOK);
	Check ("cut: refused", bOK, false);
	Msg loop = Header (false, 1, 0);
	Word (loop, 0xC000 | 12);
	Scan (loop, &bOK);
	Check ("pointer loop: refused", bOK, false);
	Msg res = Header (false, 1, 0);
	res.push_back (0x40); res.push_back (0);
	Scan (res, &bOK);
	Check ("label type: refused", bOK, false);
	Msg many = Header (true, 0, 300);
	Scan (many, &bOK);
	Check ("count: refused", bOK, false);
	Scan (Msg (5, 0), &bOK);
	Check ("short: refused", bOK, false);

	// A name of 255 characters and more
	Msg lng = Header (false, 1, 0);
	for (int i = 0; i < 5; i++) { lng.push_back (63); lng.insert (lng.end (), 63, 'x'); }
	lng.push_back (0); Word (lng, 1); Word (lng, 1);
	Scan (lng, &bOK);
	Check ("long name: refused", bOK, false);

	// Mutations: none may read out of bounds (the sanitizers end the test)
	srand (1);
	std::vector<Msg> Seeds = {q, q2, q3, a, b, g, p};
	unsigned nParsed = 0;
	for (unsigned i = 0; i < 200000; i++)
	{
		Msg m = Seeds[i % Seeds.size ()];
		unsigned nChanges = 1 + rand () % 4;
		for (unsigned k = 0; k < nChanges; k++)
		{
			switch (rand () % 3)
			{
			case 0: m[rand () % m.size ()] = rand (); break;
			case 1: m.resize (rand () % (m.size () + 1)); if (m.empty ()) m.push_back (0); break;
			case 2: m.insert (m.begin () + rand () % m.size (), rand ()); break;
			}
		}
		// (copied to its own allocation: a read past it is caught)
		uint8_t *pCopy = (uint8_t *) malloc (m.size ());
		memcpy (pCopy, m.data (), m.size ());
		TDNSScan s;
		nParsed += DNSScan (pCopy, m.size (), "MiniDexed.local", Own, &s);
		free (pCopy);
	}
	printf ("ok: mutations (%u of 200000 parsed)\n", nParsed);

	printf ("%s\n", nFailed ? "FAILED" : "passed");
	return nFailed ? 1 : 0;
}
