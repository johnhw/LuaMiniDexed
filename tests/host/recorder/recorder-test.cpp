// Host test of recording (notes/recording.md): CRecorder (src/audio/
// recorder.cpp), CWavSave (src/audio/wavsave.cpp) and CRunWriter
// (src/support/runwriter.h). A counter is recorded as the signal, so the
// order can be checked across the loop's wrap; the WAV headers are read
// back by a strict parser of our own; the writer's runs are checked on an
// array standing in for the card.
//
// Usage: recorder-test [OUTDIR]   (OUTDIR: a 16-bit file left there for
//   recorder-test.sh to read with Python's wave)

#include "recorder.h"
#include "eventlog.h"
#include "wavsave.h"
#include "runwriter.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <vector>
#include <string>

static int s_nFailed = 0;
static int s_nChecks = 0;

static void Check (bool bOK, const char *pWhat)
{
	s_nChecks++;
	if (!bOK)
	{
		printf ("FAILED: %s\n", pWhat);
		s_nFailed++;
	}
}

// ---------------------------------------------------------------------------
// The recorder

// Frames of a counter: frame n's channel c is n * 10 + c (exact in float
// to 16M)
static void Counter (float *p, unsigned nChannels, unsigned nFrames, unsigned nFirst)
{
	for (unsigned f = 0; f < nFrames; f++)
		for (unsigned c = 0; c < nChannels; c++)
			p[f * nChannels + c] = (float) ((nFirst + f) * 10 + c);
}

// What the recorder holds, in order
static std::vector<float> Held (const CRecorder &R)
{
	std::vector<float> v;
	for (unsigned i = 0; i < 2; i++)
	{
		const float *p;
		size_t n;
		if (R.GetPiece (i, &p, &n))
			v.insert (v.end (), p, p + n * R.GetChannels ());
	}
	return v;
}

static bool IsCounter (const std::vector<float> &v, unsigned nChannels, unsigned nFirst, unsigned nFrames)
{
	if (v.size () != (size_t) nFrames * nChannels) return false;
	for (unsigned f = 0; f < nFrames; f++)
		for (unsigned c = 0; c < nChannels; c++)
			if (v[f * nChannels + c] != (float) ((nFirst + f) * 10 + c)) return false;
	return true;
}

// Records nTotal frames of the counter in chunks of nChunk
static void Feed (CRecorder &R, unsigned nChannels, unsigned nTotal, unsigned nChunk, bool bSwapped = false)
{
	std::vector<float> Chunk (nChunk * nChannels);
	for (unsigned nDone = 0; nDone < nTotal; nDone += nChunk)
	{
		unsigned n = nTotal - nDone < nChunk ? nTotal - nDone : nChunk;
		Counter (Chunk.data (), nChannels, n, nDone);
		R.Write (Chunk.data (), nChannels, n, bSwapped);
	}
}

static void TestOnce (void)
{
	std::vector<float> Buffer (1000 * 2);
	CRecorder R;
	Check (!R.Start (), "once: no buffer, no start");
	R.SetBuffer (Buffer.data (), 1000, 2);
	Check (R.Configure (false, 0), "once: configured");
	Check (R.GetLimit () == 1000, "once: the limit is the capacity");
	Check (R.GetState () == CRecorder::StateIdle, "once: idle");

	Feed (R, 2, 100, 64);
	Check (R.GetFrames () == 0, "once: nothing recorded before the start");

	Check (R.Start (), "once: started");
	Feed (R, 2, 640, 64);
	Check (R.GetState () == CRecorder::StateRecording, "once: recording");
	Check (R.GetFrames () == 640, "once: 640 frames");
	R.Stop ();
	Check (R.GetState () == CRecorder::StateStopped, "once: stopped");
	Check (IsCounter (Held (R), 2, 0, 640), "once: what was played, in order");

	// on to the end: full, the last chunk cut
	R.Start ();
	Feed (R, 2, 1100, 48);
	Check (R.GetState () == CRecorder::StateFull, "once: full");
	Check (R.GetFrames () == 1000 && R.GetTotalFrames () == 1000, "once: 1000 frames, no more");
	R.Stop ();
	Check (R.GetState () == CRecorder::StateFull, "once: still full after the stop");
	Check (IsCounter (Held (R), 2, 0, 1000), "once: the first 1000 frames");

	// a limit under the capacity
	R.Configure (false, 300);
	R.Start ();
	Feed (R, 2, 500, 64);
	R.Stop ();
	Check (R.GetFrames () == 300 && IsCounter (Held (R), 2, 0, 300), "once: a limit of 300");

	// writes after the stop are not taken; the stop is acknowledged
	R.Start ();
	Feed (R, 2, 64, 64);
	R.Stop ();
	Feed (R, 2, 64, 64);
	Check (R.GetFrames () == 64, "once: nothing after the stop");

	// a chunk of another channel count is not recorded
	R.Start ();
	Feed (R, 1, 64, 64);
	R.Stop ();
	Check (R.GetFrames () == 0, "once: a mono chunk is not recorded in stereo");

	R.Clear ();
	Check (R.GetState () == CRecorder::StateIdle && R.GetFrames () == 0, "once: cleared");
	const float *p;
	size_t n;
	Check (!R.GetPiece (0, &p, &n), "once: nothing held after a clear");
}

// The audio core on another core: while a stop waits (it asks the clock),
// its next chunk comes
static CRecorder *s_pWaiting = 0;
static unsigned s_nWaits = 0;
static unsigned AudioCoreClock (void)
{
	static unsigned nMicros = 0;
	if (s_pWaiting != 0 && ++s_nWaits == 3)
	{
		float Chunk[2] = { 0, 0 };
		s_pWaiting->Write (Chunk, 2, 1, false);
	}
	return nMicros += 10;
}

static void TestWait (void)
{
	std::vector<float> Buffer (100 * 2);
	CRecorder R (AudioCoreClock);
	R.SetBuffer (Buffer.data (), 100, 2);
	R.Configure (false, 0);
	s_pWaiting = &R;
	s_nWaits = 0;
	R.Start ();
	Check (s_nWaits == 0, "wait: a start from idle waits for nothing");
	Feed (R, 2, 50, 10);
	R.Start ();
	Check (s_nWaits >= 3 && s_nWaits < 10, "wait: a start while recording waits for the audio core");
	Check (R.GetState () == CRecorder::StateRecording && R.GetFrames () == 0, "wait: then from empty");
	s_nWaits = 10;			// (the audio core has stopped: given up)
	R.Stop ();
	Check (s_nWaits >= 10 + CRecorder::StopWaitMicros / 10 && R.GetState () == CRecorder::StateStopped,
	       "wait: an audio core that has stopped is not waited for long");
	s_pWaiting = 0;
}

static void TestSwap (void)
{
	std::vector<float> Buffer (100 * 2);
	CRecorder R;
	R.SetBuffer (Buffer.data (), 100, 2);
	R.Configure (false, 0);
	R.Start ();
	float Chunk[8] = { 1, 0, 11, 10, 21, 20, 31, 30 };	// swapped: right first
	R.Write (Chunk, 2, 4, true);
	R.Stop ();
	std::vector<float> v = Held (R);
	Check (v.size () == 8 && v[0] == 0 && v[1] == 1 && v[6] == 30 && v[7] == 31,
	       "swap: left and right put back");
	R.Start ();
	R.Write (Chunk, 2, 4, false);
	R.Stop ();
	v = Held (R);
	Check (v[0] == 1 && v[1] == 0, "swap: not swapped, as it came");
}

static void TestLoop (void)
{
	std::vector<float> Buffer (1000 * 2);
	CRecorder R;
	R.SetBuffer (Buffer.data (), 1000, 2);
	R.Configure (true, 0);

	// less than the length: one piece
	R.Start ();
	Feed (R, 2, 700, 64);
	R.Stop ();
	Check (R.GetState () == CRecorder::StateStopped, "loop: stopped");
	Check (IsCounter (Held (R), 2, 0, 700), "loop: 700 frames, one piece");

	// wrapped, chunks that cross the end: the last 1000 frames in order
	R.Start ();
	Feed (R, 2, 2500, 64);
	Check (R.GetState () == CRecorder::StateRecording, "loop: still recording after a wrap");
	R.Stop ();
	Check (R.GetFrames () == 1000 && R.GetTotalFrames () == 2500, "loop: 1000 held of 2500");
	Check (IsCounter (Held (R), 2, 1500, 1000), "loop: the last 1000, across the wrap");

	// a whole number of lengths: one piece again
	R.Start ();
	Feed (R, 2, 2000, 100);
	R.Stop ();
	const float *p;
	size_t n;
	Check (!R.GetPiece (1, &p, &n), "loop: at a whole length, no second piece");
	Check (IsCounter (Held (R), 2, 1000, 1000), "loop: the last 1000 at a whole length");

	// a length under the capacity, odd chunks
	R.Configure (true, 333);
	R.Start ();
	Feed (R, 2, 1234, 37);
	R.Stop ();
	Check (IsCounter (Held (R), 2, 1234 - 333, 333), "loop: a length of 333, chunks of 37");

	// a chunk longer than the length
	R.Configure (true, 50);
	R.Start ();
	Feed (R, 2, 230, 128);
	R.Stop ();
	Check (IsCounter (Held (R), 2, 180, 50), "loop: a chunk longer than the length");
}

static void TestChannels (void)
{
	for (unsigned nChannels : { 1u, 8u })
	{
		std::vector<float> Buffer (500 * nChannels);
		CRecorder R;
		R.SetBuffer (Buffer.data (), 500, nChannels);
		R.Configure (true, 0);
		R.Start ();
		Feed (R, nChannels, 1300, 64);
		R.Stop ();
		char What[64];
		snprintf (What, sizeof What, "channels: %u, looped", nChannels);
		Check (IsCounter (Held (R), nChannels, 800, 500), What);
	}
}

static void TestPeaks (void)
{
	std::vector<float> Buffer (100 * 2);
	CRecorder R;
	R.SetBuffer (Buffer.data (), 100, 2);
	R.Configure (false, 0);
	R.Start ();
	float Chunk[8] = { 0.5f, -0.25f, 1.5f, -2.0f, 0.1f, 1.0f, -1.0f, 0.0f };
	R.Write (Chunk, 2, 4, false);
	R.Stop ();
	Check (R.GetClips () == 2, "peaks: 2 samples over full scale");
	Check (R.GetPeak () == 2.0f, "peaks: the peak");
	R.Start ();
	Check (R.GetClips () == 0 && R.GetPeak () == 0.0f, "peaks: cleared by a start");
}

// ---------------------------------------------------------------------------
// The WAV file

struct TWav
{
	bool bOK = false;
	std::string Why;
	unsigned nFormat = 0, nSubFormat = 0, nChannels = 0, nRate = 0, nBits = 0, nBlockAlign = 0;
	uint32_t nFact = 0;
	bool bFact = false;
	size_t nDataAt = 0, nDataBytes = 0;
	bool bBext = false;
	uint64_t nTimeReference = 0;
	std::string Description, Originator;
};

static const size_t H = CWavSave::HeaderBytes;		// the data's place

static uint32_t Get32 (const uint8_t *p) { return p[0] | p[1] << 8 | p[2] << 16 | (uint32_t) p[3] << 24; }
static unsigned Get16 (const uint8_t *p) { return p[0] | p[1] << 8; }

// Strict: every chunk's size inside the file, RIFF's size the file's,
// fmt before data, sizes as the format needs, the block alignment and the
// byte rate consistent
static TWav Parse (const std::vector<uint8_t> &File)
{
	TWav w;
	const uint8_t *p = File.data ();
	size_t n = File.size ();
	if (n < 12 || memcmp (p, "RIFF", 4) != 0 || memcmp (p + 8, "WAVE", 4) != 0)
		{ w.Why = "no RIFF WAVE"; return w; }
	if (Get32 (p + 4) != n - 8) { w.Why = "RIFF size"; return w; }
	size_t at = 12;
	bool bFmt = false;
	while (at + 8 <= n)
	{
		uint32_t nSize = Get32 (p + at + 4);
		if (at + 8 + nSize > n) { w.Why = "a chunk past the end"; return w; }
		const uint8_t *c = p + at + 8;
		if (memcmp (p + at, "fmt ", 4) == 0)
		{
			if (nSize != 16 && nSize != 18 && nSize != 40) { w.Why = "fmt size"; return w; }
			w.nFormat = Get16 (c);
			w.nChannels = Get16 (c + 2);
			w.nRate = Get32 (c + 4);
			uint32_t nByteRate = Get32 (c + 8);
			w.nBlockAlign = Get16 (c + 12);
			w.nBits = Get16 (c + 14);
			if (w.nBlockAlign != w.nChannels * w.nBits / 8) { w.Why = "block align"; return w; }
			if (nByteRate != w.nRate * w.nBlockAlign) { w.Why = "byte rate"; return w; }
			if (w.nFormat == 0xFFFE)
			{
				if (nSize != 40 || Get16 (c + 16) != 22) { w.Why = "extensible size"; return w; }
				w.nSubFormat = Get16 (c + 24);
				static const uint8_t Tail[14] = { 0, 0, 0, 0, 0x10, 0, 0x80, 0, 0, 0xAA, 0, 0x38, 0x9B, 0x71 };
				if (memcmp (c + 26, Tail, 14) != 0) { w.Why = "subformat GUID"; return w; }
			}
			else if (w.nFormat == 3 && (nSize != 18 || Get16 (c + 16) != 0)) { w.Why = "float fmt"; return w; }
			bFmt = true;
		}
		else if (memcmp (p + at, "bext", 4) == 0)
		{
			if (nSize < 602) { w.Why = "bext size"; return w; }
			if (Get16 (c + 346) != 1) { w.Why = "bext version"; return w; }
			w.bBext = true;
			w.Description.assign ((const char *) c, strnlen ((const char *) c, 256));
			w.Originator.assign ((const char *) c + 256, strnlen ((const char *) c + 256, 32));
			w.nTimeReference = Get32 (c + 338) | (uint64_t) Get32 (c + 342) << 32;
		}
		else if (memcmp (p + at, "fact", 4) == 0)
		{
			if (nSize != 4) { w.Why = "fact size"; return w; }
			w.bFact = true;
			w.nFact = Get32 (c);
		}
		else if (memcmp (p + at, "data", 4) == 0)
		{
			if (!bFmt) { w.Why = "data before fmt"; return w; }
			w.nDataAt = at + 8;
			w.nDataBytes = nSize;
			if (nSize % w.nBlockAlign != 0) { w.Why = "data not whole frames"; return w; }
		}
		at += 8 + nSize + (nSize & 1);
	}
	if (at != n) { w.Why = "trailing bytes"; return w; }
	if (w.nDataAt == 0) { w.Why = "no data"; return w; }
	unsigned nFormat = w.nFormat == 0xFFFE ? w.nSubFormat : w.nFormat;
	if (nFormat == 3 && (!w.bFact || w.nFact != w.nDataBytes / w.nBlockAlign))
		{ w.Why = "float without a right fact"; return w; }
	w.bOK = true;
	return w;
}

// A sink that keeps what it is given, checking that each write is whole
// sectors
class CMemorySink : public CRecordSink
{
public:
	std::vector<uint8_t> Bytes;
	bool bWhole = true;
	unsigned nWrites = 0;
	int nFailAt = -1;			// fail the nth write
	bool Write (const void *pData, size_t nBytes)
	{
		if (nFailAt >= 0 && (int) nWrites == nFailAt) return false;
		nWrites++;
		if (nBytes % 512 != 0) bWhole = false;
		Bytes.insert (Bytes.end (), (const uint8_t *) pData, (const uint8_t *) pData + nBytes);
		return true;
	}
};

// Saves the pieces; the file (cut to its size) and the save's clips
static std::vector<uint8_t> Save (const float *p0, size_t n0, const float *p1, size_t n1, unsigned nChannels,
				  CWavSave::TFormat Format, size_t nStaging, unsigned *pClips = 0,
				  CMemorySink *pSink = 0)
{
	std::vector<uint8_t> Staging (nStaging);
	CWavSave S;
	CMemorySink Own;
	CMemorySink &Sink = pSink ? *pSink : Own;
	if (!S.Begin (p0, n0, p1, n1, nChannels, 48000, Format, Staging.data (), nStaging))
		return std::vector<uint8_t> ();
	int r;
	unsigned nSteps = 0;
	while ((r = S.Step (&Sink)) == 1) nSteps++;
	if (r != 0) return std::vector<uint8_t> ();
	Check (Sink.bWhole, "save: every write whole sectors");
	Check (Sink.Bytes.size () == S.GetWriteBytes () && S.GetWriteBytes () % 512 == 0,
	       "save: written to a whole sector");
	Check (S.GetBytesDone () == S.GetWriteBytes (), "save: all done");
	if (pClips) *pClips = S.GetClips ();
	std::vector<uint8_t> File (Sink.Bytes.begin (), Sink.Bytes.begin () + S.GetFileBytes ());
	return File;
}

// The recorder's clock (every Write's frames) and a bext chunk's time
// reference from it: what is held's first frame
static void TestBroadcast (void)
{
	std::vector<float> Buffer (1000 * 2), Chunk (64 * 2, 0.0f);
	CRecorder R;
	R.SetBuffer (Buffer.data (), 1000, 2);
	R.Configure (false, 0);
	for (int i = 0; i < 5; i++) R.Write (Chunk.data (), 2, 60, false);	// idle: 300 frames
	Check (R.GetClock () == 300, "clock: counts when not recording");
	R.Start ();
	Feed (R, 2, 500, 64);
	R.Stop ();
	Check (R.GetHeldStart () == 300, "clock: once, the first frame at 300");

	R.Configure (true, 1000);
	for (int i = 0; i < 2; i++) R.Write (Chunk.data (), 2, 50, false);	// 800 + 100
	R.Start ();
	Feed (R, 2, 2500, 64);
	R.Stop ();
	Check (R.GetClock () == 3400, "clock: 3400 frames");
	Check (R.GetHeldStart () == 900 + 1500, "clock: loop, the last 1000's first frame");

	const float *p0 = 0, *p1 = 0;
	size_t n0 = 0, n1 = 0;
	R.GetPiece (0, &p0, &n0);
	R.GetPiece (1, &p1, &n1);
	CWavSave::TBroadcast B;
	memset (&B, 0, sizeof B);
	strcpy (B.Description, "MiniDexed recording, mix");
	strcpy (B.Originator, "MiniDexed");
	B.nTimeReference = R.GetHeldStart () + ((uint64_t) 1 << 32);	// (the high word too)
	std::vector<uint8_t> Staging (H);
	CWavSave S;
	CMemorySink Sink;
	Check (S.Begin (p0, n0, p1, n1, 2, 48000, CWavSave::FormatFloat32, Staging.data (), H, &B), "bext: begun");
	while (S.Step (&Sink) == 1) {}
	std::vector<uint8_t> File (Sink.Bytes.begin (), Sink.Bytes.begin () + S.GetFileBytes ());
	TWav w = Parse (File);
	Check (w.bOK, w.bOK ? "bext: a valid file" : w.Why.c_str ());
	Check (w.bBext && w.nTimeReference == 2400 + ((uint64_t) 1 << 32), "bext: the time reference");
	Check (w.Description == "MiniDexed recording, mix" && w.Originator == "MiniDexed", "bext: the texts");
	Check (w.nDataAt == H && w.nDataBytes == 1000 * 2 * 4, "bext: the data after it");
	std::vector<float> Got (2000);
	memcpy (Got.data (), File.data () + H, Got.size () * 4);
	Check (IsCounter (Got, 2, 1500, 1000), "bext: the samples unchanged");
	Check (!S.Begin (p0, n0, p1, n1, 2, 48000, CWavSave::FormatFloat32, Staging.data (), 512),
	       "a staging buffer smaller than the header refused");
}

static void TestWavFloat (void)
{
	for (unsigned nChannels : { 1u, 2u, 8u })
	{
		std::vector<float> A (777 * nChannels), B (333 * nChannels);
		Counter (A.data (), nChannels, 777, 0);
		Counter (B.data (), nChannels, 333, 777);
		for (size_t nStaging : { (size_t) H, (size_t) 4096, (size_t) 1 << 20 })
		{
			std::vector<uint8_t> File = Save (A.data (), 777, B.data (), 333, nChannels,
							  CWavSave::FormatFloat32, nStaging);
			char What[96];
			TWav w = Parse (File);
			snprintf (What, sizeof What, "float %u ch, staging %zu: parses (%s)", nChannels, nStaging, w.Why.c_str ());
			Check (w.bOK, What);
			snprintf (What, sizeof What, "float %u ch, staging %zu: the format", nChannels, nStaging);
			Check (   w.nChannels == nChannels && w.nRate == 48000 && w.nBits == 32
			       && (nChannels > 2 ? w.nFormat == 0xFFFE && w.nSubFormat == 3 : w.nFormat == 3), What);
			snprintf (What, sizeof What, "float %u ch, staging %zu: data in the second sector", nChannels, nStaging);
			Check (w.nDataAt == H && w.nDataBytes == 1110u * nChannels * 4, What);
			std::vector<float> Got (1110 * nChannels);
			if (w.nDataAt == H && File.size () >= H + Got.size () * 4)
				memcpy (Got.data (), File.data () + H, Got.size () * 4);
			snprintf (What, sizeof What, "float %u ch, staging %zu: the samples, both pieces", nChannels, nStaging);
			Check (IsCounter (Got, nChannels, 0, 1110), What);
		}
	}

	// nothing recorded: a valid empty file
	std::vector<uint8_t> Empty = Save (0, 0, 0, 0, 2, CWavSave::FormatFloat32, 4096);
	TWav w = Parse (Empty);
	Check (w.bOK && w.nDataBytes == 0 && Empty.size () == H, "float: an empty recording, a valid file");

	// over 4 GB refused
	std::vector<uint8_t> Staging (H);
	CWavSave S;
	Check (!S.Begin ((const float *) 16, (size_t) 600000000, 0, 0, 2, 48000, CWavSave::FormatFloat32,
			 Staging.data (), H), "float: over 4 GB refused");
	for (unsigned nChannels : { 1, 2 })
	{
		const size_t nMost = CWavSave::MostFrames (nChannels);
		Check (   S.Begin ((const float *) 16, nMost, 0, 0, nChannels, 96000, CWavSave::FormatFloat32, Staging.data (), H)
		       && !S.Begin ((const float *) 16, nMost + 1, 0, 0, nChannels, 96000, CWavSave::FormatFloat32, Staging.data (), H),
		       "float: the most frames there may be (what a recording's memory is held to)");
	}
	Check (!S.Begin (0, 0, 0, 0, 2, 48000, CWavSave::FormatFloat32, Staging.data (), 500),
	       "a staging buffer not whole sectors refused");

	// a sink that fails: -1, and from then on
	std::vector<float> A (100000 * 2);
	CMemorySink Failing;
	Failing.nFailAt = 2;
	std::vector<uint8_t> St (4096);
	CWavSave F;
	F.Begin (A.data (), 100000, 0, 0, 2, 48000, CWavSave::FormatFloat32, St.data (), St.size ());
	int r1 = F.Step (&Failing), r2 = F.Step (&Failing), r3 = F.Step (&Failing), r4 = F.Step (&Failing);
	Check (r1 == 1 && r2 == 1 && r3 == -1 && r4 == -1, "a failing sink: -1, and stays so");
}

static void TestWav16 (const char *pOutDir)
{
	// a ramp across the whole range and past it: within a step (and a bit
	// for the dither), clipped where over
	const unsigned N = 20000;
	std::vector<float> A (N * 2);
	for (unsigned i = 0; i < N; i++)
	{
		float f = -1.25f + 2.5f * i / (N - 1);
		A[2 * i] = f;
		A[2 * i + 1] = -f;
	}
	unsigned nClips = 0;
	std::vector<uint8_t> File = Save (A.data (), N, 0, 0, 2, CWavSave::FormatPCM16, 8192, &nClips);
	TWav w = Parse (File);
	Check (w.bOK && w.nFormat == 1 && w.nBits == 16 && w.nChannels == 2 && !w.bFact, "16: a PCM header, no fact");
	Check (w.nDataBytes == N * 4, "16: the data's size");
	unsigned nOver = 0;
	unsigned nBad = 0;
	for (unsigned i = 0; i < 2 * N && w.bOK; i++)
	{
		int16_t s = (int16_t) Get16 (File.data () + H + 2 * i);
		float f = A[i] * 32768.0f;
		if (f >= 32767.5f || f <= -32768.5f) { nOver++; f = f > 0 ? 32767.0f : -32768.0f; }
		if (fabsf (s - f) > 1.5f) nBad++;
	}
	Check (nBad == 0, "16: every sample within 1.5 steps");
	Check (nClips >= nOver && nClips <= nOver + 4, "16: the clips counted");

	// the dither: the mean of a constant 0.3 steps comes out 0.3 (no dead
	// band), its error white (TPDF: variance 1/6 + 1/12 of rounding)
	const unsigned M = 200000;
	std::vector<float> Q (M, 0.3f / 32768.0f);
	File = Save (Q.data (), M, 0, 0, 1, CWavSave::FormatPCM16, 1 << 16);
	double fSum = 0, fSum2 = 0, fLag = 0, fPrev = 0;
	for (unsigned i = 0; i < M; i++)
	{
		double e = (int16_t) Get16 (File.data () + H + 2 * i) - 0.3;
		fSum += e;
		fSum2 += e * e;
		fLag += e * fPrev;
		fPrev = e;
	}
	double fMean = fSum / M, fVar = fSum2 / M - fMean * fMean, fCorr = (fLag / M) / fVar;
	char What[128];
	snprintf (What, sizeof What, "16: the dither unbiased (mean error %.4f steps)", fMean);
	Check (fabs (fMean) < 0.01, What);
	snprintf (What, sizeof What, "16: the dither's level (variance %.3f steps^2, TPDF about 0.25)", fVar);
	Check (fVar > 0.2 && fVar < 0.3, What);
	snprintf (What, sizeof What, "16: the dither white (lag-1 correlation %.4f)", fCorr);
	Check (fabs (fCorr) < 0.01, What);

	// silence stays near silence (the dither's steps only)
	std::vector<float> Z (10000, 0.0f);
	File = Save (Z.data (), 10000, 0, 0, 2, CWavSave::FormatPCM16, 4096);
	int nMax = 0;
	for (unsigned i = 0; i < 10000; i++)
	{
		int s = (int16_t) Get16 (File.data () + H + 2 * i);
		if (abs (s) > nMax) nMax = abs (s);
	}
	Check (nMax <= 1, "16: silence within one step");

	// 8 channels: extensible, PCM
	std::vector<float> E (100 * 8, 0.0f);
	File = Save (E.data (), 100, 0, 0, 8, CWavSave::FormatPCM16, 4096);
	w = Parse (File);
	Check (w.bOK && w.nFormat == 0xFFFE && w.nSubFormat == 1 && w.nBlockAlign == 16, "16: 8 channels extensible");

	// a file for Python's wave (recorder-test.sh)
	if (pOutDir)
	{
		std::vector<float> S (4800 * 2);
		for (unsigned i = 0; i < 4800; i++)
			S[2 * i] = S[2 * i + 1] = 0.5f * sinf (2.0f * 3.14159265f * 440.0f * i / 48000.0f);
		File = Save (S.data (), 4800, 0, 0, 2, CWavSave::FormatPCM16, 4096);
		std::string Path = std::string (pOutDir) + "/sine16.wav";
		FILE *f = fopen (Path.c_str (), "wb");
		if (f) { fwrite (File.data (), 1, File.size (), f); fclose (f); }
		Check (f != 0, "16: the file for wave written");
	}
}

// ---------------------------------------------------------------------------
// The run writer

class CArrayRuns : public CRunWriter
{
public:
	struct TRun { uint64_t nSector, nSectors; };
	std::vector<TRun> Runs;
	std::vector<uint8_t> Disk;
	unsigned nNext = 0, nCalls = 0;
	bool bFail = false;
	CArrayRuns (unsigned nSectors) : Disk (nSectors * 512, 0xEE) {}
protected:
	bool NextRun (uint64_t *pSector, uint64_t *pSectors)
	{
		if (nNext >= Runs.size ()) return false;
		*pSector = Runs[nNext].nSector;
		*pSectors = Runs[nNext].nSectors;
		nNext++;
		return true;
	}
	bool WriteSectors (uint64_t nSector, const void *pData, unsigned nCount)
	{
		nCalls++;
		if (bFail || (nSector + nCount) * 512 > Disk.size ()) return false;
		memcpy (Disk.data () + nSector * 512, pData, nCount * 512);
		return true;
	}
};

// The file's bytes read back through the runs
static std::vector<uint8_t> ReadRuns (const CArrayRuns &W, size_t nBytes)
{
	std::vector<uint8_t> v;
	for (const auto &r : W.Runs)
		v.insert (v.end (), W.Disk.begin () + r.nSector * 512, W.Disk.begin () + (r.nSector + r.nSectors) * 512);
	v.resize (nBytes < v.size () ? nBytes : v.size ());
	return v;
}

static void TestRuns (void)
{
	CArrayRuns W (1000);
	W.Runs = { { 10, 3 }, { 100, 1 }, { 0, 0 }, { 200, 50 }, { 5, 2 } };	// (an empty run too)
	std::vector<uint8_t> Data (56 * 512);
	for (size_t i = 0; i < Data.size (); i++) Data[i] = (uint8_t) (i * 7 + i / 512);
	// pieces of 7, 1, 20, 28 sectors: across every run's end
	size_t nAt = 0;
	bool bOK = true;
	for (unsigned n : { 7u, 1u, 20u, 28u })
	{
		bOK = W.Write (Data.data () + nAt, n * 512) && bOK;
		nAt += n * 512;
	}
	Check (bOK, "runs: written");
	Check (ReadRuns (W, Data.size ()) == Data, "runs: every byte where its run has it");
	Check (W.GetSectorsDone () == 56, "runs: 56 sectors");
	Check (W.Disk[9 * 512] == 0xEE && W.Disk[13 * 512] == 0xEE && W.Disk[250 * 512] == 0xEE,
	       "runs: nothing outside them");
	Check (!W.Write (Data.data (), 512), "runs: past their end refused");
	Check (!W.Write (Data.data (), 100), "runs: not a whole sector refused");

	// a device that fails
	CArrayRuns F (100);
	F.Runs = { { 0, 50 } };
	F.bFail = true;
	Check (!F.Write (Data.data (), 512), "runs: a failing device");

	// one long run: a write is one call
	CArrayRuns One (300);
	One.Runs = { { 1, 256 } };
	One.Write (Data.data (), 56 * 512);
	Check (One.nCalls == 1, "runs: a piece inside a run is one write");
}

// ---------------------------------------------------------------------------
// End to end: a looped recording saved through runs, read back

static void TestEndToEnd (void)
{
	for (CWavSave::TFormat Format : { CWavSave::FormatFloat32, CWavSave::FormatPCM16 })
	{
		std::vector<float> Buffer (1000 * 2);
		CRecorder R;
		R.SetBuffer (Buffer.data (), 1000, 2);
		R.Configure (true, 0);
		R.Start ();
		Feed (R, 2, 3456, 64, true);	// swapped for the DAC
		R.Stop ();

		const float *p0 = 0, *p1 = 0;
		size_t n0 = 0, n1 = 0;
		R.GetPiece (0, &p0, &n0);
		R.GetPiece (1, &p1, &n1);
		std::vector<uint8_t> Staging (3 * 512);
		CWavSave S;
		Check (S.Begin (p0, n0, p1, n1, 2, 48000, Format, Staging.data (), Staging.size ()), "end to end: begun");
		CArrayRuns W (100000);
		uint64_t nSectors = S.GetWriteBytes () / 512;
		// runs of 5, 1, 9, ... sectors, scattered, enough for the file
		uint64_t nGiven = 0, nAt = 3;
		unsigned k = 0;
		while (nGiven < nSectors)
		{
			uint64_t n = 1 + (k * 4 + 5) % 11;
			W.Runs.push_back ({ nAt, n });
			nGiven += n;
			nAt += n + 2 + k % 3;
			k++;
		}
		int r;
		while ((r = S.Step (&W)) == 1) {}
		Check (r == 0, "end to end: saved through the runs");
		std::vector<uint8_t> File = ReadRuns (W, S.GetFileBytes ());
		TWav w = Parse (File);
		Check (w.bOK, "end to end: the file parses");
		bool bSame = w.nDataBytes == 1000u * 2 * (Format == CWavSave::FormatPCM16 ? 2 : 4);
		for (unsigned f = 0; f < 1000 && bSame; f++)
			for (unsigned c = 0; c < 2; c++)
			{
				float fWant = (float) ((2456 + f) * 10 + (1 - c));	// (swapped back: the right was first)
				if (Format == CWavSave::FormatFloat32)
				{
					float fGot;
					memcpy (&fGot, File.data () + H + (f * 2 + c) * 4, 4);
					bSame = fGot == fWant;
				}
				else	// (the counter is far over full scale: every sample clipped)
				{
					int16_t s = (int16_t) Get16 (File.data () + H + (f * 2 + c) * 2);
					bSame = s == 32767;
				}
			}
		Check (bSame, Format == CWavSave::FormatFloat32 ? "end to end: float, the last 1000 frames in order, unswapped"
							       : "end to end: 16-bit, every sample there (clipped)");
	}
}

// The stamps: a time on the microsecond clock as a frame (MIDI's times)
static void TestClockAt (void)
{
	CRecorder R;
	Check (R.ClockAt (1000, 48000) == -1.0, "clock at: no stamp yet");
	std::vector<float> Chunk (128 * 2);
	R.Write (Chunk.data (), 2, 128, false);
	R.Stamp (1000000, 128);					// clock 128 at 1 s
	// at the stamp: half a chunk before the next chunk's start
	Check (R.ClockAt (1000000, 48000) == 128 - 64, "clock at: R.ClockAt (1000000, 48000) == 128 - 64");
	// 1 ms later: 48 frames on
	Check (R.ClockAt (1001000, 48000) == 128 + 48 - 64, "clock at: R.ClockAt (1001000, 48000) == 128 + 48 - 64");
	// 1 s later: at most a chunk on (the next chunk late)
	Check (R.ClockAt (2000000, 48000) == 128 + 128 - 64, "clock at: R.ClockAt (2000000, 48000) == 128 + 128 - 64");
	// 10 ms before (Lua was busy): 480 frames back
	Check (R.ClockAt (990000, 48000) == 128 - 480 - 64, "clock at: R.ClockAt (990000, 48000) == 128 - 480 - 64");
	// across the clock's wrap at 2^32
	R.Write (Chunk.data (), 2, 128, false);
	R.Stamp (0xFFFFFF00u, 128);				// clock 256
	Check (R.ClockAt (0x00000100u, 48000) == 256 + 512 * 48000.0 / 1000000.0 - 64, "clock at: R.ClockAt (0x00000100u, 48000) == 256 + 512 * 48000.0 / 1000000.0 - 64");
}

// The TGs' event log: a ring, the oldest first, off until started
static void TestEventLog (void)
{
	CEventLog L;
	L.Add (1.0, CEventLog::KindKeyDown, 0, 60, 100);
	Check (L.GetCount () == 0, "event log: nothing kept before a start");
	Check (L.SetCapacity (4), "event log: room");
	L.Start ();
	for (int i = 0; i < 6; i++)
	{
		L.Add (i * 10.0, CEventLog::KindKeyDown, (unsigned) i, 60 + i, 100 + i);
	}
	Check (L.GetCount () == 4 && L.GetTotal () == 6, "event log: the last 4 of 6 kept");
	TLoggedEvent E[8];
	size_t n = L.Read (E, 8);
	Check (n == 4 && E[0].fFrame == 20.0 && E[0].nA == 62 && E[3].nB == 105 && E[3].nTG == 5,
	       "event log: read, the oldest first");
	L.Pause ();
	L.Add (99.0, CEventLog::KindKeyUp, 0, 1, 0);
	Check (L.GetCount () == 4, "event log: paused: no more kept");
	Check (L.Read (E, 2) == 2 && E[1].nA == 63, "event log: read at most nMax");
	L.Start ();
	Check (L.GetCount () == 0 && L.IsOn (), "event log: a start empties it");
	Check (L.SetCapacity (2) && L.GetCapacity () == 4, "event log: never less room");
}

int main (int argc, char **argv)
{
	TestOnce ();
	TestWait ();
	TestSwap ();
	TestLoop ();
	TestChannels ();
	TestBroadcast ();
	TestClockAt ();
	TestEventLog ();
	TestPeaks ();
	TestWavFloat ();
	TestWav16 (argc > 1 ? argv[1] : 0);
	TestRuns ();
	TestEndToEnd ();
	printf ("%d checks, %d failed\n", s_nChecks, s_nFailed);
	return s_nFailed != 0;
}
