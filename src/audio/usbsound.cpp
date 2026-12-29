//
// usbsound.cpp
//
// MiniDexed - Dexed FM synthesizer for bare metal Raspberry Pi
// Copyright (C) 2022  The MiniDexed Team
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program.  If not, see <http://www.gnu.org/licenses/>.
//
#include "usbsound.h"

#if RASPPI >= 4

#include <circle/synchronize.h>
#include <circle/timer.h>
#include <circle/usb/usb.h>
#include <circle/usb/usbaudio.h>
#include <circle/usb/usbdevice.h>
#include <circle/usb/usbdevicefactory.h>
#include <circle/usb/usbhostcontroller.h>
#include <circle/util.h>
#include <assert.h>

// ---- CUSBOutput

CUSBOutput::CUSBOutput (unsigned nSampleRate, unsigned nWriteFrames, unsigned nTransferMs)
:	CSecondOutput (nSampleRate, nSampleRate * nTransferMs / 1000, false),
	m_nRate (nSampleRate),
	m_nWriteFrames (nWriteFrames),
	m_nTransferMs (nTransferMs),
	m_nOpened (0),
	m_nOpenedSeen (0),
	m_pQueue (0),
	m_nQueueFrames (1),
	m_nIn (0),
	m_nOut (0),
	m_nTaken (0),
	m_nTakenTicks (0),
	m_pSound (0),
	m_pDescriptors (0),
	m_nDescriptors (0)
{
	assert (1 <= nTransferMs && nTransferMs <= MaxTransferMs);
	memset (&m_Info, 0, sizeof m_Info);
	m_Info.wanted = 1;

	while (m_nQueueFrames < QueueFrames (nWriteFrames))
	{
		m_nQueueFrames *= 2;
	}
	m_pQueue = new int32_t[2 * m_nQueueFrames];
}

CUSBOutput::~CUSBOutput (void)
{
	delete [] m_pQueue;
	delete [] m_pDescriptors;
}

void CUSBOutput::Write (const float *pStereo, unsigned nFrames, bool bSwapped)
{
	const unsigned nOpened = __atomic_load_n (&m_nOpened, __ATOMIC_ACQUIRE);
	if ((nOpened & 1) == 0)
	{
		return;
	}
	if (nOpened != m_nOpenedSeen)
	{
		m_nOpenedSeen = nOpened;
		Reset (m_nWriteFrames);
	}
	CSecondOutput::Write (pStereo, nFrames, bSwapped);
}

unsigned CUSBOutput::GetFrames (unsigned *pTicks)
{
	unsigned nTaken, nFrames;
	do
	{
		nTaken = __atomic_load_n (&m_nTaken, __ATOMIC_ACQUIRE);
		*pTicks = __atomic_load_n (&m_nTakenTicks, __ATOMIC_RELAXED);
		nFrames = m_nIn - __atomic_load_n (&m_nOut, __ATOMIC_RELAXED);
		__atomic_thread_fence (__ATOMIC_ACQUIRE);
	}
	while ((nTaken & 1) != 0 || nTaken != __atomic_load_n (&m_nTaken, __ATOMIC_RELAXED));
	return nFrames;
}

bool CUSBOutput::Queue (const int32_t *pFrames, unsigned nFrames)
{
	if (nFrames > m_nQueueFrames - (m_nIn - __atomic_load_n (&m_nOut, __ATOMIC_ACQUIRE)))
	{
		return false;
	}
	for (unsigned i = 0; i < nFrames; i++)
	{
		int32_t *pTo = m_pQueue + 2 * ((m_nIn + i) & (m_nQueueFrames - 1));
		pTo[0] = pFrames[2 * i];
		pTo[1] = pFrames[2 * i + 1];
	}
	__atomic_store_n (&m_nIn, m_nIn + nFrames, __ATOMIC_RELEASE);
	return true;
}

unsigned CUSBOutput::Take (int32_t *pFrames, unsigned nFrames)
{
	const unsigned nTicks = CTimer::GetClockTicks ();
	__atomic_store_n (&m_nTaken, m_nTaken + 1, __ATOMIC_RELAXED);
	__atomic_thread_fence (__ATOMIC_RELEASE);
	__atomic_store_n (&m_nTakenTicks, nTicks, __ATOMIC_RELAXED);

	const unsigned nThere = __atomic_load_n (&m_nIn, __ATOMIC_ACQUIRE) - m_nOut;
	const unsigned n = nThere < nFrames ? nThere : nFrames;
	for (unsigned i = 0; i < n; i++)
	{
		const int32_t *pFrom = m_pQueue + 2 * ((m_nOut + i) & (m_nQueueFrames - 1));
		pFrames[2 * i] = pFrom[0];
		pFrames[2 * i + 1] = pFrom[1];
	}
	__atomic_store_n (&m_nOut, m_nOut + n, __ATOMIC_RELEASE);

	__atomic_store_n (&m_nTaken, m_nTaken + 1, __ATOMIC_RELEASE);
	return n;
}

void CUSBOutput::Start (void)
{
	CUSBSound::s_pOutput = this;
	CUSBDeviceFactory::SetUserFactory (CUSBSound::Make);
}

void CUSBOutput::Process (void)
{
	if (m_pSound != 0)
	{
		m_pSound->Process ();
	}
}

void CUSBOutput::Seen (CUSBFunction *pFunction)
{
	const TUSBDeviceDescriptor *pDevice = pFunction->GetDevice ()->GetDeviceDescriptor ();
	const TUSBConfigurationDescriptor *pConfig = pFunction->GetDevice ()->GetConfigurationDescriptor ();
	delete [] m_pDescriptors;
	m_nDescriptors = sizeof *pDevice + pConfig->wTotalLength;
	m_pDescriptors = new u8[m_nDescriptors];
	memcpy (m_pDescriptors, pDevice, sizeof *pDevice);
	memcpy (m_pDescriptors + sizeof *pDevice, pConfig, pConfig->wTotalLength);

	m_Info.rate = 0;
	m_Info.vendor = pDevice->idVendor;
	m_Info.product = pDevice->idProduct;
	m_Info.high_speed = pFunction->GetDevice ()->GetSpeed () >= USBSpeedHigh;
}

void CUSBOutput::Refuse (const char *pWhy)
{
	m_Info.why = pWhy;
	m_Info.events++;
}

void CUSBOutput::Open (CUSBSound *pSound)
{
	m_pSound = pSound;
	m_Info.why = 0;
	m_Info.events++;

	__atomic_store_n (&m_nOut, __atomic_load_n (&m_nIn, __ATOMIC_ACQUIRE), __ATOMIC_RELEASE);	// (what an interface before it left)
	__atomic_store_n (&m_nOpened, m_nOpened + 1, __ATOMIC_RELEASE);
}

void CUSBOutput::Close (CUSBSound *pSound, const char *pWhy)
{
	if (m_pSound != pSound)
	{
		return;
	}
	__atomic_store_n (&m_nOpened, m_nOpened + 1, __ATOMIC_RELEASE);
	m_pSound = 0;
	if (pWhy != 0)
	{
		Refuse (pWhy);
	}
	else
	{
		m_Info.events++;
	}
}

void CUSBOutput::GetInfo (md_output_info *pOutput, md_usb_audio_info *pInfo) const
{
	CSecondOutput::GetInfo (pOutput);
	pOutput->running = m_pSound != 0;
	pOutput->queue = m_nQueueFrames;
	*pInfo = m_Info;
	if (m_pSound != 0)
	{
		m_pSound->GetInfo (pInfo);
	}
}

unsigned CUSBOutput::GetDescriptors (void *pBuffer, unsigned nSize) const
{
	memcpy (pBuffer, m_pDescriptors, nSize < m_nDescriptors ? nSize : m_nDescriptors);
	return m_nDescriptors;
}

// ---- CUSBSound: found, and set up

CUSBOutput *CUSBSound::s_pOutput = 0;

CUSBFunction *CUSBSound::Make (CUSBFunction *pParent, CString *pName)
{
	// (an AudioStreaming interface of Audio Class 1.0 or 2.0)
	return pName->Compare ("int1-2-0") == 0 || pName->Compare ("int1-2-20") == 0 ? new CUSBSound (pParent) : 0;
}

CUSBSound::CUSBSound (CUSBFunction *pFunction)
:	CUSBFunction (pFunction),
	m_bSlow (false),
	m_nClockRate (0),
	m_pData (0),
	m_pFeedback (0),
	m_pMemory (),
	m_pBuffer (),
	m_pFeedbackBuffer (0),
	m_nPackets (0),
	m_nMaxFrames (0),
	m_nFraction (0),
	m_nStep (0),
	m_nWhole (0),
	m_bRunning (false),
	m_bPending (),
	m_nPending (0),
	m_bFeedbackPending (false),
	m_nSends (0),
	m_nDoneTicks (0),
	m_nErrors (0),
	m_nErrorsInRow (0),
	m_nFeedback (0),
	m_nFeedbackBad (0),
	m_nRetryTicks (0),
	m_nStalls (0),
	m_nStallsInRow (0)
{
	memset (&m_Format, 0, sizeof m_Format);
}

CUSBSound::~CUSBSound (void)
{
	Stop ();

	// (these free the requests that are still pending: the controller has let go of the device)
	delete m_pFeedback;
	delete m_pData;

	for (unsigned i = 0; i < Transfers; i++)
	{
		delete [] m_pMemory[i];
	}
	delete [] m_pFeedbackBuffer;
}

void CUSBSound::Stop (void)
{
	m_bRunning = false;
	s_pOutput->Close (this);
}

void CUSBSound::SetGone (void)
{
	Stop ();
}

static CUSBAudioDescriptors Descriptors (CUSBDevice *pDevice)
{
	const TUSBConfigurationDescriptor *pConfig = pDevice->GetConfigurationDescriptor ();
	return CUSBAudioDescriptors ((const u8 *) pConfig, pConfig->wTotalLength, pDevice->GetSpeed () >= USBSpeedHigh,
				     pDevice->GetDeviceDescriptor ()->idVendor);
}

// Circle makes a driver for each alternate setting of an interface in turn, until one says TRUE. Each finds the best
// of them all, and only that one's says so; the first one's says what is wrong if there is none
boolean CUSBSound::Initialize (void)
{
	const unsigned nInterface = GetInterfaceNumber ();
	const unsigned nAlternate = GetInterfaceDescriptor ()->bAlternateSetting;
	const CUSBAudioDescriptors Audio = Descriptors (GetDevice ());
	const char *pWhy = Audio.FindOutput (nInterface, s_pOutput->m_nRate, &m_Format);
	if (pWhy != 0 && *pWhy == 0)
	{
		return FALSE;			// (an input)
	}
	if (pWhy == 0 && s_pOutput->m_pSound != 0)
	{
		pWhy = "another USB audio interface plays";
	}
	if (nAlternate == Audio.FirstAlternate (nInterface))
	{
		s_pOutput->Seen (this);
		if (pWhy != 0)
		{
			s_pOutput->Refuse (pWhy);
		}
	}
	return pWhy == 0 && nAlternate == m_Format.nAlternate;
}

boolean CUSBSound::Configure (void)
{
	if (s_pOutput->m_pSound != 0)
	{
		return FALSE;			// (another output of the same device)
	}

	const char *pWhy = SetUp ();
	if (m_bSlow)
	{
		pWhy = "it does not answer";
	}
	if (pWhy != 0)
	{
		s_pOutput->Refuse (pWhy);
		return FALSE;
	}

	s_pOutput->Open (this);
	m_bRunning = true;
	Process ();
	return TRUE;
}

bool CUSBSound::Request (u8 nType, u8 nRequest, u16 nValue, u16 nIndex, void *pData, u16 nLength)
{
	CUSBHostController *pHost = GetHost ();
	for (unsigned nTry = 0; nTry < 3 && !m_bSlow; nTry++)
	{
		const unsigned nFailures = pHost->GetFailures ();
		const unsigned nStartTicks = CTimer::GetClockTicks ();
		const int nResult = pHost->ControlMessage (GetEndpoint0 (), nType, nRequest, nValue, nIndex, pData, nLength);
		if (nResult >= 0)
		{
			return true;
		}
		m_bSlow = CTimer::GetClockTicks () - nStartTicks >= CLOCKHZ;
		if (pHost->GetFailures () == nFailures)
		{
			return false;			// (refused, and would be again)
		}
	}
	return false;
}

bool CUSBSound::AskEntity (u8 nRequest, u8 nControl, u8 nChannel, u8 nEntity, void *pData, u16 nLength)
{
	return Request (REQUEST_IN | REQUEST_CLASS | REQUEST_TO_INTERFACE, nRequest, nControl << 8 | nChannel,
			nEntity << 8 | m_Format.nControlInterface, pData, nLength);
}

bool CUSBSound::SetEntity (u8 nControl, u8 nChannel, u8 nEntity, void *pData, u16 nLength)
{
	return Request (REQUEST_OUT | REQUEST_CLASS | REQUEST_TO_INTERFACE, USB_AUDIO_REQ_SET_CUR,
			nControl << 8 | nChannel, nEntity << 8 | m_Format.nControlInterface, pData, nLength);
}

// (GetCur1: 1.0's request for a value. 2.0's is the same as to set it)
static const u8 GetCur1 = 0x81, GetCur2 = USB_AUDIO_REQ_SET_CUR;

// p, or from the next 64 KB on if the nSize bytes there lie across (a controller takes none that do). There are twice as many
static u8 *Within64K (u8 *p, unsigned nSize)
{
	const uintptr nNext = ((uintptr) p + 0xFFFF) & ~(uintptr) 0xFFFF;
	return (uintptr) p < nNext && (uintptr) p + nSize > nNext ? (u8 *) nNext : p;
}

const char *CUSBSound::SetUp (void)
{
	const char *pWhy = 0;
	if (m_Format.bVersion2 && (pWhy = SetClock ()) != 0)
	{
		return pWhy;
	}

	m_pData = new CUSBEndpoint (GetDevice (), (const TUSBEndpointDescriptor *) m_Format.pDataEndpoint);
	if (m_Format.pFeedbackEndpoint != 0)
	{
		m_pFeedback = new CUSBEndpoint (GetDevice (), (const TUSBEndpointDescriptor *) m_Format.pFeedbackEndpoint);
	}

	if (!Request (REQUEST_OUT | REQUEST_TO_INTERFACE, SET_INTERFACE, m_Format.nAlternate, m_Format.nInterface, 0, 0))
	{
		return "it refuses the setting for its own output";
	}
	if (!m_Format.bVersion2 && (pWhy = SetEndpointRate ()) != 0)
	{
		return pWhy;
	}
	OpenVolume ();

	const unsigned nRate = s_pOutput->m_nRate, nPacketRate = m_Format.nPacketRate;
	m_nWhole = (u64) 65536 * nPacketRate;
	m_nStep = (u64) 65536 * nRate;

	m_nMaxFrames = nRate + nRate / 4;
	m_nMaxFrames = m_nMaxFrames / nPacketRate + 1;
	if (m_nMaxFrames > m_Format.nMaxFrames)
	{
		m_nMaxFrames = m_Format.nMaxFrames;
	}
	m_nPackets = s_pOutput->m_nTransferMs * nPacketRate / 1000;
	while (m_nPackets * m_nMaxFrames > MaxFrames && m_nPackets > 1)
	{
		m_nPackets--;
	}

	const unsigned nSize = m_nPackets * m_nMaxFrames * m_Format.nChannels * m_Format.nBytes;
	for (unsigned i = 0; i < Transfers; i++)
	{
		m_pMemory[i] = new u8[2 * nSize];
		m_pBuffer[i] = Within64K (m_pMemory[i], nSize);
	}
	m_pFeedbackBuffer = new u8[DATA_CACHE_LINE_LENGTH_MAX];
	return 0;
}

// 2.0: the clock that the output runs by. A selector (internal, S/PDIF...) is left as its user has set it
const char *CUSBSound::SetClock (void)
{
	const CUSBAudioDescriptors Audio = Descriptors (GetDevice ());
	u8 nClock = Audio.TerminalClock (m_Format);
	for (unsigned i = 0; i < 4; i++)
	{
		const u8 *pSource;
		const unsigned nSources = Audio.ClockSources (m_Format, nClock, &pSource);
		if (nSources == 0)
		{
			break;
		}
		DMA_BUFFER (u8, Pin, 1);
		Pin[0] = 1;
		if (   nSources > 1
		    && (   !AskEntity (GetCur2, USB_AUDIO_CX_SELECTOR_CONTROL, 0, nClock, Pin, 1)
			|| Pin[0] < 1 || Pin[0] > nSources))
		{
			Pin[0] = 1;
			SetEntity (USB_AUDIO_CX_SELECTOR_CONTROL, 0, nClock, Pin, 1);
			Pin[0] = 1;
		}
		nClock = pSource[Pin[0] - 1];
	}
	if (nClock == 0)
	{
		return "it does not say what its output runs by";
	}

	DMA_BUFFER (u32, Rate, 1);
	Rate[0] = s_pOutput->m_nRate;
	const bool bSet = SetEntity (USB_AUDIO_CS_SAM_FREQ_CONTROL, 0, nClock, Rate, 4);

	// What it runs at now: some take a moment
	bool bSaid = false;
	for (unsigned i = 0; i < 5; i++)
	{
		bSaid = AskEntity (GetCur2, USB_AUDIO_CS_SAM_FREQ_CONTROL, 0, nClock, Rate, 4);
		if (!bSaid || Rate[0] == s_pOutput->m_nRate)
		{
			break;
		}
		CTimer::Get ()->MsDelay (20);
	}
	if (bSaid)
	{
		s_pOutput->m_Info.rate = m_nClockRate = Rate[0];
	}
	return (bSaid ? m_nClockRate == s_pOutput->m_nRate : bSet) ? 0 : "its clock does not run at sound.sample_rate";
}

// 1.0: at the endpoint. One that cannot be set has one rate, or follows what it is sent. What it says afterwards is only
// told: a list has said that it plays this rate, and some answer wrongly
const char *CUSBSound::SetEndpointRate (void)
{
	if (!m_Format.bRateControl)
	{
		return 0;
	}
	const u8 nToEndpoint = REQUEST_CLASS | REQUEST_TO_ENDPOINT;
	const u16 nControl = USB_AUDIO_CS_SAM_FREQ_CONTROL << 8, nEndpoint = m_Format.pDataEndpoint[2];
	DMA_BUFFER (u32, Rate, 1);
	Rate[0] = s_pOutput->m_nRate;		// (3 bytes of it)
	if (   !Request (REQUEST_OUT | nToEndpoint, USB_AUDIO_REQ_SET_CUR, nControl, nEndpoint, Rate, 3)
	    && !m_Format.bOneRate)
	{
		return "it does not take sound.sample_rate";
	}
	Rate[0] = 0;
	if (Request (REQUEST_IN | nToEndpoint, GetCur1, nControl, nEndpoint, Rate, 3))
	{
		m_nClockRate = Rate[0] & 0xFFFFFF;
	}
	return 0;
}

// Its mutes off, its volumes at 0 dB, or at the most they have if that is less. One that refuses is left as it is
void CUSBSound::OpenVolume (void)
{
	for (unsigned i = 0; i < m_Format.nFeatures; i++)
	{
		const u8 nUnit = m_Format.Feature[i].nUnit;
		for (unsigned nChannel = 0; nChannel <= 2; nChannel++)
		{
			if (m_Format.Feature[i].nMute >> nChannel & 1)
			{
				DMA_BUFFER (u8, Mute, 1);
				Mute[0] = 0;
				SetEntity (USB_AUDIO_FU_MUTE_CONTROL, nChannel, nUnit, Mute, 1);
			}
			if (m_Format.Feature[i].nVolume >> nChannel & 1)
			{
				// (in 1/256 dB. 2.0: how many ranges, then the first one's least, most and step)
				DMA_BUFFER (s16, Range, 4);
				if (m_Format.bVersion2
				    ? AskEntity (USB_AUDIO_REQ_RANGE, USB_AUDIO_FU_VOLUME_CONTROL, nChannel, nUnit, Range, 8)
				    : AskEntity (USB_AUDIO_REQ_GET_MAX, USB_AUDIO_FU_VOLUME_CONTROL, nChannel, nUnit, Range, 2))
				{
					const s16 nMost = Range[m_Format.bVersion2 ? 2 : 0];
					Range[0] = nMost < 0 ? nMost : 0;
					SetEntity (USB_AUDIO_FU_VOLUME_CONTROL, nChannel, nUnit, Range, 2);
				}
			}
		}
	}
}

// ---- CUSBSound: playing

unsigned CUSBSound::NextPacket (void)
{
	m_nFraction += m_nStep;
	unsigned nFrames = (unsigned) (m_nFraction / m_nWhole);
	m_nFraction -= nFrames * m_nWhole;
	if (nFrames > m_nMaxFrames)
	{
		nFrames = m_nMaxFrames;		// (more than its endpoint takes: they are not made up for)
	}
	return nFrames > 0 ? nFrames : 1;	// (Circle halts at an empty one)
}

// 24 bits to the upper ones of nBytes; silence to all channels but the first two
void CUSBSound::Pack (u8 *pTo, const int32_t *pFrames, unsigned nFrames) const
{
	const unsigned nBytes = m_Format.nBytes, nOthers = (m_Format.nChannels - 2) * nBytes;
	for (unsigned i = 0; i < nFrames; i++)
	{
		for (unsigned c = 0; c < 2; c++)
		{
			const u32 nSample = (u32) *pFrames++ << 8;
			for (unsigned b = 4 - nBytes; b < 4; b++)
			{
				*pTo++ = nSample >> (8 * b);
			}
		}
		if (nOthers > 0)
		{
			memset (pTo, 0, nOthers);
			pTo += nOthers;
		}
	}
}

bool CUSBSound::Send (void)
{
	unsigned nBuffer = 0;
	while (m_bPending[nBuffer])
	{
		if (++nBuffer == Transfers)
		{
			return false;
		}
	}

	const unsigned nPackets = m_nPackets;
	unsigned Packet[MaxPackets], nFrames = 0;
	for (unsigned i = 0; i < nPackets; i++)
	{
		Packet[i] = NextPacket ();
		nFrames += Packet[i];
	}
	const unsigned nThere = s_pOutput->Take (m_Frames, nFrames);
	memset (m_Frames + 2 * nThere, 0, (nFrames - nThere) * 2 * sizeof m_Frames[0]);
	Pack (m_pBuffer[nBuffer], m_Frames, nFrames);

	const unsigned nFrameSize = m_Format.nChannels * m_Format.nBytes;
	CUSBRequest *pRequest = new CUSBRequest (m_pData, m_pBuffer[nBuffer], nFrames * nFrameSize);
	for (unsigned i = 0; i < nPackets; i++)
	{
		pRequest->AddIsoPacket (Packet[i] * nFrameSize);
	}
	pRequest->SetCompletionRoutine (Sent, this, (void *) (uintptr) nBuffer);

	if (m_nPending == 0)
	{
		m_nDoneTicks = CTimer::GetClockTicks ();	// (Process waits for the first from now on)
	}
	m_bPending[nBuffer] = true;
	m_nPending = m_nPending + 1;
	if (!GetHost ()->SubmitAsyncRequest (pRequest))
	{
		delete pRequest;
		m_bPending[nBuffer] = false;
		m_nPending = m_nPending - 1;
		m_nErrors = m_nErrors + 1;
		m_nErrorsInRow = m_nErrorsInRow + 1;
		return false;
	}

	if (m_nSends++ % FeedbackEvery == 0)
	{
		AskFeedback ();
	}
	return true;
}

// One that failed is made again by Process: here, one after another that fails at once would hold the Pi up for good
void CUSBSound::Sent (CUSBRequest *pRequest, void *pParam, void *pContext)
{
	CUSBSound *pThis = (CUSBSound *) pParam;
	const bool bOK = pRequest->GetStatus () != 0;
	delete pRequest;

	pThis->m_bPending[(uintptr) pContext] = false;
	pThis->m_nPending = pThis->m_nPending - 1;
	pThis->m_nDoneTicks = CTimer::GetClockTicks ();
	if (!bOK)
	{
		pThis->m_nErrors = pThis->m_nErrors + 1;
		pThis->m_nErrorsInRow = pThis->m_nErrorsInRow + 1;
		return;
	}
	pThis->m_nErrorsInRow = 0;
	pThis->m_nStallsInRow = 0;
	if (pThis->m_bRunning)
	{
		pThis->Send ();
	}
}

void CUSBSound::AskFeedback (void)
{
	if (m_pFeedback == 0 || m_bFeedbackPending)
	{
		return;
	}
	const unsigned nMost = m_pFeedback->GetMaxPacketSize ();
	const unsigned nLength = nMost < 4 ? nMost : 4;
	CUSBRequest *pRequest = new CUSBRequest (m_pFeedback, m_pFeedbackBuffer, nLength);
	pRequest->AddIsoPacket (nLength);
	pRequest->SetCompletionRoutine (FeedbackCame, this, 0);
	m_bFeedbackPending = GetHost ()->SubmitAsyncRequest (pRequest);
	if (!m_bFeedbackPending)
	{
		delete pRequest;
	}
}

// How many frames it wants in a packet. The specification has 1/16384ths in 3 bytes from a slow device, 1/65536ths in 4
// from a fast one, but devices also mix these up, or count a millisecond's: so the value is doubled or halved until
// it is within an eighth of the rate, and one that never is counts as bad, and the last good one stays
void CUSBSound::FeedbackCame (CUSBRequest *pRequest, void *pParam, void *)
{
	CUSBSound *pThis = (CUSBSound *) pParam;
	const unsigned nLength = pRequest->GetStatus () ? pRequest->GetResultLength () : 0;
	delete pRequest;
	pThis->m_bFeedbackPending = false;

	const u8 *p = pThis->m_pFeedbackBuffer;
	u32 nValue = 0;
	if (nLength >= 3)
	{
		nValue = p[0] | p[1] << 8 | p[2] << 16;
		if (nLength >= 4)
		{
			nValue |= (p[3] & 0x0F) << 24;
		}
	}

	const u32 nRate = (u32) ((u64) 65536 * s_pOutput->m_nRate / pThis->m_Format.nPacketRate);
	const u32 nLeast = nRate - nRate / 8, nMost = nRate + nRate / 8;
	while (nValue != 0 && nValue < nLeast)
	{
		nValue <<= 1;
	}
	while (nValue > nMost)
	{
		nValue >>= 1;
	}
	if (nValue < nLeast)
	{
		pThis->m_nFeedbackBad = pThis->m_nFeedbackBad + 1;
		return;
	}
	pThis->m_nFeedback = nValue;
	pThis->m_nStep = (u64) nValue * pThis->m_Format.nPacketRate;
}

void CUSBSound::Process (void)
{
	if (!m_bRunning)
	{
		return;
	}
	const unsigned nDoneTicks = m_nDoneTicks;		// (before the time now: the interrupt sets it)
	const unsigned nTicks = CTimer::GetClockTicks ();

	if (m_nPending > 0 && nTicks - nDoneTicks >= StallTicks)
	{
		// the controller gives nothing back (or had no time for the last packets of both, and said nothing of it)
		m_nStalls++;
		m_nStallsInRow = m_nStallsInRow + 1;
		m_bRunning = false;
		m_pData->GetXHCIEndpoint ()->CancelAll ();
		if (m_nStallsInRow >= StallsInRow)
		{
			s_pOutput->Close (this, "it takes no sound any more");
			return;
		}
		m_nDoneTicks = CTimer::GetClockTicks ();
		m_bRunning = true;
	}
	else if (   m_nPending < Transfers
		 && (m_nErrorsInRow < ErrorsInRow || nTicks - m_nRetryTicks >= CLOCKHZ / 2))
	{
		// (at once; twice a second if it keeps failing)
		m_nRetryTicks = nTicks;
		EnterCritical ();
		while (Send ()) {}
		LeaveCritical ();
	}
}

void CUSBSound::GetInfo (md_usb_audio_info *pInfo) const
{
	pInfo->version = m_Format.bVersion2 ? 2 : 1;
	pInfo->rate = m_nClockRate;
	pInfo->channels = m_Format.nChannels;
	pInfo->bits = m_Format.nBits;
	pInfo->bytes = m_Format.nBytes;
	pInfo->sync = m_Format.Sync;
	pInfo->feedback = m_pFeedback != 0;
	pInfo->failing = m_nErrorsInRow >= ErrorsInRow;
	if (m_nFeedback != 0)
	{
		pInfo->feedback_ppm = (int) ((s64) m_nFeedback * m_Format.nPacketRate * 1000000
					     / ((s64) 65536 * s_pOutput->m_nRate) - 1000000);
	}
	pInfo->feedback_bad = m_nFeedbackBad;
	pInfo->errors = m_nErrors;
	pInfo->stalls = m_nStalls;
}

#endif
