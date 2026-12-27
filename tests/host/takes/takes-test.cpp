//
// takes-test.cpp: a recording written to its file while it is played (src/core/takewriter.h), on a disk in memory
// with Circle's FatFs, from the real recorder, whose samples say which they are.
//
//   the power   goes after any sector written, on FAT16, FAT32 and exFAT, with other files' holes in the free space
//               and old sound where the new goes: the file says so much as the last header had, and that is the
//               sound recorded; the next start's mend leaves it that long and no longer, and gives the clusters
//               back; what is saved afterwards goes over nothing, and no other file changed
//   the end     as asked; when the volume is full, WAV's 4 GB are, or the card is slower than the sound: the file
//               ends there, whole, and says why. A next one from that frame on has no gap
//   a card      that fails once, or for good, that is read-only or pulled out: it is told, and what the header said is there
//   an abort    leaves nothing
//
#include "takewriter.h"
#include <fatfs/diskio.h>
#include <map>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <string>
#include <vector>

using namespace std;

static vector<uint8_t> s_Disk;
static map<LBA_t, vector<uint8_t>> s_Sparse;	// (instead: a disk of s_nSparse sectors, without the sound)
static uint64_t s_nSparse = 0;
struct TWritten { LBA_t nSector; uint8_t Was[512], Is[512]; };
static vector<TWritten> *s_pJournal = 0;
static long s_nWrites = 0, s_nFail = -1;
static long s_nReads = 0, s_nReadFails = -1;	// (the read that fails)
static bool s_bWorn = false, s_bGone = false, s_bProtected = false;
static bool s_bLocked[FF_VOLUMES + 1];
static long s_nLockedAt = 0, s_nLongest = 0;	// sectors written under one lock
static unsigned s_nFailed = 0;

static void Check (bool bOK, const string &Text)
{
	if (!bOK && s_nFailed++ < 25) printf ("FAILED: %s\n", Text.c_str ());
}

extern "C"
{
DSTATUS disk_initialize (BYTE)		{ return s_bGone ? STA_NOINIT : s_bProtected ? STA_PROTECT : 0; }
DSTATUS disk_status (BYTE)		{ return s_bGone ? STA_NOINIT : s_bProtected ? STA_PROTECT : 0; }
DWORD get_fattime (void)		{ return 0x5A210000; }
void *ff_memalloc (UINT n)		{ return malloc (n); }
void ff_memfree (void *p)		{ free (p); }
static void Bad (const char *p)		{ printf ("FAILED: %s\n", p); exit (1); }
int ff_mutex_create (int)		{ return 1; }
void ff_mutex_delete (int)		{}
int ff_mutex_busy (int n)		{ return s_bLocked[n]; }
int ff_mutex_take (int n)
{
	if (s_bLocked[n]) Bad ("a lock taken twice");
	s_bLocked[n] = true;
	if (n < FF_VOLUMES) s_nLockedAt = s_nWrites;
	return 1;
}
void ff_mutex_give (int n)
{
	if (!s_bLocked[n]) Bad ("a lock given that is not held");
	s_bLocked[n] = false;
	if (n < FF_VOLUMES && s_nWrites - s_nLockedAt > s_nLongest) s_nLongest = s_nWrites - s_nLockedAt;
}
void ff_mutex_let (int n)		{ ff_mutex_give (n); ff_mutex_take (n); }

DRESULT disk_read (BYTE, BYTE *p, LBA_t nSector, UINT nCount)
{
	if (s_bGone) return RES_NOTRDY;
	if (++s_nReads == s_nReadFails) return RES_ERROR;
	if (s_nSparse != 0)
	{
		for (UINT i = 0; i < nCount; i++)
		{
			auto It = s_Sparse.find (nSector + i);
			if (It == s_Sparse.end ()) memset (p + i * 512, 0, 512); else memcpy (p + i * 512, &It->second[0], 512);
		}
		return RES_OK;
	}
	memcpy (p, &s_Disk[(size_t) nSector * 512], nCount * 512);
	return RES_OK;
}

DRESULT disk_write (BYTE, const BYTE *p, LBA_t nSector, UINT nCount)
{
	if (s_bGone) return RES_NOTRDY;
	if (s_bProtected) return RES_WRPRT;
	for (UINT i = 0; i < nCount; i++)
	{
		s_nWrites++;
		if (s_nWrites == s_nFail || s_bWorn) return RES_ERROR;
		if (s_nSparse != 0)
		{
			if (nCount < 64) s_Sparse[nSector + i].assign (p + i * 512, p + i * 512 + 512);
			continue;
		}
		uint8_t *pTo = &s_Disk[((size_t) nSector + i) * 512];
		if (s_pJournal != 0)
		{
			s_pJournal->push_back (TWritten ());
			TWritten &W = s_pJournal->back ();
			W.nSector = nSector + i;
			memcpy (W.Was, pTo, 512);
			memcpy (W.Is, p + i * 512, 512);
		}
		memcpy (pTo, p + i * 512, 512);
	}
	return RES_OK;
}

DRESULT disk_ioctl (BYTE, BYTE nCommand, void *p)
{
	if (nCommand == GET_SECTOR_COUNT) *(LBA_t *) p = s_nSparse != 0 ? s_nSparse : s_Disk.size () / 512;
	if (nCommand == GET_SECTOR_SIZE) *(WORD *) p = 512;
	if (nCommand == GET_BLOCK_SIZE) *(DWORD *) p = 1;
	return RES_OK;
}
}

static FATFS s_FS;
static void Mount (void)	{ f_mount (&s_FS, "SD:", 1); }
static void Unmount (void)	{ f_mount (0, "SD:", 0); }

static bool Exists (const string &Path)
{
	FILINFO Info;
	return f_stat (Path.c_str (), &Info) == FR_OK;
}

static bool Put (const string &Path, const string &Text)
{
	FIL File;
	UINT n = 0;
	if (f_open (&File, Path.c_str (), FA_WRITE | FA_CREATE_ALWAYS) != FR_OK) return false;
	bool bOK = f_write (&File, Text.data (), Text.size (), &n) == FR_OK && n == Text.size ();
	return f_close (&File) == FR_OK && bOK;
}

static string Get (const string &Path)
{
	FIL File;
	UINT n = 0;
	if (f_open (&File, Path.c_str (), FA_READ) != FR_OK) return "none";
	string Text (f_size (&File), 0);
	bool bOK = f_read (&File, &Text[0], Text.size (), &n) == FR_OK && n == Text.size ();
	f_close (&File);
	return bOK ? Text : "unreadable";
}

static DWORD FreeClusters (void)	// (counted, not remembered)
{
	Unmount ();
	Mount ();
	s_FS.free_clst = 0xFFFFFFFF;
	DWORD n = 0;
	FATFS *p;
	f_getfree ("SD:", &n, &p);
	return n;
}

// ---- The sound: each sample says which it is

static const unsigned Rate = 4000, Channels = 2;	// (slow: a header every 320 KB)
static const unsigned FrameBytes = Channels * 4;
static float Sample (uint64_t n)	{ return (float) (1 + n % 0xFFFFFF) / 16777216.0f; }

static vector<float> s_Ring;
static CRecorder s_Recorder;
static uint64_t s_nFrame = 0;
static void Ring (size_t nFrames)
{
	s_Recorder.Clear ();
	s_Ring.assign (nFrames * Channels, 0.0f);
	s_Recorder.SetBuffer (&s_Ring[0], nFrames, Channels);
	s_Recorder.Configure (true, 0);
	s_Recorder.Start ();
	s_nFrame = 0;
}
static void Play (unsigned nChunks)
{
	float Chunk[256 * Channels];
	while (nChunks-- > 0)
	{
		for (unsigned i = 0; i < 256 * Channels; i++) Chunk[i] = Sample (s_nFrame * Channels + i);
		s_Recorder.Write (Chunk, Channels, 256, false);
		s_nFrame += 256;
	}
}

static uint32_t Ld32 (const string &s, size_t n)	{ uint32_t v; memcpy (&v, &s[n], 4); return v; }

// The frames a player finds, and whether they are those from nFrom on; -1: no recording. pSize: the file is to be whole, and
// all that its header says of its length to agree with that; its size
static long Plays (const string &Path, uint64_t nFrom, const string &At, uint64_t *pSize = 0)
{
	FIL File;
	UINT n = 0;
	if (f_open (&File, Path.c_str (), FA_READ) != FR_OK) return -1;
	string Text (1024, 0);
	long nFrames = -1;
	if (f_read (&File, &Text[0], 1024, &n) == FR_OK && n == 1024 && Text.compare (0, 4, "RIFF") == 0)
	{
		const uint32_t nData = Ld32 (Text, 1020);
		const uint32_t nRIFF = Ld32 (Text, 4), nFact = Ld32 (Text, 46);	// (fmt of 18 bytes, then fact)
		Check (nRIFF >= 1016 + nData && nFact >= nData / FrameBytes, At + ": the data goes past what the file says it has");
		if (pSize != 0)
		{
			*pSize = f_size (&File);
			Check (*pSize == 1024 + (uint64_t) nData && nRIFF == 1016 + nData && nFact == nData / FrameBytes,
			       At + ": its lengths: RIFF " + to_string (nRIFF) + ", fact " + to_string (nFact) + ", data " + to_string (nData) + ", the file " + to_string (*pSize));
			Check (Text.find (string ("bext\x5a\x02\0\0A test", 14)) == 50 && Ld32 (Text, 58 + 338) == nFrom % 1000003, At + ": who made it, and when");
		}
		Text.assign (nData, 0);
		Check (f_read (&File, &Text[0], nData, &n) == FR_OK && n == nData, At + ": not all that the header says can be read");
		const float *p = (const float *) Text.data ();
		bool bGood = true;
		for (uint32_t i = 0; i < nData / 4; i++) if (p[i] != Sample (nFrom * Channels + i)) bGood = false;
		Check (bGood, At + ": the sound is not what was played");
		nFrames = nData / FrameBytes;
	}
	f_close (&File);
	return nFrames;
}

static CWavSave::TBroadcast s_Broadcast;
static int Begin (CTakeWriter &T, const string &Path, uint64_t nFrom, uint64_t nTo)
{
	strcpy (s_Broadcast.Description, "A test");
	s_Broadcast.nTimeReference = nFrom % 1000003;
	return T.Begin (Path.c_str (), CWavSave::FormatFloat32, Channels, Rate, nFrom, nTo, &s_Broadcast);
}
static void Finish (CTakeWriter &T)
{
	for (long i = 0; T.IsRunning (); i++)
	{
		if (i > 1000000) Bad ("a take does not end");
		T.Step ();
	}
}

struct TFormat { const char *pName; BYTE nType; unsigned nMB; unsigned nCluster; };
static const TFormat Formats[] =
{
	{ "FAT16/2K", FM_FAT | FM_SFD, 40, 2048 }, { "FAT32/512", FM_FAT32, 48, 512 },
	{ "exFAT/4K", FM_EXFAT, 40, 4096 }, { "exFAT/32K", FM_EXFAT, 48, 32768 },
};
static const string Take = "SD:r/0001.wav", Note = string ("SD:/") + CTakeWriter::UnfinishedName;
static const string Small (9000, 'h');

// A volume that was in use: old sound (another recording's, with its header) in what is free, and holes
static void Format (const TFormat &F)
{
	static BYTE Work[65536];
	s_Disk.assign ((size_t) F.nMB << 20, 0);
	s_nFail = -1;
	s_bWorn = s_bGone = s_bProtected = false;
	MKFS_PARM P = { F.nType, 1, 0, 0, F.nCluster };
	Check (f_mkfs ("SD:", &P, Work, sizeof Work) == FR_OK, string (F.pName) + ": f_mkfs");
	Mount ();
	f_mkdir ("SD:r");
	uint8_t Header[1024];
	CWavSave::MakeHeader (Header, Channels, Rate, CWavSave::FormatFloat32, 100000, 0);
	string Old;
	while (Old.size () < (size_t) F.nMB * 700000) Old += string ((char *) Header, 1024) + string (1024, (char) 0x3E);
	Put ("SD:old", Old);
	f_unlink ("SD:old");
	for (int i = 0; i < 60; i++) Put ("SD:r/h" + to_string (i), Small);
	for (int i = 0; i < 60; i++) if (i % 3) f_unlink (("SD:r/h" + to_string (i)).c_str ());
	Unmount ();
}

static void TestCuts (const TFormat &F, bool bLong)
{
	Format (F);
	const DWORD nFree = FreeClusters ();
	vector<uint8_t> Start = s_Disk;
	vector<TWritten> Journal;

	// (the sound comes at about the speed that it is written, so that the writer waits for it now and then)
	static CTakeWriter T (&s_Recorder);
	Ring (200000);
	Play (20);
	const uint64_t nFrom = 1000, nEnd = nFrom + 200001;
	vector<pair<size_t, long>> Said;		// (from so many sectors on the header has so many frames)
	Mount ();
	s_pJournal = &Journal;
	s_nLongest = 0;
	Check (Begin (T, Take, nFrom, CTakeWriter::Open) == 0, string (F.pName) + ": begun");
	Check (Begin (T, Take, nFrom, CTakeWriter::Open) == -101, string (F.pName) + ": one at a time");
	size_t nThere = 0, nEnding = 0;			// (as many sectors as there were before its last step)
	while (T.IsRunning ())
	{
		nEnding = Journal.size ();
		const long nWas = (long) T.GetGoodFrames ();
		T.Step ();
		if (nThere == 0 && T.GetBytes () > 0 && Exists (Take) && Get (Take).size () >= 1024) nThere = Journal.size ();
		if ((long) T.GetGoodFrames () != nWas) Said.push_back ({ Journal.size (), (long) T.GetGoodFrames () });
		if (s_nFrame < nEnd) Play (8);
		else T.EndAt (nEnd);
	}
	s_pJournal = 0;
	const string Name = F.pName;
	const long nLocked = s_nLongest;
	Check (T.GetState () == CTakeWriter::StateDone && T.GetError () == 0, Name + ": done");
	Check (s_nLongest <= 260, Name + ": " + to_string (s_nLongest) + " sectors written under one lock");
	uint64_t nSize = 0;
	Check (Plays (Take, nFrom, Name, &nSize) == (long) (nEnd - nFrom), Name + ": as long as asked");
	Check (nSize == 1024 + (nEnd - nFrom) * FrameBytes, Name + ": its size");
	Check (!Exists (Note), Name + ": no note left");
	Unmount ();
	const DWORD nTakes = (DWORD) ((nSize + F.nCluster - 1) / F.nCluster);
	Check (FreeClusters () == nFree - nTakes, Name + ": it has its clusters and no more");
	Unmount ();

	// Every state that the disk went through (each sector on its own, the next on top)
	s_Disk = Start;
	long nCuts = 0, nNone = 0, nMended = 0, nAgains = 0;
	DWORD nLost = 0;
	for (size_t nCut = 0; nCut <= Journal.size (); nCut++)
	{
		if (nCut > 0) memcpy (&s_Disk[(size_t) Journal[nCut - 1].nSector * 512], Journal[nCut - 1].Is, 512);
		bool bNear = nCut < 60 || nCut + 40 > Journal.size ();
		for (auto &S : Said) if (nCut + 4 > S.first && nCut < S.first + 4) bNear = true;
		if (!bLong && !bNear && nCut % 61 != 0) continue;
		nCuts++;
		const string At = Name + " cut after " + to_string (nCut);
		vector<TWritten> Undo;
		s_pJournal = &Undo;
		Mount ();
		long nMust = -1;
		if (nCut >= nThere) nMust = 0;
		for (auto &S : Said) if (nCut >= S.first) nMust = S.second;
		const long nPlays = Plays (Take, nFrom, At);
		Check (nPlays >= nMust, At + ": plays " + to_string (nPlays) + ", not " + to_string (nMust));
		if (nPlays < 0) nNone++;

		// The next start
		static CTakeWriter Mender (&s_Recorder);
		const bool bNote = Exists (Note);
		Check (Mender.BeginMend ("SD:") == 0, At + ": a mend");
		Finish (Mender);
		Check (Mender.GetState () != CTakeWriter::StateFailed, At + ": mended, " + to_string (Mender.GetError ()));
		Check (!Exists (Note), At + ": the note stays");
		uint64_t nNow = 0;
		const long nAfter = Plays (Take, nFrom, At + ", mended", &nNow);
		Check (nPlays <= 0 || nAfter == nPlays, At + ": the mend changed it");
		if (bNote && nPlays > 0)
		{
			nMended++;
			Check (nNow == 1024 + (uint64_t) nPlays * FrameBytes, At + ": mended, its size");
			Check ((long) Mender.GetGoodFrames () == nPlays && Mender.GetRate () == Rate, At + ": what is said of it");
			// (no name may have what was just being laid out, exFAT's bitmap has it at once; or what was
			// just being freed)
			const DWORD nHas = (DWORD) ((nNow + F.nCluster - 1) / F.nCluster), nNowFree = FreeClusters ();
			Check (nNowFree <= nFree - nHas, At + ": it has too few clusters");
			if (nCut <= nEnding && F.nType != FM_EXFAT && nFree - nHas - nNowFree > nLost) nLost = nFree - nHas - nNowFree;
		}
		if (bNote && nPlays == 0) Check (!Exists (Take), At + ": an empty one stays");
		bool bHeader = false;
		for (auto &S : Said) if (nCut + 3 > S.first && nCut <= S.first) bHeader = true;
		if (bNote && nPlays > 0 && bHeader)
		{
			// The power goes again, after each sector of the mend
			const vector<TWritten> Mending = Undo;
			auto Back = [&] { for (size_t i = Undo.size (); i-- > 0; ) memcpy (&s_Disk[(size_t) Undo[i].nSector * 512], Undo[i].Was, 512); Undo.clear (); };
			for (size_t nAgain = 0; nAgain <= Mending.size (); nAgain++)
			{
				Unmount ();
				Back ();
				for (size_t i = 0; i < nAgain; i++)
				{
					uint8_t *pTo = &s_Disk[(size_t) Mending[i].nSector * 512];
					Undo.push_back (Mending[i]);
					memcpy (Undo.back ().Was, pTo, 512);
					memcpy (pTo, Mending[i].Is, 512);
				}
				Mount ();
				const string Again = At + ", and its mend after " + to_string (nAgain);
				Mender.BeginMend ("SD:");
				Finish (Mender);
				uint64_t nThen = 0;
				Check (Plays (Take, nFrom, Again, &nThen) == nPlays && !Exists (Note), Again);
				nAgains++;
			}
		}
		if (nCuts % 5 == 0)
		{
			const string Before = Get (Take);
			Put ("SD:r/after", string (3 << 20, 'x'));
			Unmount ();
			Mount ();
			Check (Get (Take) == Before, At + ": a later save goes over it");
			bool bOthers = true;
			for (int i = 0; i < 60; i += 3) if (Get ("SD:r/h" + to_string (i)) != Small) bOthers = false;
			Check (bOthers, At + ": another file changed");
		}
		Unmount ();
		s_pJournal = 0;
		for (size_t i = Undo.size (); i-- > 0; ) memcpy (&s_Disk[(size_t) Undo[i].nSector * 512], Undo[i].Was, 512);
	}
	Check (nAgains > 20, Name + ": no mend was cut");
	Check (nLost <= 256, Name + ": " + to_string (nLost) + " clusters lost");
	printf ("%-10s %zu sectors, %ld cuts: %ld before there is a file, %ld mended, at most %u clusters lost; at most %ld sectors under one lock\n",
		F.pName, Journal.size (), nCuts, nNone, nMended, (unsigned) nLost, nLocked);
	fflush (stdout);
}

static void TestEnds (const TFormat &F, bool bLong)
{
	const string Name = F.pName;
	static CTakeWriter T (&s_Recorder);

	// The volume fills up
	Format (F);
	Ring (100000);
	Mount ();
	Begin (T, Take, 0, CTakeWriter::Open);
	while (T.IsRunning ()) { T.Step (); Play (8); }
	Check (T.GetState () == CTakeWriter::StateDone && T.GetError () == CTakeWriter::ErrorRoom, Name + ": full, and said");
	Check (Plays (Take, 0, Name + ": full") == (long) T.GetFrames () && T.GetFrames () > 100000, Name + ": full, and whole");
	Check (Put ("SD:r/0001.mid", string (1 << 20, 'm')), Name + ": full, and room for its MIDI file");
	Unmount ();
	Mount ();

	// Slower than the sound; and the next, from the frame now
	Format (F);
	Ring (100000);
	Mount ();
	Begin (T, Take, 0, CTakeWriter::Open);
	while (T.IsRunning ()) { T.Step (); Play (T.GetFrames () > 50000 ? 120 : 8); }
	Check (T.GetState () == CTakeWriter::StateDone && T.GetError () == CTakeWriter::ErrorSlow, Name + ": slow, and said");
	Check (Plays (Take, 0, Name + ": slow") == (long) T.GetFrames () && T.GetFrames () > 40000, Name + ": slow, and whole");
	const uint64_t nNow = s_Recorder.GetTotalFrames ();
	Check (Begin (T, "SD:r/0002.wav", nNow, CTakeWriter::Open) == 0, Name + ": another begun");
	while (T.GetFrames () < 40000) { T.Step (); Play (8); }
	T.EndAt (nNow + 50000);
	Play (200);
	Finish (T);
	Check (Plays ("SD:r/0002.wav", nNow, Name + ": the next") == 50000, Name + ": the next, whole");

	// One after another with no gap; the second begun when its first frames have long been played
	const uint64_t nA = s_nFrame;
	Play (60);
	Begin (T, "SD:r/0003.wav", nA, nA + 7001);
	Finish (T);
	Play (60);
	Begin (T, "SD:r/0004.wav", nA + 7001, nA + 20000);
	Finish (T);
	Check (   Plays ("SD:r/0003.wav", nA, Name + ": a") == 7001
	       && Plays ("SD:r/0004.wav", nA + 7001, Name + ": b") == 12999, Name + ": two with no gap");

	// Given up, and nothing in it
	DWORD nFree = FreeClusters ();
	Begin (T, "SD:r/0005.wav", nA + 20000, CTakeWriter::Open);
	for (int i = 0; i < 30; i++) T.Step ();
	T.Abort ();
	Finish (T);
	Check (T.GetState () == CTakeWriter::StateAborted && !Exists ("SD:r/0005.wav") && !Exists (Note), Name + ": aborted");
	Check (FreeClusters () == nFree, Name + ": aborted, every cluster back");
	Begin (T, "SD:r/0005.wav", s_nFrame, CTakeWriter::Open);
	T.EndAt (s_nFrame);
	Finish (T);
	Check (T.GetError () == CTakeWriter::ErrorNothing && !Exists ("SD:r/0005.wav"), Name + ": of no length: no file");
	Check (FreeClusters () == nFree, Name + ": of no length, every cluster back");
	Unmount ();

	// The card fails: once, at any write; or from then on, or it goes
	Format (F);
	const vector<uint8_t> Blank = s_Disk;
	for (int nHow = 0; nHow < 3; nHow++)
	{
		for (long nAt = 1; nAt < 3000; nAt += bLong ? (nAt < 400 ? 1 : 29) : nAt < 30 ? 1 : 411)
		{
			const string At = Name + (nHow == 0 ? ": a write fails, " : nHow == 1 ? ": worn from " : ": pulled out at ") + to_string (nAt);
			s_Disk = Blank;
			Ring (60000);
			Play (300);
			Mount ();
			s_nWrites = 0;
			s_nFail = nHow == 0 ? nAt : -1;
			Begin (T, Take, s_nFrame - 50000, CTakeWriter::Open);
			const uint64_t nFrom = T.GetFrom ();
			for (int i = 0; T.IsRunning (); i++)
			{
				if (nHow > 0 && s_nWrites >= nAt) (nHow == 1 ? s_bWorn : s_bGone) = true;
				T.Step ();
				Check (i > 8 || !T.IsRunning () || !Exists (Take) || Get (Note).compare (0, Take.size (), Take) == 0, At + ": a file, and no note names it");
				Play (4);
				if (i == 300) T.EndAt (s_nFrame);
			}
			const long nGood = (long) T.GetGoodFrames ();
			// (a write that only FatFs's note needed may fail with nothing lost)
			Check (nHow == 0 || nAt > 2500 || T.GetState () == CTakeWriter::StateFailed, At + ": told");
			s_bWorn = s_bGone = false;
			s_nFail = -1;
			Unmount ();
			Mount ();
			const long nPlays = Plays (Take, nFrom, At);
			Check (nGood == 0 || nPlays == nGood || (nHow > 0 && nPlays >= nGood), At + ": plays " + to_string (nPlays) + ", said " + to_string (nGood));
			static CTakeWriter Mender (&s_Recorder);
			Mender.BeginMend ("SD:");
			Finish (Mender);
			Check (nPlays <= 0 || Plays (Take, nFrom, At + ", mended") == nPlays, At + ": mended");
			Check (Put ("SD:r/x", "x") && Get ("SD:r/x") == "x", At + ": the card is used on");
			Unmount ();
		}
	}

	// The power goes, and at the next start a read fails, once: it is mended then, or the start after it. (What cannot be
	// read is not taken for not there)
	{
		s_Disk = Blank;
		Ring (60000);
		Play (300);
		Mount ();
		Begin (T, Take, s_nFrame - 50000, CTakeWriter::Open);
		for (int i = 0; i < 200; i++) T.Step (), Play (4);
		const vector<uint8_t> Cut = s_Disk;
		T.Abort ();
		Finish (T);
		Unmount ();
		uint64_t nLeft = 0, nMended = 0;	// the file's size, as the power left it and as it is to be
		long nLast = 1;
		for (int bWrites = 0; bWrites < 2; bWrites++)
		for (long nAt = 0; nAt <= nLast; nAt++)	// (0: none fails)
		{
			const string At = Name + ": the " + (bWrites ? "write " : "read ") + to_string (nAt) + " of a mend fails";
			s_Disk = Cut;
			Mount ();
			FILINFO Info;
			f_stat (Take.c_str (), &Info);
			nLeft = Info.fsize;
			Unmount ();
			Mount ();
			static CTakeWriter Mender (&s_Recorder);
			s_nReads = 0;
			s_nWrites = 0;
			(bWrites ? s_nFail : s_nReadFails) = nAt > 0 ? nAt : -1;
			Mender.BeginMend ("SD:");
			Finish (Mender);
			s_nReadFails = s_nFail = -1;
			if (nAt == 0) nLast = bWrites ? s_nWrites : s_nReads;
			const bool bFailed = Mender.GetState () == CTakeWriter::StateFailed;
			Unmount ();
			Mount ();
			Check (!bFailed || Exists (Note), At + ": it failed, and its note is gone");
			if (bFailed && nAt > 0)		// (nor does another recording take the note)
			{
				const string Was = Get (Note);
				Check (Begin (T, "SD:r/0002.wav", s_nFrame - 100, s_nFrame) == 0, At + ": another");
				Finish (T);
				Check (T.GetState () == CTakeWriter::StateFailed && T.GetError () == CTakeWriter::ErrorUnfinished && Get (Note) == Was
				       && !Exists ("SD:r/0002.wav"), At + ": another recording is begun over its note");
			}
			if (nAt > 0) Mender.BeginMend ("SD:"), Finish (Mender);
			f_stat (Take.c_str (), &Info);
			if (nAt == 0) nMended = Info.fsize, Check (nMended < nLeft, At + ": nothing to mend");
			Check (Info.fsize == nMended && !Exists (Note), At + (bFailed ? ", and says so" : "") + ": it is never mended");
			Unmount ();
		}
	}

	s_Disk = Blank;
	Mount ();
	s_bProtected = true;
	Begin (T, Take, s_nFrame - 5000, CTakeWriter::Open);
	Finish (T);
	Check (T.GetState () == CTakeWriter::StateFailed && T.GetError () == -(int) FR_WRITE_PROTECTED, Name + ": read-only, and said");
	s_bProtected = false;
	Unmount ();

	// A take given up before it began leaves another's note
	Mount ();
	Put (Note, "SD:r/other.wav");
	Begin (T, Take, s_nFrame - 100, CTakeWriter::Open);
	T.Abort ();
	Finish (T);
	Check (Get (Note) == "SD:r/other.wav", Name + ": an abort takes another recording's note away");
	f_unlink (Note.c_str ());
	Unmount ();

	// A note of somebody else's names no file of ours
	Mount ();
	for (const char *pText : { "SD:r/h0", "SD:r/none.wav", "USB:r/h0", "", "\xff\xff\xff" })
	{
		Put (Note, pText);
		T.BeginMend ("SD:");
		Finish (T);
		Check (Get ("SD:r/h0") == Small && !Exists (Note), Name + ": a note that names no recording");
	}
	T.BeginMend ("SD:");
	Finish (T);
	Check (T.GetState () == CTakeWriter::StateNone, Name + ": nothing to mend");
	Unmount ();
}

// A header whose two sectors are of two times, in every format; and lengths that no writer of ours has
static void TestHeaders (void)
{
	CWavSave::TBroadcast B;
	memset (&B, 0, sizeof B);
	strcpy (B.Description, "Who");
	B.nTimeReference = 0x123456789ull;
	for (CWavSave::TFormat Format : { CWavSave::FormatFloat32, CWavSave::FormatPCM16 })
	{
		for (unsigned nChannels : { 1u, 2u, 3u, 8u })
		{
			const unsigned nAlign = nChannels * CWavSave::SampleBytes (Format);
			const string At = string (Format == CWavSave::FormatPCM16 ? "PCM16, " : "floats, ") + to_string (nChannels) + " channels";
			uint8_t Old[1024], New[1024], Mixed[1024];
			CWavSave::MakeHeader (Old, nChannels, 96000, Format, 1000, &B);
			CWavSave::MakeHeader (New, nChannels, 96000, Format, 3000, &B);
			struct { const uint8_t *p0, *p1; uint64_t nFrames, nBytes; } Cases[] =	// (the file's frames, and bytes over)
			{
				{ Old, Old, 1000, 1000 }, { New, Old, 1000, 5000 }, { Old, New, 1000, 5000 }, { New, New, 700, 700 }
			};
			for (auto &C : Cases)
			{
				memcpy (Mixed, C.p0, 512);
				memcpy (Mixed + 512, C.p1 + 512, 512);
				for (unsigned nOver : { 0u, nAlign - 1 })	// (nor a part of a frame)
				{
					CWavSave::THeader H;
					uint8_t Is[1024], To[1024];
					memcpy (Is, Mixed, 1024);
					const bool bRead = CWavSave::ReadHeader (Is, 1024 + C.nBytes * nAlign + nOver, &H);
					Check (bRead && H.nFrames == C.nFrames && !H.bEmpty
					       && H.nRate == 96000 && H.nAlign == nAlign, At + ": " + to_string (H.nFrames) + ", not " + to_string (C.nFrames));
					CWavSave::MakeHeader (To, nChannels, 96000, Format, H.nFrames, &B);
					const bool bChanged = CWavSave::SetFrames (Is, H.nFrames);
					Check (!memcmp (Is, To, 1024) && bChanged == (memcmp (Mixed, To, 1024) != 0), At + ": not all of it as it is to be");
				}
			}
			CWavSave::THeader H;
			memcpy (Mixed, Old, 1024);
			Mixed[1020]++;				// (a byte more: no whole number of frames)
			CWavSave::ReadHeader (Mixed, 1 << 20, &H);
			Check (H.nFrames == 1000, At + ": a length that is no number of frames");
			memset (Mixed + 1020, 0, 4);
			Check (CWavSave::ReadHeader (Mixed, 1 << 20, &H) && H.bEmpty, At + ": empty");
			Check (!CWavSave::ReadHeader (Old, 1000, &H), At + ": a file shorter than a header");
			Mixed[32] = Mixed[33] = 0;
			Check (!CWavSave::ReadHeader (Mixed, 1 << 20, &H), At + ": frames of no size");
		}
	}
}

// WAV's 4 GB: the file ends, whole pieces, and the next frame is another's
static void TestLength (void)
{
	static BYTE Work[65536];
	s_nSparse = (uint64_t) 5 << 21;
	MKFS_PARM P = { FM_FAT32, 1, 0, 0, 32768 };
	Check (f_mkfs ("SD:", &P, Work, sizeof Work) == FR_OK, "5 GB: f_mkfs");
	Mount ();
	Ring (64 * 1024);
	static float Chunk[4096 * Channels];
	static CTakeWriter T (&s_Recorder);
	Begin (T, "SD:long.wav", 0, CTakeWriter::Open);
	while (T.IsRunning ())
	{
		T.Step ();
		while (s_Recorder.GetTotalFrames () < T.GetFrames () + 16384) s_Recorder.Write (Chunk, Channels, 4096, false);
	}
	FILINFO Info;
	f_stat ("SD:long.wav", &Info);
	Check (T.GetState () == CTakeWriter::StateDone && T.GetError () == CTakeWriter::ErrorLength, "4 GB: said, " + to_string (T.GetError ()));
	Check (Info.fsize == T.GetBytes () && Info.fsize > 0xFFF00000u, "4 GB: its size");
	Check (Begin (T, "SD:long2.wav", T.GetFrom () + T.GetFrames (), CTakeWriter::Open) == 0, "4 GB: the next");
	T.Step ();
	T.Abort ();
	Finish (T);
	Unmount ();
	s_nSparse = 0;
	s_Sparse.clear ();
}

int main (int argc, char **argv)
{
	const bool bLong = argc > 1 && strcmp (argv[1], "long") == 0;
	for (const TFormat &F : Formats) TestCuts (F, bLong);
	TestEnds (Formats[0], bLong);
	TestEnds (Formats[2], bLong);
	TestLength ();
	TestHeaders ();
	printf ("%s\n", s_nFailed ? "FAILED" : "passed");
	return s_nFailed != 0;
}
