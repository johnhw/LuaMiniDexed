// dmasound-test.cpp: Circle's sound DMA (CDMASoundBuffers: PWM and I2S;
// CDMAChannel: HDMI) against a simulated DMA channel going round its ring
// (dmasound-test.sh)
#include <circle/sound/soundbasedevice.h>
#include <circle/sound/dmasoundbuffers.h>
#include <circle/dmachannel.h>
#include <stdio.h>
#include <vector>

static const unsigned Chunk = 384;
static int s_nFailed = 0;

static void Check (bool bOK, const char *pWhat)
{
	printf ("%s: %s\n", bOK ? "ok" : "FAILED", pWhat);
	if (!bOK) s_nFailed++;
}

// The DMA: one channel, its registers, the control block that plays
static u32 s_CS, s_CONBLK, s_INT, s_NEXT;
static int s_nLateReads;		// CONBLK_AD still the old one's so many reads
static u32 s_nOldCONBLK;

u32 read32 (uintptr nReg)
{
	switch (nReg & 0xFFF)
	{
	case 0x500: return s_CS;
	case 0x504: return s_nLateReads > 0 ? (s_nLateReads--, s_nOldCONBLK) : s_CONBLK;
	case 0xFE0: return s_INT;
	}
	return 0;
}

void write32 (uintptr nReg, u32 nValue)
{
	switch (nReg & 0xFFF)
	{
	case 0x500: s_CS = nValue & ~(CS_RESET | CS_INT); break;
	case 0x504: s_CONBLK = nValue; break;
	case 0xFE0: s_INT &= ~nValue; break;
	}
}

// (a bus address: the number of the pointer it stands for, from 1)
static std::vector<uintptr> s_Addresses;
u32 BusAddress (uintptr nAddress)
{
	for (unsigned i = 0; i < s_Addresses.size (); i++) if (s_Addresses[i] == nAddress) return i + 1;
	s_Addresses.push_back (nAddress);
	return s_Addresses.size ();
}
static TDMAControlBlock *Playing (void)	{ return (TDMAControlBlock *) s_Addresses.at (s_CONBLK - 1); }
static u32 *Buffer (void)		{ return (u32 *) s_Addresses.at (Playing ()->nSourceAddress - 1); }

static CInterruptSystem s_Interrupts;

// The end of the chunk that plays; its interrupt taken unless masked
static void ChunkEnd (bool bMasked, int nLateReads = 0)
{
	s_nOldCONBLK = s_CONBLK;
	s_CONBLK = Playing ()->nNextControlBlockAddress;
	s_nLateReads = nLateReads;
	s_CS |= CS_INT;
	s_INT |= 1 << 5;
	if (!bMasked) (*s_Interrupts.pHandler) (s_Interrupts.pParam);
}

// A device: its samples a count, so that each chunk is known; and whether a
// chunk was ever put into the buffer that plays
class CDevice1 : public CSoundBaseDevice
{
public:
	CDevice1 (TSoundFormat Format, u32 nRange, unsigned nRate, bool bChannel)
	:	CSoundBaseDevice (Format, nRange, nRate),
		m_Buffers (TRUE, 0x203004, DREQSourcePCMTX, Chunk, &s_Interrupts)
	{
		AllocateQueueFrames (Chunk);
		SetWriteFormat (SoundFormatSigned24_32, 2);
		if (bChannel)
		{
			m_pChannel = new CDMAChannel (DMA_CHANNEL_LITE, &s_Interrupts);
			memset (m_Buffer, 0, sizeof m_Buffer);
			const void *Buffers[2] = {m_Buffer[0], m_Buffer[1]};
			m_pChannel->SetupCyclicIOWrite (0x808020, Buffers, 2, sizeof m_Buffer[0], DREQSourceHDMI);
			m_pChannel->SetCompletionRoutine (Completed, this);
			m_pChannel->Start ();
		}
		else m_Buffers.Start (Taken, this);
	}
	~CDevice1 (void) { delete m_pChannel; }

	int GetRangeMin (void) const override	{ return CSoundBaseDevice::GetRangeMin (); }
	boolean Start (void) override		{ return TRUE; }
	void Cancel (void) override		{}
	boolean IsActive (void) const override	{ return TRUE; }

	void Fill (void)
	{
		s32 Frames[Chunk];
		for (unsigned i = 0; i < Chunk; i++) Frames[i] = 0x100000 + (m_nWritten + i) % 1000 * 16;
		m_nWritten += Write (Frames, sizeof Frames) / 4;
	}
	unsigned Take (u32 *p, unsigned n)
	{
		if (p == Buffer ()) m_nIntoPlaying++;
		m_nTaken++;
		return GetChunk (p, n);
	}
	static unsigned Taken (boolean bOK, u32 *p, unsigned n, void *pThis) { return ((CDevice1 *) pThis)->Take (p, n); }
	static void Completed (unsigned, unsigned nBuffer, boolean, void *pThis)
	{ ((CDevice1 *) pThis)->Take (((CDevice1 *) pThis)->m_Buffer[nBuffer], Chunk); }

	using CSoundBaseDevice::GetChunk;

	CDMASoundBuffers m_Buffers;
	CDMAChannel *m_pChannel = 0;
	static u32 m_Buffer[2][Chunk];
	unsigned m_nWritten = 0, m_nIntoPlaying = 0, m_nTaken = 0;
};
u32 CDevice1::m_Buffer[2][Chunk];

static void Reset (void) { s_CS = s_CONBLK = s_INT = 0; s_nLateReads = 0; }

static void Step (const char *pName, TSoundFormat Format, bool bChannel)
{
	char What[100];
	Reset ();
	CDevice1 *p = new CDevice1 (Format, 4000, 48000, bChannel);
	p->Fill ();
	unsigned nStart = p->GetUnderruns ();	// (the start's: nothing queued yet)
	for (unsigned i = 0; i < 20; i++) { p->Fill (); ChunkEnd (false, i % 3); }
	snprintf (What, sizeof What, "%s: in step, the control block read late or not", pName);
	Check (p->m_nIntoPlaying == 0 && p->GetUnderruns () == nStart, What);

	for (unsigned nMissed = 1; nMissed <= 4; nMissed++)
	{
		p->m_nIntoPlaying = 0;
		unsigned nUnderruns = p->GetUnderruns ();
		for (unsigned i = 0; i < nMissed; i++) ChunkEnd (true);
		for (unsigned i = 0; i < 20; i++) { p->Fill (); ChunkEnd (false); }
		snprintf (What, sizeof What, "%s: %u chunk ends missed: in step again", pName, nMissed);
		Check (p->m_nIntoPlaying == 0, What);
		if (nMissed & 1)
		{
			snprintf (What, sizeof What, "%s: %u missed: counted", pName, nMissed);
			Check (p->GetUnderruns () > nUnderruns, What);
		}
	}
	// (left as it is: a DMA that runs is not to be deleted)
}

static bool All (const u32 *p, u32 n)
{
	for (unsigned i = 0; i < Chunk; i++) if (p[i] != n) return false;
	return true;
}

// Both buffers of the ring
static bool Ring (bool (*pSilent) (const u32 *))
{
	bool b = pSilent (Buffer ());
	u32 n = s_CONBLK;
	s_CONBLK = Playing ()->nNextControlBlockAddress;
	b = pSilent (Buffer ()) && b;
	s_CONBLK = n;
	return b;
}

static bool Zero (const u32 *p) { return All (p, 0); }
static bool Middle (const u32 *p) { return All (p, 3999 / 2); }
static u32 s_Empty[Chunk];		// HDMI's words for an empty queue
static bool Empty (const u32 *p) { return memcmp (p, s_Empty, sizeof s_Empty) == 0; }

static CDevice1 *Play (TSoundFormat Format, bool bChannel, bool (*pSilent) (const u32 *), const char *pName)
{
	char What[100];
	Reset ();
	if (Format == SoundFormatIEC958) (new CDevice1 (Format, 0, 48000, bChannel))->GetChunk (s_Empty, Chunk);
	Reset ();
	CDevice1 *p = new CDevice1 (Format, 4000, 48000, bChannel);
	for (unsigned i = 0; i < 6; i++) { p->Fill (); ChunkEnd (false); }
	bool bLoud = !pSilent (Buffer ());
	p->SilenceBuffers ();
	snprintf (What, sizeof What, "%s: core 0 hangs: both buffers silent", pName);
	Check (bLoud && Ring (pSilent), What);
	for (unsigned i = 0; i < 6; i++) { p->Fill (); ChunkEnd (false); }
	snprintf (What, sizeof What, "%s: and it plays on when core 0 does", pName);
	Check (!pSilent (Buffer ()), What);
	return p;
}

int main (void)
{
	Step ("i2s", SoundFormatSigned24_32, false);
	Step ("pwm", SoundFormatUnsigned32, false);
	Step ("hdmi", SoundFormatIEC958, true);

	for (unsigned nRate : {8000u, 47999u, 64000u}) { CDevice1 *p = new CDevice1 (SoundFormatIEC958, 0, nRate, false); (void) p; }
	Check (true, "hdmi: a rate with no code of its own is no halt");

	// (the ring that plays is the device's made last; SilenceAll silences
	// all, for good: the last of the three)
	Play (SoundFormatSigned24_32, false, Zero, "i2s");
	Play (SoundFormatUnsigned32, false, Middle, "pwm");
	CDevice1 *p = Play (SoundFormatIEC958, true, Empty, "hdmi");
	CSoundBaseDevice::SilenceAll ();
	Check (Ring (Empty), "a halt: both buffers silent");
	p->Fill ();
	ChunkEnd (false);
	Check (Ring (Empty), "a halt: and what is queued is not played");

	printf (s_nFailed ? "dmasound: %d FAILED\n" : "dmasound: all passed\n", s_nFailed);
	return s_nFailed ? 1 : 0;
}
