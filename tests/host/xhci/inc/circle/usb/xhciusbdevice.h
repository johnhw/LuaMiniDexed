// Circle's, for tests/host/xhci
#pragma once
#include <circle/usb/xhci.h>
#include <circle/usb/xhciendpoint.h>
#include <circle/usb/usbendpoint.h>
class CXHCIUSBDevice
{
public:
	CXHCIUSBDevice () : m_pEndpoint0 (0) { for (auto &p : m_pEndpoint) p = 0; }
	TUSBSpeed GetSpeed () { return USBSpeedHigh; }
	u8 GetSlotID () { return 1; }
	boolean IsEndpoint0Busy () { return m_pEndpoint[1] != 0 && m_pEndpoint[1]->IsInTransfer (); }
	void RegisterEndpoint (u8 nID, CXHCIEndpoint *p) { m_pEndpoint[nID] = p; }
	TXHCIDeviceContext *GetDeviceContext () { return &m_Context; }
	CUSBEndpoint *GetEndpoint0 () { return m_pEndpoint0; }
	void DumpStatus () {}
	CXHCIEndpoint *m_pEndpoint[32]; CUSBEndpoint *m_pEndpoint0; TXHCIDeviceContext m_Context;
};
