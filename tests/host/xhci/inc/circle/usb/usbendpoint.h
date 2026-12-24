// Circle's, for tests/host/xhci
#pragma once
#include <circle/usb/usb.h>
#include <circle/types.h>
enum TEndpointType { EndpointTypeControl, EndpointTypeBulk, EndpointTypeInterrupt, EndpointTypeIsochronous };
class CXHCIEndpoint;
class CUSBEndpoint
{
public:
	CUSBEndpoint (TEndpointType Type, unsigned nNumber) : m_Type (Type), m_nNumber (nNumber), m_pX (0) {}
	TEndpointType GetType () const { return m_Type; }
	unsigned GetNumber () const { return m_nNumber; }
	TEndpointType m_Type; unsigned m_nNumber; CXHCIEndpoint *m_pX;
};
