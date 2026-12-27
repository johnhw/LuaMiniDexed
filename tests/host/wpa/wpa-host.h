// wpa-host.h: what the supplicant's driver for Circle needs of Circle and of its
// Wi-Fi driver, on a computer (wpa-test.sh)
#ifndef _wpa_host_h
#define _wpa_host_h

#include <cassert>
#include <cstdarg>
#include <cstdio>
#include <cstring>
#include <deque>
#include <string>

typedef int boolean;
#ifndef TRUE
#define TRUE 1
#define FALSE 0
#endif
#define FRAME_BUFFER_SIZE 1600
#define MAC_ADDRESS_SIZE 6

class CString
{
public:
	CString (const char *p = "") : s (p) {}
	operator const char * () const { return s.c_str (); }
	const char *operator= (const char *p) { s = p; return p; }
	void Append (const char *p) { s += p; }
	size_t GetLength () const { return s.size (); }
	void Format (const char *pFormat, ...)
	{
		char Buffer[4000];
		va_list v;
		va_start (v, pFormat);
		vsnprintf (Buffer, sizeof Buffer, pFormat, v);
		va_end (v);
		s = Buffer;
	}
	int Replace (const char *pOld, const char *pNew)
	{
		int n = 0;
		for (size_t i = 0; (i = s.find (pOld, i)) != std::string::npos; i += strlen (pNew), n++)
			s.replace (i, strlen (pOld), pNew);
		return n;
	}

private:
	std::string s;
};

class CMACAddress
{
public:
	void CopyTo (unsigned char *p) const { memcpy (p, m, 6); }
	unsigned char m[6];
};

class CSynchronizationEvent {};

enum TNetDeviceType { NetDeviceTypeWLAN };
class CNetDevice
{
public:
	static CNetDevice *GetNetDevice (TNetDeviceType);
};

#include "wlan/etherevent.h"

// The chip (wpa-test.cpp)
class CBcm4343Device : public CNetDevice
{
public:
	void RegisterEventHandler (ether_event_handler_t *p, void *pContext) { m_pHandler = p; m_pContext = pContext; }
	void Event (ether_event_type_t Type, const ether_event_params_t *p = 0) { if (m_pHandler) m_pHandler (Type, p, m_pContext); }
	boolean Control (const char *pFormat, ...);
	boolean ReceiveScanResult (void *p, unsigned *pLength)
	{
		if (Results.empty ()) return FALSE;
		memcpy (p, Results.front ().data (), Results.front ().size ());
		*pLength = Results.front ().size ();
		Results.pop_front ();
		return TRUE;
	}
	const CMACAddress *GetBSSID () { return &BSSID; }

	std::deque<std::string> Results;
	CMACAddress BSSID;

private:
	ether_event_handler_t *m_pHandler = 0;
	void *m_pContext = 0;
};

#endif
