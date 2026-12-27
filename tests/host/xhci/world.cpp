// The made-up world: see world.h.
#include "world.h"
#include <circle/usb/xhci.h>
#include <circle/usb/xhcimmiospace.h>
#include <stdio.h>
#include <sys/mman.h>
#include <ucontext.h>
#include <unistd.h>

u64 g_Now = 1000000;
bool g_bLog = false, g_bAcross64K = false;
int g_nRequests = 0;
u64 g_nMoment = 0;
std::function<void (u64)> g_AtMoment;
std::function<int (TDevice *)> g_Fault;
bool g_bIsochronous = false;
std::function<void (void)> g_OtherCore;

static TDevice *s_pRoot[XHCI_CONFIG_MAX_PORTS];

// ---- Circle's log, asserts, interrupts, memory

static std::deque<std::string> s_LastLog;
static unsigned s_nCritical = 0;
static bool s_bInIRQ = false;
static TIRQHandler *s_pIRQHandler = 0;
static void *s_pIRQParam;
static bool s_bIRQPending = false;

extern "C" void assertion_failed (const char *pExpr, const char *pFile, int nLine)
{
	const char *pName = strrchr (pFile, '/');
	printf ("HALT %s:%d: %s (%s, %.3f s, moment %lu)\n", pName ? pName + 1 : pFile, nLine, pExpr,
		s_bInIRQ ? "interrupt" : "task", g_Now / 1e6, g_nMoment);
	for (auto &Line : s_LastLog) printf ("    | %s\n", Line.c_str ());
	fflush (stdout);
	_exit (42);
}

CLogger *CLogger::Get (void) { static CLogger s; return &s; }

void CLogger::WriteV (const char *pFrom, TLogSeverity Severity, const char *pMessage, va_list Args)
{
	char Line[400];
	int n = snprintf (Line, sizeof Line, "%.3f %s: ", g_Now / 1e6, pFrom);
	vsnprintf (Line + n, sizeof Line - n, pMessage, Args);
	if (g_bLog) printf ("    %s\n", Line);
	s_LastLog.push_back (Line);
	if (s_LastLog.size () > 12) s_LastLog.pop_front ();
	if (Severity == LogPanic) assertion_failed (Line, "panic", 0);
}

void CLogger::Write (const char *pFrom, TLogSeverity Severity, const char *pMessage, ...)
{
	va_list Args;
	va_start (Args, pMessage);
	WriteV (pFrom, Severity, pMessage, Args);
	va_end (Args);
}

void EnterCritical (unsigned) { s_nCritical++; }
void LeaveCritical (void) { assert (s_nCritical > 0); s_nCritical--; }
unsigned CurrentExecutionLevel (void) { return s_bInIRQ ? IRQ_LEVEL : TASK_LEVEL; }
void CInterruptSystem::ConnectIRQ (unsigned, TIRQHandler *pHandler, void *pParam) { s_pIRQHandler = pHandler; s_pIRQParam = pParam; }
void CInterruptSystem::DisconnectIRQ (unsigned) { s_pIRQHandler = 0; }

uintptr CMemorySystem::GetCoherentPage (unsigned nSlot)
{
	static u8 *p = (u8 *) mmap (0, 4 << 20, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_32BIT, -1, 0);
	return (uintptr) p + nSlot * (uintptr) PAGE_SIZE;
}

// The heap: on cache lines, as Circle's. (A block put across a boundary is not freed.)
void *operator new (size_t n)
{
	if (g_bAcross64K && n >= 512 && n <= 0x8000)
	{
		return (u8 *) aligned_alloc (0x10000, 0x20000) + 0x10000 - 256;
	}
	return aligned_alloc (64, (n + 63) & ~63ul);
}
void *operator new[] (size_t n) { return ::operator new (n); }
void *operator new (size_t n, int) { return ::operator new (n); }
void *operator new[] (size_t n, int) { return ::operator new (n); }
void operator delete (void *p) noexcept { if (((uintptr) p & 0xFFFF) != 0xFF00) free (p); }
void operator delete[] (void *p) noexcept { ::operator delete (p); }
void operator delete (void *p, size_t) noexcept { ::operator delete (p); }
void operator delete[] (void *p, size_t) noexcept { ::operator delete (p); }

// (a PS4 pad's touchpad is one of Circle's mice, which would want a screen)
#include <circle/input/mousebehaviour.h>
CMouseBehaviour::CMouseBehaviour (void) {}
CMouseBehaviour::~CMouseBehaviour (void) {}
void CMouseBehaviour::Release (void) {}
void CMouseBehaviour::UpdateCursor (void) {}
boolean CMouseBehaviour::Setup (CDisplay *, boolean) { return TRUE; }
boolean CMouseBehaviour::SetCursor (unsigned, unsigned) { return TRUE; }
boolean CMouseBehaviour::ShowCursor (boolean) { return TRUE; }
void CMouseBehaviour::RegisterEventHandler (TMouseEventHandler *) {}
void CMouseBehaviour::MouseStatusChanged (unsigned, int, int, int) {}

// ---- the clock, timers and tasks. Whoever asks for the time lets some pass

struct TTimer { u64 At; TKernelTimerHandler *pHandler; void *pParam, *pContext; u64 nHandle; };
static std::vector<TTimer> s_Timers;
static u64 s_nLastHandle = 0;

CTimer *CTimer::Get (void) { static CTimer s; return &s; }
unsigned CTimer::GetTicks (void) const { Step (20); return g_Now / (1000000 / HZ); }
unsigned CTimer::GetClockTicks (void) { Step (1); return (unsigned) g_Now; }
void CTimer::SimpleusDelay (unsigned nUs) { Step (nUs); }
void CTimer::SimpleMsDelay (unsigned nMs) { for (unsigned i = 0; i < nMs * 10; i++) Step (100); }

TKernelTimerHandle CTimer::StartKernelTimer (unsigned nDelay, TKernelTimerHandler *pHandler, void *pParam, void *pContext)
{
	s_Timers.push_back ({ g_Now + nDelay * (1000000ul / HZ) + 1, pHandler, pParam, pContext, ++s_nLastHandle });
	return s_nLastHandle;
}

void CTimer::CancelKernelTimer (TKernelTimerHandle hTimer)
{
	for (size_t i = 0; i < s_Timers.size (); i++)
	{
		if (s_Timers[i].nHandle == hTimer) { s_Timers.erase (s_Timers.begin () + i); return; }
	}
}

static ucontext_t s_Context[2];			// the main loop's, the other task's
static int s_nTask = 0;
static bool s_bTwoTasks = false;

CScheduler *CScheduler::Get (void) { static CScheduler s; return &s; }

void CScheduler::Yield (void)
{
	assert (!s_bInIRQ);
	Step (50);
	if (s_bTwoTasks)
	{
		assert (s_nCritical == 0);
		int nFrom = s_nTask;
		s_nTask ^= 1;
		swapcontext (&s_Context[nFrom], &s_Context[s_nTask]);
	}
}

void SetTask (void (*pTask) (void))
{
	static const size_t StackSize = 1 << 20;
	getcontext (&s_Context[1]);
	s_Context[1].uc_stack.ss_sp = malloc (StackSize);
	s_Context[1].uc_stack.ss_size = StackSize;
	s_Context[1].uc_link = 0;
	makecontext (&s_Context[1], pTask, 0);
	s_bTwoTasks = true;
}

// ---- devices

bool TDevice::Attached (void)
{
	if (pParent == 0)
	{
		for (TDevice *p : s_pRoot) if (p == this) return true;
		return false;
	}
	const TPort &P = pParent->Port[nParentPort];
	return P.pDevice == this && (P.usStatus & PORT_ENABLE__MASK) && (P.usStatus & PORT_POWER__MASK) && pParent->Attached ();
}

static int Give (const TBytes &Data, const TSetupData &Setup, u8 *pData)
{
	int n = std::min ((int) Data.size (), (int) Setup.wLength);
	memcpy (pData, Data.data (), n);
	return n;
}

static void ResetToggles (TDevice *pDevice)
{
	for (auto &E : pDevice->Endpoint) { E.second.bHalted = false; E.second.nToggle = 0; }
}

int TDevice::Answer (const TSetupData &S, u8 *pData)
{
	if (Control)
	{
		int nResult = Control (S, pData);
		if (nResult != NAK) return nResult;
	}

	int nType = S.bmRequestType, nValue = S.wValue, nIndex = S.wIndex;
	switch (nType << 8 | S.bRequest)
	{
	case 0x8006:					// GET_DESCRIPTOR
		switch (nValue >> 8)
		{
		case DESCRIPTOR_DEVICE:		return Give (DeviceDesc, S, pData);
		case DESCRIPTOR_CONFIGURATION:	return Give (ConfigDesc, S, pData);
		case DESCRIPTOR_STRING:
			{
				if ((nValue & 255) == 0) return Give ({ 4, 3, 9, 4 }, S, pData);
				auto Text = Strings.find (nValue & 255);
				if (Text == Strings.end ()) return Stall;
				TBytes Desc = { (u8) (2 + 2 * Text->second.size ()), 3 };
				for (char c : Text->second) { Desc.push_back (c); Desc.push_back (0); }
				return Give (Desc, S, pData);
			}
		}
		return Stall;
	case 0x0009:	nConfiguration = nValue; ResetToggles (this); return 0;
	case 0x010B:	return 0;			// SET_INTERFACE
	case 0x0201:					// CLEAR_FEATURE, an endpoint's halt
		{
			auto E = Endpoint.find (nIndex & 0x8F);
			if (E == Endpoint.end ()) return Stall;
			E->second.bHalted = false;
			E->second.nToggle = 0;
			return 0;
		}
	}

	if (nPorts != 0)
	{
		if (nType == 0xA0 && S.bRequest == 6) return Give (HubDesc, S, pData);
		if (nType == 0xA0 && S.bRequest == 0) return Give ({ 0, 0, 0, 0 }, S, pData);
		if (nType == 0x20) return 0;
		if (nIndex < 1 || nIndex > nPorts) return Stall;
		TPort &P = Port[nIndex - 1];
		switch (nType << 8 | S.bRequest)
		{
		case 0xA300:				// GET_STATUS
			memcpy (pData, &P.usStatus, 2);
			memcpy (pData + 2, &P.usChange, 2);
			return 4;
		case 0x2303:				// SET_FEATURE
			if (nValue == PORT_POWER)
			{
				P.usStatus |= PORT_POWER__MASK;
				if (P.pDevice) { P.usStatus |= PORT_CONNECTION__MASK; P.usChange |= C_PORT_CONNECTION__MASK; }
			}
			if (nValue == PORT_RESET)
			{
				P.ResetEnd = g_Now + 15000;
				P.usStatus = (P.usStatus & ~PORT_ENABLE__MASK) | PORT_RESET__MASK;
				if (P.pDevice) P.pDevice->nSlot = 0;
			}
			return 0;
		case 0x2301:				// CLEAR_FEATURE
			if (nValue == PORT_POWER) P.usStatus &= ~(PORT_POWER__MASK | PORT_CONNECTION__MASK | PORT_ENABLE__MASK);
			if (nValue == PORT_ENABLE) P.usStatus &= ~PORT_ENABLE__MASK;
			if (nValue >= C_PORT_CONNECTION) P.usChange &= ~(1 << (nValue - C_PORT_CONNECTION));
			return 0;
		}
	}

	return (nType & 0x20) && !(nType & 0x80) ? 0 : Stall;	// (any class request to it is taken)
}

// The ports' resets come to an end
static void RunHub (TDevice *pHub)
{
	for (int i = 0; i < pHub->nPorts; i++)
	{
		TDevice::TPort &P = pHub->Port[i];
		if (P.ResetEnd != 0 && g_Now >= P.ResetEnd)
		{
			P.ResetEnd = 0;
			P.usStatus &= ~PORT_RESET__MASK;
			P.usChange |= C_PORT_RESET__MASK;
			if (P.pDevice)
			{
				P.usStatus &= ~(PORT_LOW_SPEED__MASK | PORT_HIGH_SPEED__MASK);
				P.usStatus |= PORT_ENABLE__MASK | (P.pDevice->Speed == USBSpeedLow ? PORT_LOW_SPEED__MASK
								 : P.pDevice->Speed == USBSpeedHigh ? PORT_HIGH_SPEED__MASK : 0);
				P.pDevice->nSlot = P.pDevice->nConfiguration = 0;
				ResetToggles (P.pDevice);
			}
		}
		if (P.pDevice && P.pDevice->nPorts) RunHub (P.pDevice);
	}
}

TDevice *NewDevice (TUSBSpeed Speed, int nVendor, int nProduct, const TBytes &Interfaces, int nInterfaces)
{
	TDevice *p = new TDevice;
	p->Speed = Speed;
	p->DeviceDesc = { 18, 1, 0, 2, 0, 0, 0, (u8) (Speed == USBSpeedLow ? 8 : 64), (u8) nVendor, (u8) (nVendor >> 8),
			  (u8) nProduct, (u8) (nProduct >> 8), 0, 1, 1, 2, 0, 1 };
	p->Strings = { { 1, "Maker" }, { 2, "Thing with a long name" } };
	int n = 9 + Interfaces.size ();
	p->ConfigDesc = { 9, 2, (u8) n, (u8) (n >> 8), (u8) nInterfaces, 1, 0, 0x80, 50 };
	p->ConfigDesc.insert (p->ConfigDesc.end (), Interfaces.begin (), Interfaces.end ());
	return p;
}

TDevice *NewHub (int nPorts)
{
	TDevice *p = NewDevice (USBSpeedHigh, 0x2109, 0x3431, { 9, 4, 0, 0, 1, 9, 0, 0, 0, 7, 5, 0x81, 3, 2, 0, 12 }, 1);
	p->DeviceDesc[4] = 9;
	p->nPorts = nPorts;
	p->HubDesc = { 9, 0x29, (u8) nPorts, 0, 0, 50, 100, 0, 0xFF };
	p->Endpoint[0x81].Transfer = [p] (u8 *pData, int n)
	{
		unsigned nChanged = 0;
		for (int i = 0; i < p->nPorts; i++) if (p->Port[i].usChange) nChanged |= 2 << i;
		if (nChanged == 0) return (int) NAK;
		n = std::min (n, p->nPorts / 8 + 1);
		memcpy (pData, &nChanged, n);
		return n;
	};
	return p;
}

void Plug (TDevice *pHub, int nPort, TDevice *pDevice)
{
	TDevice::TPort &P = pHub->Port[nPort];
	P.pDevice = pDevice;
	pDevice->pParent = pHub;
	pDevice->nParentPort = nPort;
	pDevice->nSlot = pDevice->nConfiguration = 0;
	P.usStatus &= ~(PORT_ENABLE__MASK | PORT_LOW_SPEED__MASK | PORT_HIGH_SPEED__MASK);
	if (P.usStatus & PORT_POWER__MASK) { P.usStatus |= PORT_CONNECTION__MASK; P.usChange |= C_PORT_CONNECTION__MASK; }
}

void Unplug (TDevice *pHub, int nPort)
{
	TDevice::TPort &P = pHub->Port[nPort];
	if (P.pDevice) P.pDevice->nSlot = 0;
	P.pDevice = 0;
	P.ResetEnd = 0;
	if (P.usStatus & PORT_CONNECTION__MASK) P.usChange |= C_PORT_CONNECTION__MASK;
	if (P.usStatus & PORT_ENABLE__MASK) P.usChange |= C_PORT_ENABLE__MASK;
	P.usStatus &= PORT_POWER__MASK;
}

// ---- the controller: slots, rings, registers

enum { EPDisabled, EPRunning, EPHalted, EPStopped, EPError };		// (4.8.3)
struct THostEndpoint
{
	int nState = EPDisabled, nToggle = 0, nMaxPacket = 0;
	TXHCITRB *pDequeue = 0;
	u32 nCycle = 1;
	bool bDoorbell = false, bHangs = false, bNew = true;
	u64 Next = 0;			// when it is looked at again
	unsigned nInterval = 0;		// us, 0: bulk or control
	bool bIsochronous = false;
	int nMissed = 0;		// packets passed over still
};
struct TSlot { bool bUsed = false; TDevice *pDevice = 0; TXHCIDeviceContext *pContext = 0; THostEndpoint EP[32]; };

static TSlot s_Slot[XHCI_CONFIG_MAX_SLOTS + 1];
static u32 s_nCommand, s_nStatus = XHCI_REG_OP_USBSTS_HCH, s_nIMAN;
static u32 s_nPortSC[XHCI_CONFIG_MAX_PORTS];
static u64 s_PortResetEnd[XHCI_CONFIG_MAX_PORTS];
static u64 s_nContexts;
static TXHCITRB *s_pCommandDequeue;
static u32 s_nCommandCycle;
static bool s_bCommandDoorbell = false, s_bCommandHangs = false;
static u64 s_CommandAt = 0;
static TXHCITRB *s_pEventRing;
static u32 s_nEventRingSize, s_nEventIndex, s_nEventCycle = 1;
static u64 s_nEventDequeue;

unsigned SlotsUsed (void)
{
	unsigned n = 0;
	for (auto &S : s_Slot) n += S.bUsed;
	return n;
}

static unsigned Type (TXHCITRB *p) { return p->Control >> 10 & 63; }

static void Event (u64 nParameter, unsigned nCode, u32 nLength, unsigned nType, unsigned nSlot = 0, unsigned nEP = 0)
{
	TXHCITRB *p = &s_pEventRing[s_nEventIndex];
	p->Parameter = nParameter;
	p->Status = nCode << 24 | nLength;
	p->Control = nType << 10 | nSlot << 24 | nEP << 16 | s_nEventCycle;
	if (++s_nEventIndex == s_nEventRingSize) { s_nEventIndex = 0; s_nEventCycle ^= 1; }
	s_bIRQPending = true;
}

static void Advance (TXHCITRB *&p, u32 &nCycle)
{
	p++;
	if (Type (p) == XHCI_TRB_TYPE_LINK)
	{
		if (p->Control & XHCI_LINK_TRB_CONTROL_TC) nCycle ^= 1;
		p = (TXHCITRB *) p->Parameter;
	}
}

static TDevice *Route (unsigned nRootPort, unsigned nRoute)
{
	TDevice *p = s_pRoot[nRootPort - 1];
	for (; p && (nRoute & 15); nRoute >>= 4)
	{
		int nPort = nRoute & 15;
		if (nPort > p->nPorts || !(p->Port[nPort - 1].usStatus & PORT_ENABLE__MASK)) return 0;
		p = p->Port[nPort - 1].pDevice;
	}
	return p;
}

static void Moment (void)
{
	g_nMoment++;
	if (g_AtMoment) g_AtMoment (g_nMoment);
}

static void SetState (TSlot &S, int nEP, int nState)
{
	S.EP[nEP].nState = nState;
	S.pContext->Endpoint[nEP - 1].EPState = nState;
}

static void SetDequeue (THostEndpoint &E, u64 nPointer)
{
	E.pDequeue = (TXHCITRB *) (nPointer & ~15ul);
	E.nCycle = nPointer & 1;
	E.bNew = true;
}

// Returns the completion code; -1: it never ends
static int Command (TXHCITRB *p, unsigned &nSlot)
{
	enum { Success = 1, TransactionError = 4, TRBError = 5, SlotNotEnabled = 11, NoSlots = 9, ParameterError = 17,
	       ContextStateError = 19 };
	nSlot = p->Control >> 24;
	int nEP = p->Control >> 16 & 31;
	if (Type (p) == XHCI_TRB_TYPE_CMD_ENABLE_SLOT)
	{
		for (nSlot = 1; nSlot <= XHCI_CONFIG_MAX_SLOTS; nSlot++)
		{
			if (!s_Slot[nSlot].bUsed)
			{
				s_Slot[nSlot] = TSlot ();
				s_Slot[nSlot].bUsed = true;
				return Success;
			}
		}
		nSlot = 0;
		return NoSlots;
	}
	if (nSlot > XHCI_CONFIG_MAX_SLOTS || !s_Slot[nSlot].bUsed) return SlotNotEnabled;

	TSlot &S = s_Slot[nSlot];
	THostEndpoint &E = S.EP[nEP];
	TXHCIInputContext *pInput = (TXHCIInputContext *) p->Parameter;
	switch (Type (p))
	{
	case XHCI_TRB_TYPE_CMD_DISABLE_SLOT:
		if (S.pDevice && S.pDevice->nSlot == (int) nSlot) S.pDevice->nSlot = 0;
		S = TSlot ();
		return Success;
	case XHCI_TRB_TYPE_CMD_ADDRESS_DEVICE:
		{
			S.pContext = (TXHCIDeviceContext *) ((u64 *) s_nContexts)[nSlot];
			TDevice *d = Route (pInput->Device.Slot.RootHubPortNumber, pInput->Device.Slot.RouteString);
			if (!d || !d->Attached () || d->nSlot != 0) return TransactionError;
			int nFault = g_Fault ? g_Fault (d) : 0;
			if (nFault == Hang) return -1;
			if (nFault) return TransactionError;
			S.pDevice = d;
			d->nSlot = nSlot;
			memcpy (S.pContext, &pInput->Device, sizeof *S.pContext);
			SetDequeue (S.EP[1], pInput->Device.Endpoint[0].TRDequeuePointer);
			SetState (S, 1, EPRunning);
		}
		return Success;
	case XHCI_TRB_TYPE_CMD_CONFIGURE_ENDPOINT:
		for (int i = 2; i < 32; i++)
		{
			if (!(pInput->Control.AddContextFlags & 1u << i)) continue;
			auto &C = pInput->Device.Endpoint[i - 1];
			if (C.MaxPacketSize == 0) return ParameterError;
			S.EP[i] = THostEndpoint ();
			SetDequeue (S.EP[i], C.TRDequeuePointer);
			S.EP[i].nMaxPacket = C.MaxPacketSize;
			S.EP[i].nInterval = (C.EPType & 3) == 2 ? 0 : 125 << C.Interval;
			S.EP[i].bIsochronous = (C.EPType & 3) == 1;
			if (S.EP[i].bIsochronous && C.CErr != 0) assertion_failed ("an isochronous endpoint has an error count", "world.cpp", 0);
			S.pContext->Endpoint[i - 1] = C;
			SetState (S, i, EPRunning);
		}
		return Success;
	case XHCI_TRB_TYPE_CMD_RESET_ENDPOINT:
		if (E.nState != EPHalted) return ContextStateError;
		SetState (S, nEP, EPStopped);
		E.nToggle = 0;
		E.bDoorbell = false;
		return Success;
	case XHCI_TRB_TYPE_CMD_STOP_ENDPOINT:
		if (E.nState != EPRunning) return ContextStateError;
		if (E.bDoorbell && (E.pDequeue->Control & 1) == E.nCycle)
		{
			Event (XHCI_TO_DMA (E.pDequeue), 26, 0, XHCI_TRB_TYPE_EVENT_TRANSFER, nSlot, nEP);
		}
		E.bDoorbell = E.bHangs = false;
		SetState (S, nEP, EPStopped);
		return Success;
	case XHCI_TRB_TYPE_CMD_SET_TR_DEQUEUE_PTR:
		if (E.nState != EPStopped && E.nState != EPError) return ContextStateError;
		SetDequeue (E, p->Parameter);
		return Success;
	case XHCI_TRB_TYPE_CMD_EVALUATE_CONTEXT:
	case XHCI_TRB_TYPE_CMD_NO_OP:
		return Success;
	}
	return TRBError;
}

static void RunCommands (void)
{
	if (!s_bCommandDoorbell || s_bCommandHangs || g_Now < s_CommandAt) return;
	if ((s_pCommandDequeue->Control & 1) != s_nCommandCycle) { s_bCommandDoorbell = false; return; }
	TXHCITRB *p = s_pCommandDequeue;
	Moment ();
	unsigned nSlot;
	int nCode = Command (p, nSlot);
	if (nCode < 0) { s_bCommandHangs = true; return; }
	Advance (s_pCommandDequeue, s_nCommandCycle);
	Event (XHCI_TO_DMA (p), nCode, 0, XHCI_TRB_TYPE_EVENT_CMD_COMPLETION, nSlot);
}

// A packet each interval (4.10.3): nobody answers one that goes out; an error is an event of its own and halts
// nothing; one with no request waiting is an underrun, and the endpoint sleeps until its doorbell rings
static void RunIsochronous (unsigned nSlot, int nEP)
{
	TSlot &S = s_Slot[nSlot];
	THostEndpoint &E = S.EP[nEP];
	const bool bIn = nEP & 1;
	auto Done = [&] (u64 nTRB, int nCode, u32 nLeft) { Event (nTRB, nCode, nLeft, XHCI_TRB_TYPE_EVENT_TRANSFER, nSlot, nEP); };
	if ((E.pDequeue->Control & 1) != E.nCycle)
	{
		E.bDoorbell = false;
		Done (0, bIn ? 15 : 14, 0);
		return;
	}
	Moment ();
	if (!S.bUsed || E.nState != EPRunning) return;

	TXHCITRB *p = E.pDequeue;
	const int nSize = p->Status & 0x1FFFF;
	const bool bTell = p->Control & 0x20;
	if (Type (p) != XHCI_TRB_TYPE_ISOCH || !(p->Control >> 31)) assertion_failed ("not an isochronous packet, as soon as possible", "world.cpp", 0);
	if (p->Status >> 17 & 31) assertion_failed ("a TD size for a TD of one TRB", "world.cpp", 0);
	if (nSize > E.nMaxPacket) assertion_failed ("a packet larger than its endpoint's", "world.cpp", 0);
	if ((p->Parameter ^ (p->Parameter + nSize - 1)) & ~0xFFFFul) assertion_failed ("a TRB's buffer lies across 64 KB", "world.cpp", 0);

	TDevice *d = S.pDevice;
	const bool bThere = d && d->nSlot == (int) nSlot && d->Attached ();
	g_bIsochronous = true;
	const int nFault = g_Fault && bThere ? g_Fault (d) : 0;
	g_bIsochronous = false;
	if (nFault == Hang) { E.bHangs = true; return; }
	Advance (E.pDequeue, E.nCycle);
	E.Next += E.nInterval;
	if (E.nMissed > 0) { E.nMissed--; return; }
	if (nFault == Missed) { E.nMissed = 2; Done (XHCI_TO_DMA (p), 23, nSize); return; }
	if (nFault) { Done (XHCI_TO_DMA (p), nFault == Babble && bIn ? 3 : 4, nSize); return; }

	int nResult = bIn ? (int) NAK : nSize;
	if (bThere && d->nConfiguration)
	{
		auto Found = d->Endpoint.find (nEP >> 1 | (bIn ? 0x80 : 0));
		if (Found != d->Endpoint.end ())
		{
			static u8 Buffer[2048];
			nResult = Found->second.Transfer (bIn ? Buffer : (u8 *) p->Parameter, nSize);
			if (bIn && nResult > 0) memcpy ((void *) p->Parameter, Buffer, std::min (nResult, nSize));
		}
	}
	if (nResult < 0) { Done (XHCI_TO_DMA (p), 4, nSize); return; }
	if (nResult > nSize) { Done (XHCI_TO_DMA (p), 3, 0); return; }
	if (bTell) Done (XHCI_TO_DMA (p), nResult < nSize ? 13 : 1, nSize - nResult);
}

static void RunEndpoint (unsigned nSlot, int nEP)
{
	TSlot &S = s_Slot[nSlot];
	THostEndpoint &E = S.EP[nEP];
	if (E.nState != EPRunning || !E.bDoorbell || E.bHangs || g_Now < E.Next) return;
	if (E.bIsochronous)
	{
		while (E.nState == EPRunning && E.bDoorbell && !E.bHangs && g_Now >= E.Next) RunIsochronous (nSlot, nEP);
		return;
	}
	if ((E.pDequeue->Control & 1) != E.nCycle) { E.bDoorbell = false; return; }
	if (E.bNew)
	{
		Moment ();
		if (!S.bUsed || E.nState != EPRunning) return;
		E.bNew = false;
		if (nEP == 1 && S.pDevice && S.pDevice->nControlUs != 0)
		{
			E.Next = g_Now + S.pDevice->nControlUs;
			return;
		}
	}

	TDevice *d = S.pDevice;
	auto Done = [&] (TXHCITRB *p, int nCode, u32 nLeft)
	{
		Event (XHCI_TO_DMA (p), nCode, nLeft, XHCI_TRB_TYPE_EVENT_TRANSFER, nSlot, nEP);
	};
	auto Fails = [&] (TXHCITRB *p, int nWhy)
	{
		if (nWhy == Hang) { E.bHangs = true; return; }
		SetState (S, nEP, EPHalted);
		E.bDoorbell = false;
		E.bNew = true;
		Done (p, nWhy == Stall ? 6 : nWhy == Babble ? 3 : 4, 0);
	};
	auto Check64K = [] (TXHCITRB *p)
	{
		u32 n = p->Status & 0x1FFFF;
		if ((p->Parameter ^ (p->Parameter + n - 1)) & ~0xFFFFul) assertion_failed ("a TRB's buffer lies across 64 KB", "world.cpp", 0);
	};

	int nFault = !d || d->nSlot != (int) nSlot || !d->Attached () ? (int) Error : g_Fault ? g_Fault (d) : 0;
	TXHCITRB *p = E.pDequeue;
	if (nEP == 1)
	{
		TSetupData Setup;
		memcpy (&Setup, &p->Parameter, sizeof Setup);
		TXHCITRB *pLast = p, *pData = 0;
		u32 nCycle = E.nCycle;
		Advance (pLast, nCycle);
		if (Type (pLast) == XHCI_TRB_TYPE_DATA_STAGE) { pData = pLast; Check64K (pData); Advance (pLast, nCycle); }
		if (nFault) { Fails (p, nFault); return; }

		static u8 Buffer[0x10000];
		const bool bIn = Setup.bmRequestType & 0x80;
		if (pData && !bIn) memcpy (Buffer, (void *) pData->Parameter, pData->Status & 0x1FFFF);
		int nResult = d->Answer (Setup, Buffer);
		if (nResult < 0) { Fails (pData ? pData : pLast, nResult); return; }
		if (pData && bIn) memcpy ((void *) pData->Parameter, Buffer, nResult);
		E.pDequeue = pLast;
		E.nCycle = nCycle;
		Advance (E.pDequeue, E.nCycle);
		E.Next = g_Now + 150;
		E.bNew = true;
		Done (pLast, 1, 0);		// (the status stage: it does not say that the data was short)
		return;
	}

	Check64K (p);
	const bool bIn = nEP & 1;
	const int nSize = p->Status & 0x1FFFF;
	if (nFault) { E.Next = g_Now + 100; Fails (p, nFault); return; }
	auto Found = d->Endpoint.find (nEP >> 1 | (bIn ? 0x80 : 0));
	if (Found == d->Endpoint.end () || !d->nConfiguration) { Fails (p, Error); return; }
	TDevice::TEndpoint &D = Found->second;
	if (D.bHalted) { Fails (p, Stall); return; }

	static u8 Buffer[0x20000];
	int nResult = nSize;
	const bool bRepeat = D.nToggle != E.nToggle;	// (it takes ours for one it had, or we its)
	if (!bRepeat || bIn)
	{
		nResult = D.Transfer (bIn ? Buffer : (u8 *) p->Parameter, nSize);
		if (nResult == NAK) { E.Next = g_Now + std::max (E.nInterval, 125u); return; }
		if (nResult < 0)
		{
			if (nResult == Stall) D.bHalted = true;
			Fails (p, nResult);
			return;
		}
	}
	if (bRepeat) D.nToggle = E.nToggle;
	if (bRepeat && bIn) { E.Next = g_Now + 125; return; }
	if (nResult > nSize) { Fails (p, Babble); return; }
	if (bIn) memcpy ((void *) p->Parameter, Buffer, nResult);
	const int nPackets = std::max (1, (nResult + E.nMaxPacket - 1) / E.nMaxPacket);
	if (nPackets & 1) { E.nToggle ^= 1; D.nToggle ^= 1; }
	Advance (E.pDequeue, E.nCycle);
	E.bNew = true;
	E.Next = g_Now + (E.nInterval ? E.nInterval : 20 + nResult / 40);
	Done (p, nResult < nSize ? 13 : 1, nSize - nResult);
}

void Step (unsigned nUs)
{
	static bool bIn = false, bOther = false;
	g_Now += nUs;
	if (g_OtherCore && !bOther) { bOther = true; g_OtherCore (); bOther = false; }
	if (bIn) return;
	bIn = true;
	if (!(s_nStatus & XHCI_REG_OP_USBSTS_HCH))
	{
		for (int i = 0; i < XHCI_CONFIG_MAX_PORTS; i++)
		{
			if (s_pRoot[i] && s_pRoot[i]->nPorts) RunHub (s_pRoot[i]);
			if (s_PortResetEnd[i] && g_Now >= s_PortResetEnd[i])
			{
				s_PortResetEnd[i] = 0;
				s_nPortSC[i] = (s_nPortSC[i] & ~XHCI_REG_OP_PORTS_PORTSC_PR) | XHCI_REG_OP_PORTS_PORTSC_PRC;
				if (s_pRoot[i]) { s_nPortSC[i] |= XHCI_REG_OP_PORTS_PORTSC_PED; s_pRoot[i]->nSlot = 0; }
				Event ((u64) (i + 1) << 24, 1, 0, XHCI_TRB_TYPE_EVENT_PORT_STATUS_CHANGE);
			}
		}
		RunCommands ();
		for (unsigned i = 1; i <= XHCI_CONFIG_MAX_SLOTS; i++)
		{
			for (int nEP = 1; s_Slot[i].bUsed && nEP < 32; nEP++)
			{
				if (s_Slot[i].EP[nEP].bDoorbell && g_Now >= s_Slot[i].EP[nEP].Next) RunEndpoint (i, nEP);
			}
		}
	}
	bIn = false;

	if (s_bInIRQ || s_nCritical) return;
	s_bInIRQ = true;
	for (size_t i = 0; i < s_Timers.size ();)
	{
		if (g_Now < s_Timers[i].At) { i++; continue; }
		TTimer T = s_Timers[i];
		s_Timers.erase (s_Timers.begin () + i);
		T.pHandler (T.nHandle, T.pParam, T.pContext);
		i = 0;
	}
	if (s_bIRQPending && s_pIRQHandler && (s_nIMAN & 2)) { s_bIRQPending = false; s_pIRQHandler (s_pIRQParam); }
	s_bInIRQ = false;
}

void PlugRoot (int nPort, TDevice *pDevice)
{
	s_pRoot[nPort] = pDevice;
	u32 &SC = s_nPortSC[nPort];
	SC &= ~(XHCI_REG_OP_PORTS_PORTSC_CCS | XHCI_REG_OP_PORTS_PORTSC_PED | XHCI_REG_OP_PORTS_PORTSC_PORT_SPEED__MASK);
	if (pDevice)
	{
		pDevice->nSlot = 0;
		pDevice->pParent = 0;
		int nSpeed = pDevice->Speed == USBSpeedLow ? 2 : pDevice->Speed == USBSpeedHigh ? 3 : pDevice->Speed == USBSpeedSuper ? 4 : 1;
		SC |= XHCI_REG_OP_PORTS_PORTSC_CCS | 0x200 | nSpeed << XHCI_REG_OP_PORTS_PORTSC_PORT_SPEED__SHIFT;
		if (nSpeed == 4) SC |= XHCI_REG_OP_PORTS_PORTSC_PED;
	}
	SC |= XHCI_REG_OP_PORTS_PORTSC_CSC;
	if (s_pEventRing) Event ((u64) (nPort + 1) << 24, 1, 0, XHCI_TRB_TYPE_EVENT_PORT_STATUS_CHANGE);
}

CXHCIMMIOSpace::CXHCIMMIOSpace (uintptr) {}
CXHCIMMIOSpace::~CXHCIMMIOSpace (void) {}
void CXHCIMMIOSpace::DumpStatus (void) {}

u32 CXHCIMMIOSpace::cap_read32 (u32 nOffset)
{
	return nOffset == XHCI_REG_CAP_HCSPARAMS1 ? XHCI_CONFIG_MAX_SLOTS | XHCI_CONFIG_MAX_PORTS << 24
	     : nOffset == XHCI_REG_CAP_HCSPARAMS2 ? 4u << 27 : 0;
}

u32 CXHCIMMIOSpace::op_read32 (u32 nOffset)
{
	Step (1);
	switch (nOffset)
	{
	case XHCI_REG_OP_USBCMD:	return s_nCommand;
	case XHCI_REG_OP_USBSTS:	return s_nStatus;
	case XHCI_REG_OP_PAGESIZE:	return 1;
	case XHCI_REG_OP_CRCR:		return s_bCommandHangs ? XHCI_REG_OP_CRCR_CRR : 0;
	}
	return nOffset >= XHCI_REG_OP_PORTS_BASE ? s_nPortSC[(nOffset - XHCI_REG_OP_PORTS_BASE) / XHCI_REG_OP_PORTS_PORT__SIZE] : 0;
}

boolean CXHCIMMIOSpace::op_wait32 (u32 nOffset, u32 nMask, u32 nValue, unsigned nTimeoutUs)
{
	u64 Start = g_Now;
	do
	{
		if ((op_read32 (nOffset) & nMask) == nValue) return TRUE;
		Step (50);
	}
	while (g_Now - Start < nTimeoutUs);
	return FALSE;
}

void CXHCIMMIOSpace::op_write32 (u32 nOffset, u32 nValue)
{
	if (nOffset != XHCI_REG_OP_USBCMD) return;
	s_nCommand = nValue & XHCI_REG_OP_USBCMD_HCRST ? 0 : nValue;
	s_nStatus = s_nCommand & XHCI_REG_OP_USBCMD_RUN_STOP ? s_nStatus & ~XHCI_REG_OP_USBSTS_HCH : s_nStatus | XHCI_REG_OP_USBSTS_HCH;
}

void CXHCIMMIOSpace::op_write64 (u32 nOffset, u64 nValue)
{
	if (nOffset == XHCI_REG_OP_DCBAAP) s_nContexts = nValue;
	if (nOffset != XHCI_REG_OP_CRCR) return;
	if (!(nValue & XHCI_REG_OP_CRCR_CA))
	{
		s_pCommandDequeue = (TXHCITRB *) (nValue & ~63ul);
		s_nCommandCycle = nValue & 1;
	}
	else if (s_bCommandHangs)
	{
		// (two events: the command's, and that the ring stopped, at the next one's place)
		TXHCITRB *p = s_pCommandDequeue;
		Advance (s_pCommandDequeue, s_nCommandCycle);
		Event (XHCI_TO_DMA (p), 25, 0, XHCI_TRB_TYPE_EVENT_CMD_COMPLETION);
		Event (XHCI_TO_DMA (s_pCommandDequeue), 24, 0, XHCI_TRB_TYPE_EVENT_CMD_COMPLETION);
		s_bCommandHangs = s_bCommandDoorbell = false;
	}
}

void CXHCIMMIOSpace::db_write32 (unsigned nSlot, u32 nTarget)
{
	if (nSlot == 0) { s_bCommandDoorbell = true; s_CommandAt = g_Now + 5; return; }
	THostEndpoint &E = s_Slot[nSlot].EP[nTarget];
	if (E.nState == EPStopped) SetState (s_Slot[nSlot], nTarget, EPRunning);
	if (!E.bIsochronous || !E.bDoorbell) E.Next = std::max (E.Next, g_Now + 5);
	E.bDoorbell = true;
}

u32 CXHCIMMIOSpace::pt_read32 (unsigned nPort, u32) { return s_nPortSC[nPort]; }

void CXHCIMMIOSpace::pt_write32 (unsigned nPort, u32, u32 nValue)
{
	u32 &SC = s_nPortSC[nPort];
	SC &= ~(nValue & 0xFE0000);			// (the changes: written 1 to clear)
	if (nValue & XHCI_REG_OP_PORTS_PORTSC_PED) SC &= ~XHCI_REG_OP_PORTS_PORTSC_PED;
	if ((nValue & XHCI_REG_OP_PORTS_PORTSC_PR) && !(SC & XHCI_REG_OP_PORTS_PORTSC_PR))
	{
		SC |= XHCI_REG_OP_PORTS_PORTSC_PR;
		s_PortResetEnd[nPort] = g_Now + 12000;
		if (s_pRoot[nPort]) s_pRoot[nPort]->nSlot = 0;
	}
}

u32 CXHCIMMIOSpace::rt_read32 (u32) { return 0; }
u32 CXHCIMMIOSpace::rt_read32 (unsigned, u32) { return s_nIMAN; }
u64 CXHCIMMIOSpace::rt_read64 (unsigned, u32) { return s_nEventDequeue; }

void CXHCIMMIOSpace::rt_write32 (unsigned, u32 nOffset, u32 nValue)
{
	if (nOffset == XHCI_REG_RT_IR_IMAN) s_nIMAN = nValue & 2;
}

void CXHCIMMIOSpace::rt_write64 (unsigned, u32 nOffset, u64 nValue)
{
	if (nOffset == XHCI_REG_RT_IR_ERSTBA_LO)
	{
		TXHCIERSTEntry *p = (TXHCIERSTEntry *) nValue;
		s_pEventRing = (TXHCITRB *) p->RingSegmentBase;
		s_nEventRingSize = p->RingSegmentSize;
	}
	if (nOffset == XHCI_REG_RT_IR_ERDP_LO)
	{
		s_nEventDequeue = nValue & ~15ul;
		if (s_pEventRing && s_nEventDequeue != XHCI_TO_DMA (&s_pEventRing[s_nEventIndex])) s_bIRQPending = true;
	}
}
