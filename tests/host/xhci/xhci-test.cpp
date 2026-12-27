// The xHCI endpoint and command code (Circle's, with circle-usb-errors.diff)
// against a controller made up here, that does what the xHCI specification says
// of the transfer and command rings, the states of an endpoint (4.8.3: an error
// halts it, and it does nothing more until it is reset) and the data toggles.
// The device behind it answers as each test says: well, with an error, never.
#define private public
#include <circle/usb/xhciendpoint.h>
#include <circle/usb/xhcidevice.h>
#include <circle/usb/xhciusbdevice.h>
#include <circle/usb/usbrequest.h>
#undef private
#include <deque>
#include <stdio.h>

int g_nRequests = 0;
unsigned g_nTicks = 1000;
bool g_bLog = false;

static int s_nFailed = 0;
#define CHECK(c, ...) do { if (!(c)) { s_nFailed++; printf ("FAILED (line %d) %s: ", __LINE__, #c); printf (__VA_ARGS__); printf ("\n"); } } while (0)

enum TAnswer { Good, Stall = 6, Transaction = 4, Babble = 3, Hang = 100 };
enum TState { Disabled, Running, Halted, Stopped };

struct THostEP
{
	TState State = Disabled;
	TXHCITRB *pDeq = 0;
	u32 nCycle = 1;
	bool bDoorbell = false, bBusy = false;
	int nToggle = 0;		// ours
	int nDeviceToggle = 0;		// the device's
	bool bDeviceHalted = false;
	std::deque<int> Answers;	// Good when empty
	unsigned nMoved = 0;		// transfers whose data arrived
	unsigned nLost = 0;		// dropped: the wrong toggle
};

static THostEP s_EP[32];
static CXHCIDevice s_HC;
static CXHCIUSBDevice *s_pDevice;
static TXHCITRB *s_pCmdDeq; static u32 s_nCmdCycle;
static bool s_bCommandHangs = false, s_bCommandStuck = false, s_bRefuse = false;
static unsigned s_nCommands = 0, s_nAborts = 0;

static unsigned Type (TXHCITRB *p) { return (p->Control >> 10) & 0x3F; }
static bool Ready (TXHCITRB *p, u32 nCycle) { return (p->Control & 1) == nCycle; }
static void Next (TXHCITRB *&p, u32 &nCycle)
{
	p++;
	if (Type (p) == XHCI_TRB_TYPE_LINK)
	{
		if (p->Control & XHCI_LINK_TRB_CONTROL_TC) nCycle ^= 1;
		p = (TXHCITRB *) p->Parameter;
	}
}

static void Event (unsigned nEP, int nCode)
{
	if (s_pDevice->m_pEndpoint[nEP]) s_pDevice->m_pEndpoint[nEP]->TransferEvent (nCode, 0, 0);
}

void ControllerRun ()
{
	for (unsigned nEP = 1; nEP < 32; nEP++)
	{
		THostEP &E = s_EP[nEP];
		while (E.State == Running && E.bDoorbell && !E.bBusy)
		{
			if (!Ready (E.pDeq, E.nCycle)) { E.bDoorbell = false; break; }
			int nAnswer = Good;
			if (!E.Answers.empty ()) { nAnswer = E.Answers.front (); E.Answers.pop_front (); }
			if (E.bDeviceHalted && nEP != 1) nAnswer = Stall;
			if (nAnswer == Hang) { E.bBusy = true; break; }
			if (nAnswer != Good)
			{
				E.State = Halted;
				if (nAnswer == Stall) E.bDeviceHalted = true;
				Event (nEP, nAnswer);
				break;
			}
			TXHCITRB *pSetup = E.pDeq;
			while (!(E.pDeq->Control & XHCI_TRANSFER_TRB_CONTROL_IOC)) Next (E.pDeq, E.nCycle);
			Next (E.pDeq, E.nCycle);
			if (nEP == 1)
			{
				E.bDeviceHalted = false;
				// CLEAR_FEATURE (ENDPOINT_HALT)
				if ((pSetup->Parameter1 & 0xFFFF) == 0x0102)
				{
					unsigned nAddress = pSetup->Parameter2 & 0xFF;
					THostEP &T = s_EP[(nAddress & 15) * 2 + (nAddress >> 7)];
					T.nDeviceToggle = 0; T.bDeviceHalted = false;
				}
			}
			else if (E.nToggle != E.nDeviceToggle) { E.nLost++; E.nDeviceToggle ^= 1; continue; }
			else { E.nToggle ^= 1; E.nDeviceToggle ^= 1; }
			E.nMoved++;
			Event (nEP, 1);
		}
	}
}

static int Command (TXHCITRB *p)
{
	unsigned nEP = (p->Control >> 16) & 0x1F;
	THostEP &E = s_EP[nEP];
	switch (Type (p))
	{
	case XHCI_TRB_TYPE_CMD_RESET_ENDPOINT:
		if (E.State != Halted) return 19;
		E.State = Stopped; E.nToggle = 0; E.bBusy = false;
		return 1;
	case XHCI_TRB_TYPE_CMD_STOP_ENDPOINT:
		if (E.State != Running) return 19;
		if (E.bBusy) Event (nEP, 26);
		E.State = Stopped; E.bBusy = false; E.bDoorbell = false;
		return 1;
	case XHCI_TRB_TYPE_CMD_SET_TR_DEQUEUE_PTR:
		if (E.State != Stopped) return 19;
		E.pDeq = (TXHCITRB *) (p->Parameter & ~15ULL); E.nCycle = p->Parameter & 1;
		return 1;
	case XHCI_TRB_TYPE_CMD_CONFIGURE_ENDPOINT:
		{
			if (s_bRefuse) return 8;		// bandwidth
			TXHCIInputContext *pContext = (TXHCIInputContext *) p->Parameter;
			for (nEP = 2; nEP < 32; nEP++)
			{
				if (!(pContext->Control.AddContextFlags & (1u << nEP))) continue;
				THostEP &E = s_EP[nEP];
				CHECK (!E.bBusy, "endpoint %u configured with a transfer in it", nEP);
				u64 nDeq = pContext->Device.Endpoint[nEP-1].TRDequeuePointer;
				E.State = Running; E.nToggle = 0; E.bDoorbell = false;
				E.pDeq = (TXHCITRB *) (nDeq & ~15ULL); E.nCycle = nDeq & 1;
			}
		}
		return 1;
	}
	return 1;
}

void CXHCIMMIOSpace::db_write32 (unsigned nSlot, u32 nValue)
{
	if (nSlot != 0)
	{
		if (s_EP[nValue].State == Stopped) s_EP[nValue].State = Running;
		s_EP[nValue].bDoorbell = true;
		return;
	}
	while (!s_bCommandStuck && Ready (s_pCmdDeq, s_nCmdCycle))
	{
		if (s_bCommandHangs) { s_bCommandStuck = true; return; }
		s_nCommands++;
		TXHCITRB *p = s_pCmdDeq;
		Next (s_pCmdDeq, s_nCmdCycle);
		s_HC.m_pCommandManager->CommandCompleted (p, Command (p), 1);
	}
}

void CXHCIMMIOSpace::op_write64 (u32 nOffset, u64 nValue)
{
	if (nOffset != XHCI_REG_OP_CRCR) return;
	if (!(nValue & XHCI_REG_OP_CRCR_CA)) { s_pCmdDeq = (TXHCITRB *) (nValue & ~63ULL); s_nCmdCycle = nValue & 1; return; }
	// (the ring runs: the pointer written is not used)
	s_nAborts++;
	if (s_bCommandStuck)
	{
		TXHCITRB *p = s_pCmdDeq;
		Next (s_pCmdDeq, s_nCmdCycle);
		s_HC.m_pCommandManager->CommandCompleted (p, 25, 1);
		s_bCommandStuck = false;
	}
}

boolean CXHCIMMIOSpace::op_wait32 (u32, u32, u32, unsigned) { return !s_bCommandStuck; }

int CXHCIDevice::ControlMessage (CUSBEndpoint *pEndpoint, u8 nType, u8 nRequest, u16 nValue, u16 nIndex, void *pData, u16 nSize)
{
	TSetupData Setup = {nType, nRequest, nValue, nIndex, nSize};
	CUSBRequest URB (pEndpoint, pData, nSize, &Setup);
	return pEndpoint->m_pX->Transfer (&URB, 0) ? URB.GetResultLength () : -1;
}

// A device's bulk or interrupt endpoint, asked again as the drivers do
struct TDevice
{
	CXHCIUSBDevice Device;
	CUSBEndpoint EP0 {EndpointTypeControl, 0}, In {EndpointTypeInterrupt, 1}, Out {EndpointTypeBulk, 2};
	u8 *pBuffer = new u8[64];
	unsigned nGood = 0, nBad = 0; TUSBError Last = USBErrorUnknown;

	TDevice ()
	{
		s_pDevice = &Device;
		for (auto &E : s_EP) E = THostEP ();
		Device.m_pEndpoint0 = &EP0;
		EP0.m_pX = new CXHCIEndpoint (&Device, &s_HC);
		s_EP[1].State = Running; s_EP[1].pDeq = EP0.m_pX->m_pTransferRing->GetFirstTRB ();
		TUSBEndpointDescriptor D = {7, DESCRIPTOR_ENDPOINT, 0x81, 3, 64, 4};
		In.m_pX = new CXHCIEndpoint (&Device, &D, &s_HC);
		TUSBEndpointDescriptor O = {7, DESCRIPTOR_ENDPOINT, 0x02, 2, 64, 0};
		Out.m_pX = new CXHCIEndpoint (&Device, &O, &s_HC);
	}
	~TDevice () { delete In.m_pX; delete Out.m_pX; delete EP0.m_pX; delete [] pBuffer; }

	static void Done (CUSBRequest *pURB, void *, void *pContext)
	{
		TDevice *p = (TDevice *) pContext;
		if (pURB->GetStatus ()) p->nGood++;
		else { p->nBad++; p->Last = pURB->GetUSBError (); }
		delete pURB;
	}
	void Ask ()
	{
		CUSBRequest *pURB = new CUSBRequest (&In, pBuffer, 64);
		pURB->SetCompletionRoutine (Done, 0, this);
		CHECK (In.m_pX->TransferAsync (pURB, 0), "asked");
	}
	bool Send () { CUSBRequest URB (&Out, pBuffer, 64); return Out.m_pX->Transfer (&URB, 0); }
	int Control (u8 nRequest = 6) { return s_HC.ControlMessage (&EP0, 0x80, nRequest, 0x100, 0, pBuffer, 18); }
};

int main ()
{
	CXHCICommandManager Commands (&s_HC);
	s_HC.m_pCommandManager = &Commands;

	{	// all well, round the rings
		TDevice D;
		for (unsigned i = 0; i < 300; i++) { D.Ask (); ControllerRun (); CHECK (D.Send (), "send %u", i); CHECK (D.Control () == 18, "control %u", i); }
		CHECK (D.nGood == 300 && s_EP[3].nMoved == 300 && s_EP[4].nMoved == 300, "%u %u", D.nGood, s_EP[4].nMoved);
	}
	{	// a control request refused: the next is not (nor waits 3 s)
		TDevice D;
		for (unsigned i = 0; i < 100; i++)
		{
			s_EP[1].Answers.push_back (i % 3 ? Stall : Transaction);
			unsigned nStart = g_nTicks;
			CHECK (D.Control () < 0, "refused");
			CHECK (D.Control () == 18, "the next, %u", i);
			CHECK (g_nTicks - nStart < 100, "%u ticks", g_nTicks - nStart);
		}
	}
	{	// the IN endpoint halts: named, let go of, reset, on again; asked before
		// the reset or after it
		TDevice D;
		for (unsigned i = 0; i < 400; i++)
		{
			static const int Errors[] = {Stall, Transaction, Babble};
			static const TUSBError Names[] = {USBErrorStall, USBErrorTransaction, USBErrorBabble};
			for (unsigned n = i % 5; n > 0; n--) { D.Ask (); ControllerRun (); }
			unsigned nGood = D.nGood;
			s_EP[3].Answers.push_back (Errors[i % 3]);
			s_HC.m_bEndpointHalted = false;
			D.Ask (); ControllerRun ();
			CHECK (D.nBad == i + 1 && D.Last == Names[i % 3] && s_HC.m_bEndpointHalted, "the error, %u", i);
			if (i % 2) { D.Ask (); ControllerRun (); CHECK (D.nGood == nGood, "waits, %u", i); }
			g_nTicks += 100;
			CHECK (D.In.m_pX->Recover (), "recovers, %u", i);
			if (!(i % 2)) D.Ask ();
			ControllerRun ();
			CHECK (D.nGood == nGood + 1, "on again, %u", i);
			if (s_nFailed > 10) break;
		}
		CHECK (s_EP[3].nLost == 0, "%u lost by the toggle", s_EP[3].nLost);
	}
	{	// a transfer never answered: taken back after 3 s, and the next goes
		TDevice D;
		for (unsigned i = 0; i < 100; i++)
		{
			if (i & 1) CHECK (D.Send (), "before %u", i);
			s_EP[4].Answers.push_back (Hang);
			unsigned nStart = g_nTicks;
			CHECK (!D.Send (), "hangs");
			CHECK (g_nTicks - nStart < 4*HZ, "%u ticks", g_nTicks - nStart);
			CHECK (!s_EP[4].bBusy && D.Out.m_pX->m_pURB[0] == 0, "nothing left behind");
			// as the drive's Reset does
			s_HC.ControlMessage (&D.EP0, 2, 1, 0, 2, 0, 0);
			D.Out.m_pX->ResetToggle ();
			CHECK (D.Send () && D.Send (), "after %u", i);
		}
		CHECK (s_EP[4].nLost == 0, "%u lost by the toggle", s_EP[4].nLost);
		s_EP[1].Answers.push_back (Hang);
		CHECK (D.Control () < 0, "control hangs");
		CHECK (D.Control () == 18, "control after");
	}
	{	// a device that does not answer the reset: given up, not 3 s each pass
		TDevice D;
		s_EP[3].Answers.push_back (Transaction); s_EP[1].Answers.push_back (Hang);
		D.Ask (); ControllerRun ();
		D.In.m_pX->Recover ();
		D.Ask ();				// (pending as the device goes)
		unsigned nStart = g_nTicks;
		for (unsigned i = 0; i < 20; i++) CHECK (D.In.m_pX->Recover (), "given up");
		CHECK (g_nTicks - nStart < 50, "%u ticks", g_nTicks - nStart);
	}
	CHECK (g_nRequests == 0, "%d requests lost", g_nRequests);
	{	// an endpoint the controller refused
		s_bRefuse = true;
		TDevice D;
		CHECK (!D.Out.m_pX->IsValid (), "refused");
		for (unsigned i = 0; i < 3; i++) CHECK (!D.Send (), "sent");
		D.Out.m_pX->ResetToggle ();
		s_bRefuse = false;
	}
	{	// a command that hangs: aborted, and those after it work
		TDevice D;
		for (unsigned i = 0; i < 100; i++)
		{
			s_bCommandHangs = true;
			CHECK (Commands.DisableSlot (2) == XHCI_PRIV_COMPLETION_CODE_TIMEOUT, "hangs");
			s_bCommandHangs = false;
			CHECK (Commands.DisableSlot (2) == 1 && Commands.NoOp () == 1, "the next");
		}
		CHECK (s_nAborts == 100, "%u aborts", s_nAborts);
	}

	printf (s_nFailed ? "%d failed\n" : "xhci: ok (%u commands)\n", s_nFailed ? s_nFailed : s_nCommands);
	return s_nFailed != 0;
}
