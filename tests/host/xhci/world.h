// A made-up world for Circle's USB stack: a clock with timers and tasks, an
// xHCI controller written from the specification (not measured), hubs, and
// devices that fail, hang or are pulled out at any transfer. world.cpp has it,
// devices.h the devices, plug-test.cpp what is tried.
#pragma once
#include <circle/types.h>
#include <circle/usb/usb.h>
#include <circle/usb/usbhub.h>
#include <deque>
#include <functional>
#include <map>
#include <string>
#include <vector>

typedef std::vector<u8> TBytes;

// What an endpoint's or a control request's handler gives beside a length
// (Missed: isochronous: the controller had no time for this packet and the next two, and says so once)
enum { NAK = -1, Stall = -2, Error = -3, Babble = -4, Hang = -5, Missed = -6 };

struct TDevice
{
	TUSBSpeed Speed = USBSpeedFull;
	TBytes DeviceDesc, ConfigDesc, HubDesc;
	std::map<int, std::string> Strings;

	// By endpoint address: a transfer of up to n bytes, to p (IN) or from it; isochronous: a packet
	struct TEndpoint { std::function<int (u8 *p, int n)> Transfer; bool bHalted = false; int nToggle = 0; };
	std::map<int, TEndpoint> Endpoint;
	// Before what every device answers; NAK: not one of its own
	std::function<int (const TSetupData &, u8 *)> Control;

	unsigned nControlUs = 0;		// before it answers a control request
	int nSlot = 0, nConfiguration = 0;
	TDevice *pParent = 0;			// the hub it is in
	int nParentPort = 0;

	struct TPort { TDevice *pDevice = 0; u16 usStatus = 0, usChange = 0; u64 ResetEnd = 0; };
	int nPorts = 0;				// a hub
	TPort Port[8];

	bool Attached (void);
	int Answer (const TSetupData &Setup, u8 *pData);
};

TDevice *NewDevice (TUSBSpeed Speed, int nVendor, int nProduct, const TBytes &Interfaces, int nInterfaces);
TDevice *NewHub (int nPorts);
void Plug (TDevice *pHub, int nPort, TDevice *pDevice);
void Unplug (TDevice *pHub, int nPort);
void PlugRoot (int nPort, TDevice *pDevice);	// a root port; 0: unplugged

extern u64 g_Now;				// us
extern bool g_bLog;				// the log to stdout as it comes
// Each transfer and command is a moment: called before it, with its number
extern u64 g_nMoment;
extern std::function<void (u64)> g_AtMoment;
// Asked for each transaction and Address Device: 0, or what goes wrong
extern std::function<int (TDevice *)> g_Fault;
extern bool g_bIsochronous;			// (it is one of those that is asked for)
// A second task, which gets its turn at each Yield of the first (and the other way round)
void SetTask (void (*pTask) (void));
// From now on blocks of 512 bytes and more lie across a 64 KB boundary
extern bool g_bAcross64K;

void Step (unsigned nUs);
// Another core's part, at each step of the time, whatever this one does
extern std::function<void (void)> g_OtherCore;
unsigned SlotsUsed (void);
