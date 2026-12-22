//
// dnsscan.h
//
// MiniDexed - Dexed FM synthesizer for bare metal Raspberry Pi
//
// What an mDNS message says about one name (RFC 6762 conflicts, NET-8):
// whether a query asks for it, and whether a record gives it an address
// other than ours. No Circle: the host test builds it (tests/host/dnsscan).
//
#ifndef _dnsscan_h
#define _dnsscan_h

#include <stddef.h>
#include <stdint.h>

struct TDNSScan
{
	bool bQuery;		// a query (else a response)
	bool bAsked;		// a query's question for the name, type A or ANY
	bool bOtherAddress;	// a record (any section) gives the name an address
				// not ours (a goodbye, TTL 0, does not count)
};

// pName: "host.local", compared without case. OwnIP: our address, as sent.
// False if the message is malformed (what was found before is still set).
bool DNSScan (const uint8_t *pMsg, size_t nLength, const char *pName,
	      const uint8_t OwnIP[4], TDNSScan *pResult);

// A name at *pOffset, pointers followed, as "a.b.c" (at most nOutSize - 1
// characters); *pOffset moves past it. False if malformed or too long.
bool DNSReadName (const uint8_t *pMsg, size_t nLength, size_t *pOffset,
		  char *pOut, size_t nOutSize);

#endif
