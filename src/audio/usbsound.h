//
// usbsound.h
//
// Sound to a USB audio interface, beside the sound device (sound.also_usb,
// experimental; notes/usb-audio.md): a class-compliant one's stereo output,
// on a Pi 4 or 5.
//
//   CUSBOutput	the output: made at boot if the setting is on, and there for
//		good. Core 1 writes each chunk to its queue; while no interface
//		plays, that does nothing.
//   CUSBSound	the driver, in place of Circle's (usbaudiostreaming.cpp and
//		others): Circle makes one for an interface that is plugged in
//		(CUSBDeviceFactory::SetUserFactory), and deletes it as it goes.
//
// Nothing here waits for a device, asserts on what one says, or takes memory
// while it plays: a transfer that fails is counted and made again.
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
#ifndef _usbsound_h
#define _usbsound_h

#include <circle/string.h>
#include <circle/timer.h>
#include <circle/types.h>
#include <circle/usb/usbendpoint.h>
#include <circle/usb/usbfunction.h>
#include <circle/usb/usbrequest.h>
#include <stdint.h>
#include "luaapi.h"
#include "secondoutput.h"
#include "usbaudioformat.h"

class CUSBSound;

class CUSBOutput : public CSecondOutput
{
public:
	static const unsigned MaxTransferMs = 3;

	// Chunks of nWriteFrames. nTransferMs (1 to MaxTransferMs): what a transfer holds; two wait at the controller
	CUSBOutput (unsigned nSampleRate, unsigned nWriteFrames, unsigned nTransferMs);
	~CUSBOutput (void);

	// Core 1: a chunk; at once back if no interface plays
	void Write (const float *pStereo, unsigned nFrames, bool bSwapped);

	// Core 0, in a task. Start: before USB's. Process: the main loop's, each pass
	void Start (void);
	void Process (void);
	void GetInfo (md_output_info *pOutput, md_usb_audio_info *pInfo) const;
	// The last interface seen, for a report: its device descriptor, then the whole configuration's. Returns
	// their length, though it be more than nSize
	unsigned GetDescriptors (void *pBuffer, unsigned nSize) const;

private:
	friend class CUSBSound;

	// The driver's, core 0 in a task: an interface was seen; it cannot be used, and why (a constant); it plays;
	// it plays no more
	void Seen (CUSBFunction *pFunction);
	void Refuse (const char *pWhy);
	void Open (CUSBSound *pSound);
	void Close (CUSBSound *pSound, const char *pWhy = 0);
	// ... in its interrupt: up to nFrames from the queue, returns how many there were
	unsigned Take (int32_t *pFrames, unsigned nFrames);

	unsigned GetFrames (unsigned *pTicks) override;
	bool Queue (const int32_t *pFrames, unsigned nFrames) override;

private:
	const unsigned m_nRate;
	const unsigned m_nWriteFrames;
	const unsigned m_nTransferMs;

	// SHARED: core 0 counts each open and close (odd: one plays), core 1 begins anew when it has moved; guard: flag m_nOpened
	unsigned m_nOpened;
	unsigned m_nOpenedSeen;			// core 1's

	// The queue: a power of 2 of frames. Both counts only go up
	// SHARED: core 1 fills up to m_nIn, core 0's interrupt empties up to m_nOut; guard: flag m_nIn + flag m_nOut
	int32_t *m_pQueue;
	unsigned m_nQueueFrames;
	unsigned m_nIn;
	unsigned m_nOut;
	// SHARED: the interrupt writes, core 1 reads again if the count (odd meanwhile) has moved; guard: flag m_nTaken
	unsigned m_nTaken;
	unsigned m_nTakenTicks;

	// core 0's, in a task
	CUSBSound *m_pSound;
	md_usb_audio_info m_Info;		// what the driver says once
	u8 *m_pDescriptors;
	unsigned m_nDescriptors;
};

class CUSBSound : public CUSBFunction
{
public:
	CUSBSound (CUSBFunction *pFunction);
	~CUSBSound (void);

	// CUSBDeviceFactory's: a driver for an AudioStreaming interface, 0 for all else
	static CUSBFunction *Make (CUSBFunction *pParent, CString *pName);

	boolean Initialize (void) override;	// FALSE: not this alternate setting, or none of its
	boolean Configure (void) override;
	void SetGone (void) override;

	// The main loop's, each pass: transfers that failed made again
	void Process (void);
	void GetInfo (md_usb_audio_info *pInfo) const;

private:
	// A control request, made again if a transfer went wrong. false: refused, or it does not answer (m_bSlow)
	bool Request (u8 nType, u8 nRequest, u16 nValue, u16 nIndex, void *pData, u16 nLength);
	bool AskEntity (u8 nRequest, u8 nControl, u8 nChannel, u8 nEntity, void *pData, u16 nLength);
	bool SetEntity (u8 nControl, u8 nChannel, u8 nEntity, void *pData, u16 nLength);
	const char *SetUp (void);		// 0, or why it cannot be used
	const char *SetClock (void);
	const char *SetEndpointRate (void);
	void OpenVolume (void);

	// Playing (an interrupt's, or a task's with interrupts off)
	bool Send (void);
	unsigned NextPacket (void);
	void Pack (u8 *pTo, const int32_t *pFrames, unsigned nFrames) const;
	void AskFeedback (void);
	static void Sent (CUSBRequest *pRequest, void *pParam, void *pContext);
	static void FeedbackCame (CUSBRequest *pRequest, void *pParam, void *pContext);
	void Stop (void);

private:
	friend class CUSBOutput;
	static CUSBOutput *s_pOutput;		// (its Start sets it)

	TUSBAudioFormat m_Format;
	bool m_bSlow;				// it let a request time out: it is asked no more
	unsigned m_nClockRate;			// what it says it runs at, 0: it does not say

	CUSBEndpoint *m_pData;
	CUSBEndpoint *m_pFeedback;

	static const unsigned Transfers = 2;	// at once (as many as Circle's endpoint has places)
	static const unsigned FeedbackEvery = 4;	// transfers
	static const unsigned ErrorsInRow = 10;	// ... that failed: it is failing, and tried less often
	static const unsigned StallTicks = CLOCKHZ / 20;	// a transfer that takes so long never ends
	static const unsigned StallsInRow = 10;	// ... with none that did between: given up
	static const unsigned MaxPackets = CUSBOutput::MaxTransferMs * 8;	// in one
	static const unsigned MaxFrames = 768;	// ... 3 ms at 192 kHz, and an eighth more
	u8 *m_pMemory[Transfers];		// as taken
	u8 *m_pBuffer[Transfers];		// ... from where the transfer's bytes do not lie across 64 KB
	u8 *m_pFeedbackBuffer;
	int32_t m_Frames[2 * MaxFrames];	// a transfer's, from the queue
	unsigned m_nPackets;			// a transfer's
	unsigned m_nMaxFrames;			// a packet's

	// How many frames a packet gets: m_nFraction goes up by m_nStep a packet, and each m_nWhole is a frame.
	// m_nWhole is 65536 a frame times the packets a second, so both the rate itself and what feedback says
	// (65536ths of a frame a packet) are whole numbers of it, and nothing is lost in an hour
	u64 m_nFraction;
	u64 m_nStep;
	u64 m_nWhole;

	// SHARED: core 0 in a task, and its USB interrupt; guard: irq off + atomic
	volatile bool m_bRunning;
	bool m_bPending[Transfers];
	volatile unsigned m_nPending;
	bool m_bFeedbackPending;
	unsigned m_nSends;
	volatile unsigned m_nDoneTicks;		// the last transfer's end, or the start of one with none before it
	volatile unsigned m_nErrors;		// transfers that failed
	volatile unsigned m_nErrorsInRow;
	volatile unsigned m_nFeedback;		// the last good one, 65536ths of a frame a packet; 0: none yet
	volatile unsigned m_nFeedbackBad;

	// a task's
	unsigned m_nRetryTicks;
	unsigned m_nStalls;			// nothing came back for a time, and all was taken back
	volatile unsigned m_nStallsInRow;	// SHARED: a task counts, the interrupt clears; guard: atomic
};

#endif
