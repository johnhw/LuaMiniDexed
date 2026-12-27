// The Pi as a USB MIDI device (usb.gadget): Circle's gadget code, with our
// patches, against a made-up USB device controller (its registers, the DWC2's)
// and the computer at the other end, which resets the bus, configures the Pi
// again, plays early, goes to sleep and does not read. Each case ends with a
// note each way.
#include <circle/devicenameservice.h>
#include <circle/usb/dwhci.h>
#include <circle/usb/dwhciregister.h>
#include <circle/usb/gadget/usbmidigadget.h>
#include <circle/usb/usbmidi.h>
#include <map>
#include <stdio.h>
#include <string>

struct THalt { std::string Why; };

static u64 s_Now = 1000000;			// us
static bool s_bSaysDisabled;			// the core has an interrupt for an endpoint disabled
static unsigned s_nLogged = 0;			// warnings

// ---- the controller's registers

static std::map<u32, u32> s_Register;
static std::map<u32, void *> s_Buffer;		// by what BUS_ADDRESS gave
static TIRQHandler *s_pHandler = 0;
static void *s_pParam;
static unsigned s_nCritical = 0;
static bool s_bInIRQ = false;
static const u32 Enabled = 1u << 31, Stalled = 1u << 21;

u32 BusAddress (uintptr nAddress)
{
	s_Buffer[(u32) nAddress] = (void *) nAddress;
	return (u32) nAddress;
}

static u32 Endpoints (void)			// those with an interrupt
{
	u32 n = 0;
	for (unsigned i = 0; i < 8; i++)
	{
		if (s_Register[DWHCI_DEV_IN_EP_INT (i)] & s_Register[DWHCI_DEV_IN_EP_COMMON_INT_MASK]) n |= 1u << i;
		if (s_Register[DWHCI_DEV_OUT_EP_INT (i)] & s_Register[DWHCI_DEV_OUT_EP_COMMON_INT_MASK]) n |= 1u << (16 + i);
	}
	return n;
}

static u32 ReadRegister (u32 nAddress)
{
	switch (nAddress)
	{
	case DWHCI_CORE_VENDOR_ID:		return 0x4F54280A;
	case DWHCI_CORE_RESET:			return DWHCI_CORE_RESET_AHB_IDLE;
	case DWHCI_DEV_ALL_EPS_INT_STAT:	return Endpoints ();
	case DWHCI_CORE_INT_STAT:
		{
			u32 nEPs = Endpoints () & s_Register[DWHCI_DEV_ALL_EPS_INT_MASK];
			return s_Register[nAddress] | (nEPs & 0xFFFF ? 1 << 18 : 0) | (nEPs >> 16 ? 1 << 19 : 0);
		}
	}
	return s_Register[nAddress];
}

static void WriteRegister (u32 nAddress, u32 nValue)
{
	u32 &R = s_Register[nAddress];
	if (nAddress == DWHCI_CORE_RESET)
	{
		if (nValue & DWHCI_CORE_RESET_SOFT_RESET) s_Register.clear ();
		return;
	}
	if (nAddress == DWHCI_CORE_INT_STAT) { R &= ~nValue; return; }
	for (unsigned i = 0; i < 8; i++)
	{
		if (nAddress == DWHCI_DEV_IN_EP_INT (i) || nAddress == DWHCI_DEV_OUT_EP_INT (i)) { R &= ~nValue; return; }
		const bool bIn = nAddress == DWHCI_DEV_IN_EP_CTRL (i);
		if (!bIn && nAddress != DWHCI_DEV_OUT_EP_CTRL (i)) continue;
		if (nValue & DWHCI_DEV_EP_CTRL_EP_DISABLE)
		{
			if (s_bSaysDisabled && (R & Enabled) && i != 0)
			{
				s_Register[bIn ? DWHCI_DEV_IN_EP_INT (i) : DWHCI_DEV_OUT_EP_INT (i)] |= DWHCI_DEV_IN_EP_INT_EP_DISABLED;
			}
			nValue &= ~(DWHCI_DEV_EP_CTRL_EP_DISABLE | Enabled);
		}
		else nValue |= R & Enabled;
		R = nValue & ~(3u << 26 | 3u << 28);		// (commands, not kept)
		return;
	}
	R = nValue;
}

static void Interrupts (void)
{
	for (unsigned n = 0; !s_bInIRQ && s_nCritical == 0 && s_pHandler
			     && (s_Register[DWHCI_CORE_AHB_CFG] & DWHCI_CORE_AHB_CFG_GLOBALINT_MASK)
			     && (ReadRegister (DWHCI_CORE_INT_STAT) & s_Register[DWHCI_CORE_INT_MASK]); n++)
	{
		if (n == 1000) throw THalt { "an interrupt that is never cleared" };
		s_bInIRQ = true;
		try { s_pHandler (s_pParam); } catch (...) { s_bInIRQ = false; throw; }
		s_bInIRQ = false;
	}
}

CDWHCIRegister::CDWHCIRegister (u32 nAddress) : m_bValid (FALSE), m_nAddress (nAddress) {}
CDWHCIRegister::CDWHCIRegister (u32 nAddress, u32 nValue) : m_bValid (TRUE), m_nAddress (nAddress), m_nBuffer (nValue) {}
CDWHCIRegister::~CDWHCIRegister (void) {}
u32 CDWHCIRegister::Read (void) { m_bValid = TRUE; return m_nBuffer = ReadRegister (m_nAddress); }
void CDWHCIRegister::Write (void) { assert (m_bValid); WriteRegister (m_nAddress, m_nBuffer); }
u32 CDWHCIRegister::Get (void) const { assert (m_bValid); return m_nBuffer; }
void CDWHCIRegister::Set (u32 nValue) { m_nBuffer = nValue; m_bValid = TRUE; }
boolean CDWHCIRegister::IsSet (u32 nMask) const { return (m_nBuffer & nMask) != 0; }
void CDWHCIRegister::And (u32 nMask) { assert (m_bValid); m_nBuffer &= nMask; }
void CDWHCIRegister::Or (u32 nMask) { assert (m_bValid); m_nBuffer |= nMask; }
void CDWHCIRegister::ClearAll (void) { Set (0); }
void CDWHCIRegister::SetAll (void) { Set (~0u); }
void CDWHCIRegister::Dump (void) const {}

// ---- Circle's

extern "C" void assertion_failed (const char *pExpr, const char *pFile, int nLine)
{
	throw THalt { std::string (pExpr) + ", " + pFile + ":" + std::to_string (nLine) };
}

CLogger *CLogger::Get (void) { static CLogger s; return &s; }
void CLogger::Write (const char *, TLogSeverity Severity, const char *pMessage, ...)
{
	if (Severity == LogPanic) throw THalt { pMessage };
	if (Severity == LogWarning) s_nLogged++;
}

CTimer *CTimer::Get (void) { static CTimer s; return &s; }
unsigned CTimer::GetTicks (void) const { return s_Now / 10000; }
unsigned CTimer::GetClockTicks (void) { return s_Now; }
void CTimer::SimpleMsDelay (unsigned nMs) { s_Now += nMs * 1000; }
void CTimer::SimpleusDelay (unsigned nUs) { s_Now += nUs; }
CScheduler *CScheduler::Get (void) { static CScheduler s; return &s; }
void CInterruptSystem::ConnectIRQ (unsigned, TIRQHandler *pHandler, void *pParam) { s_pHandler = pHandler; s_pParam = pParam; }
void CInterruptSystem::DisconnectIRQ (unsigned) { s_pHandler = 0; }
void EnterCritical (unsigned) { s_nCritical++; }
void LeaveCritical (void) { if (--s_nCritical == 0) Interrupts (); }
unsigned CurrentExecutionLevel (void) { return s_bInIRQ ? IRQ_LEVEL : TASK_LEVEL; }

// ---- the computer

static void Suspend (void) { s_Register[DWHCI_CORE_INT_STAT] |= DWHCI_CORE_INT_MASK_USB_SUSPEND; Interrupts (); }

static void ResetBus (void)
{
	for (unsigned i = 1; i < 8; i++)
	{
		s_Register[DWHCI_DEV_IN_EP_CTRL (i)] &= ~DWHCI_DEV_EP_CTRL_ACTIVE_EP;
		s_Register[DWHCI_DEV_OUT_EP_CTRL (i)] &= ~DWHCI_DEV_EP_CTRL_ACTIVE_EP;
	}
	s_Register[DWHCI_CORE_INT_STAT] |= DWHCI_CORE_INT_MASK_USB_RESET_INTR;
	Interrupts ();
	s_Register[DWHCI_CORE_INT_STAT] |= DWHCI_CORE_INT_MASK_ENUM_DONE;
	Interrupts ();
}

// To an endpoint of the Pi's; false: it takes nothing now
static bool Give (unsigned nEP, const void *pData, u32 nLength, u32 nInterrupt = DWHCI_DEV_OUT_EP_INT_XFER_COMPLETE)
{
	u32 &Control = s_Register[DWHCI_DEV_OUT_EP_CTRL (nEP)], &Size = s_Register[DWHCI_DEV_OUT_EP_XFER_SIZ (nEP)];
	if (!(Control & Enabled)) return false;
	nLength = std::min (nLength, Size & (nEP ? 0x7FFFF : 0x7F));
	memcpy (s_Buffer[s_Register[DWHCI_DEV_OUT_EP_DMA_ADDR (nEP)]], pData, nLength);
	Size -= nLength;
	Control &= ~Enabled;
	s_Register[DWHCI_DEV_OUT_EP_INT (nEP)] |= nInterrupt;
	Interrupts ();
	return true;
}

// From one; how much, -1: it has nothing
static int Take (unsigned nEP, u8 *pData)
{
	u32 &Control = s_Register[DWHCI_DEV_IN_EP_CTRL (nEP)], &Size = s_Register[DWHCI_DEV_IN_EP_XFER_SIZ (nEP)];
	if (!(Control & Enabled)) return -1;
	u32 nLength = Size & (nEP ? 0x7FFFF : 0x7F);
	if (pData) memcpy (pData, s_Buffer[s_Register[DWHCI_DEV_IN_EP_DMA_ADDR (nEP)]], nLength);
	Size -= nLength;
	Control &= ~Enabled;
	s_Register[DWHCI_DEV_IN_EP_INT (nEP)] |= DWHCI_DEV_IN_EP_INT_XFER_COMPLETE;
	Interrupts ();
	return nLength;
}

static int Request (u8 nType, u8 nRequest, u16 nValue, u16 nIndex, u16 nLength, u8 *pData = 0)
{
	TSetupData Setup = { nType, nRequest, nValue, nIndex, nLength };
	s_Register[DWHCI_DEV_IN_EP_CTRL (0)] &= ~Stalled;
	if (!Give (0, &Setup, sizeof Setup, DWHCI_DEV_OUT_EP_INT_SETUP_DONE)) return -1;
	if (s_Register[DWHCI_DEV_IN_EP_CTRL (0)] & Stalled) return -1;
	if (!(nType & REQUEST_IN)) return Take (0, 0) < 0 ? -1 : 0;
	int nGot = 0, n;
	do
	{
		if ((n = Take (0, pData + nGot)) < 0) return -1;
		nGot += n;
	}
	while (n == 64 && nGot < nLength);
	return Give (0, &Setup, 0) ? nGot : -1;
}

static void Configure (u8 nConfiguration)
{
	assert (Request (REQUEST_OUT, SET_CONFIGURATION, nConfiguration, 0, 0) == 0);
}

// Found and configured, as a computer does it
static void Enumerate (void)
{
	u8 Data[300];
	ResetBus ();
	assert (Request (REQUEST_IN, GET_DESCRIPTOR, DESCRIPTOR_DEVICE << 8, 0, 64, Data) >= 18);
	ResetBus ();
	assert (Request (REQUEST_OUT, SET_ADDRESS, 7, 0, 0) == 0);
	assert (Request (REQUEST_IN, GET_DESCRIPTOR, DESCRIPTOR_CONFIGURATION << 8, 0, 255, Data) >= 9);
	Configure (1);
}

// ---- the kernel's side

class CGadget : public CUSBMIDIGadget
{
public:
	CGadget (void) : CUSBMIDIGadget (new CInterruptSystem, 0x1209, 0xF043) {}
};
static CGadget *s_pGadget;
static CUSBMIDIDevice *s_pMIDI;
static int s_nCame;

static void Packet (unsigned, u8 *, unsigned, unsigned, void *) { s_nCame++; }
static void Gone (CDevice *, void *) { s_pMIDI = 0; }

static void Pass (void)				// of the main loop
{
	if (s_pGadget->UpdatePlugAndPlay () && s_pMIDI == 0
	    && (s_pMIDI = (CUSBMIDIDevice *) CDeviceNameService::Get ()->GetDevice ("umidi1", FALSE)) != 0)
	{
		s_pMIDI->RegisterPacketHandler (Packet, 0);
		s_pMIDI->RegisterRemovedHandler (Gone, 0);
	}
}

static const u8 Note[4] = { 0x09, 0x90, 60, 100 };	// (a USB MIDI packet)

static bool Send (void) { return s_pMIDI && s_pMIDI->SendPlainMIDI (0, Note + 1, 3); }

static bool BothWays (void)
{
	u8 Data[600];
	s_nCame = 0;
	return Give (1, Note, 4) && s_nCame == 1 && Send () && Take (2, Data) == 4 && memcmp (Data, Note, 4) == 0;
}

enum { Plain, EarlyNote, Reset, NoConfiguration, OneSleepyPass, Sleeps, SendsAtReset, NobodyReads, Cases };
static const char *const Name[Cases] =
{
	"plugged in",
	"a note before the main loop's next pass",
	"the bus reset, and configured again",
	"configuration 0, then 1",
	"configured, then asleep, in one pass; then awake",
	"asleep and awake 50 times",
	"a note out as the bus was reset",
	"a computer that reads nothing for a while",
};

static bool Run (int nCase)
{
	new CDeviceNameService;
	s_pGadget = new CGadget;
	assert (s_pGadget->Initialize ());
	Pass ();
	Enumerate ();
	if (nCase == EarlyNote) Give (1, Note, 4);
	if (nCase == OneSleepyPass)
	{
		Suspend ();
		Pass ();
		Pass ();
		if (s_pMIDI) return false;	// (nothing is plugged in)
		Enumerate ();
	}
	Pass ();
	if (!BothWays ()) return false;

	switch (nCase)
	{
	case Reset:
		Enumerate ();
		break;
	case NoConfiguration:
		Configure (0);
		Pass ();
		Configure (1);
		break;
	case Sleeps:
		for (unsigned i = 0; i < 50; i++)
		{
			Suspend ();
			Pass ();
			Enumerate ();
			Pass ();
			if (!BothWays ()) return false;
		}
		break;
	case SendsAtReset:
		ResetBus ();
		Send ();
		Enumerate ();
		break;
	case NobodyReads:
		for (unsigned i = 0; i < 3000; i++) { Send (); s_Now += 1000; }
		if (s_nLogged > 1) { printf ("%u lines in the log\n", s_nLogged); return false; }
		{
			u8 Data[600];
			int n, nOld = 0;
			while ((n = Take (2, Data)) > 0) nOld += n / 4;
			if (nOld > 1) { printf ("%d old messages\n", nOld); return false; }
		}
		break;
	}
	Pass ();
	return BothWays ();
}

int main (int argc, char **argv)
{
	int nCase = atoi (argv[1]);
	s_bSaysDisabled = argc > 2;
	bool bOK = false;
	try { bOK = Run (nCase); }
	catch (THalt &Halt) { printf ("HALT: %s\n", Halt.Why.c_str ()); }
	printf ("%s: %s%s\n", bOK ? "ok" : "FAILED", Name[nCase], s_bSaysDisabled ? " (the core tells of endpoints disabled)" : "");
	return !bOK;
}
