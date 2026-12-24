// Circle's, for tests/host/xhci
#pragma once
#include <circle/usb/xhcimmiospace.h>
#include <circle/usb/xhcicommandmanager.h>
#include <circle/usb/usbendpoint.h>
#include <circle/timer.h>
#include <stdlib.h>
#include <string.h>
class CXHCIDevice
{
public:
	CXHCIDevice () : m_pCommandManager (0), m_bEndpointHalted (false) {}
	CXHCIMMIOSpace *GetMMIOSpace () { return &m_MMIO; }
	CXHCICommandManager *GetCommandManager () { return m_pCommandManager; }
	void *AllocateSharedMem (size_t n, size_t nAlign = 64, size_t = 0)
	{
		void *p = aligned_alloc (nAlign, (n + nAlign-1) / nAlign * nAlign); memset (p, 0, n); return p;
	}
	void FreeSharedMem (void *p) { free (p); }
	int ControlMessage (CUSBEndpoint *pEndpoint, u8 nType, u8 nRequest, u16 nValue, u16 nIndex, void *pData, u16 nSize);
	void EndpointHalted () { m_bEndpointHalted = true; }
	CXHCIMMIOSpace m_MMIO; CXHCICommandManager *m_pCommandManager; bool m_bEndpointHalted;
};
