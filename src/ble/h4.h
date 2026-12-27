//
// h4.h: HCI packets on a serial line ("H4"): a type byte, a header with a length, the rest
//
// NimBLE has a reader of its own (transport/common/hci_h4), which asserts on an unknown type and when there is no buffer.
// This one says "lost" for the first (the controller has to be reset then), and leaves the bytes with the caller for the second.
//
#ifndef _h4_h
#define _h4_h

#include <stdint.h>
#include <stddef.h>

struct os_mbuf;

class CH4Reader
{
public:
	// Gives whole packets to NimBLE. Returns how many bytes it took: fewer than nLength if NimBLE has no buffer free now
	size_t Read (const uint8_t *pData, size_t nLength);

	bool IsLost (void) const	{ return m_bLost; }
	unsigned GetDropped (void) const	{ return m_nDropped; }	// packets too long for any buffer
	void Reset (void);

private:
	static const size_t HeaderMax = 5;
	bool Begin (void);

	uint8_t m_Header[HeaderMax];	// with the type byte
	size_t m_nHeader = 0;
	size_t m_nLeft = 0;		// of the packet, once the header is whole
	bool m_bBody = false;
	bool m_bLost = false;
	uint8_t *m_pEvent = 0;
	size_t m_nEvent = 0;
	os_mbuf *m_pACL = 0;
	unsigned m_nDropped = 0;
};

#endif
