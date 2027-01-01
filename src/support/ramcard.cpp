//
// ramcard.cpp
//
// See ramcard.h.
//
// This file is part of MiniDexed (GPL v3 or later).
//
#include "ramcard.h"
#include "arena.h"
#include "diskio.h"
#include <string.h>

static const char Folder[] = "SD:/data";
static const char SyncFile[] = "SD:/data/sync.dat";

static const unsigned Drive = 0;			// FatFs's "SD:"
static const unsigned SectorSize = 512;
static const unsigned MaxRun = 128;			// sectors read or written at once

// ---- The memory: pages of 8 sectors, numbered from 1, in chunks taken from the arena as they are needed

static const unsigned PageSize = 4096, PageSectors = PageSize / SectorSize;
static const unsigned ChunkPages = 1024, MaxChunks = 384;	// (4 MB each; the arena has 512 blocks at most)
static const uint32_t ZeroPage = 1;			// one for all that is zeros

static uint8_t *s_pChunk[MaxChunks];
static unsigned s_nChunks = 0;
static uint32_t s_nPages = 0;				// of the chunks', taken once at least
static uint32_t s_nFreePage = 0, s_nFreePages = 0;	// a list: each begins with the next one's number

static uint8_t *PageAt (uint32_t n)
{
	return s_pChunk[(n - 1) / ChunkPages] + (size_t) ((n - 1) % ChunkPages) * PageSize;
}

// 0: none left
static uint32_t NewPage (void)
{
	if (s_nFreePage != 0)
	{
		const uint32_t n = s_nFreePage;
		memcpy (&s_nFreePage, PageAt (n), sizeof s_nFreePage);
		s_nFreePages--;
		return n;
	}
	if (s_nPages == s_nChunks * ChunkPages)
	{
		void *p = s_nChunks < MaxChunks ? CArena::Large ().Allocate (ChunkPages * PageSize) : 0;
		if (p == 0)
		{
			return 0;
		}
		s_pChunk[s_nChunks++] = (uint8_t *) p;
	}
	return ++s_nPages;
}

static uint32_t NewZeroedPage (void)
{
	const uint32_t n = NewPage ();
	if (n != 0)
	{
		memset (PageAt (n), 0, PageSize);
	}
	return n;
}

static void FreePage (uint32_t n)
{
	if (n > ZeroPage)
	{
		memcpy (PageAt (n), &s_nFreePage, sizeof s_nFreePage);
		s_nFreePage = n;
		s_nFreePages++;
	}
}

// ---- Which sector is where: a table for each 2 MB of the card that has any, itself a page

struct TEntry
{
	uint32_t nPage;					// 0: none
	uint8_t nValid, nDirty;				// a bit a sector: it is here; the card has it otherwise
	uint16_t nUnused;
};
static const unsigned GroupPages = PageSize / sizeof (TEntry);

struct TRun
{
	uint32_t nSector, nCount;
	uint64_t nHash;
};
static const unsigned MaxAreas = 4096, MaxPieces = 8192;

// SHARED: every task that reads or writes the card, and the sync; guard: volume lock
static uint8_t *s_pTables = 0;				// one block of the arena's, with all of these:
static uint32_t *s_pGroups;				// a table's page, or 0
static uint8_t *s_pUsed;				// a bit a cluster: in use on the card, as it is now
static uint8_t *s_pBlank;				// a bit a cluster: nothing on it is anyone's (zeros, if read)
static TRun *s_pAreas;					// the FAT's sectors and the folders', from which Same knows the card,
static TRun *s_pPieces;					// and those parts of them that are not all zeros
static uint8_t *s_pBuffer;				// MaxRun sectors
static unsigned s_nAreas, s_nPieces;

static const FATFS *s_pFS;				// the volume
static LBA_t s_nEnd;					// its end
static bool s_bNoRoom;					// (Loading) something written did not fit
static FIL s_SyncFile;					// kept open, so that nobody removes it
static LBA_t s_nSyncSector;				// its one sector
// What a sync that the card failed in left to be done first by the next: the journal's name taken back, as it is not
// known whether it came to be written; or its data written again. Not before that card is seen to be there: the user may
// have put in another
static enum { CutNone, CutTakeBack, CutReplay } s_Cut;
static uint64_t s_nCutCheck;				// the journal's nCheck
static void (*s_pKick) (void) = 0;

CRAMCard::TState CRAMCard::s_State = CRAMCard::Off;
bool CRAMCard::s_bUnfinished = false;
unsigned CRAMCard::s_nDirty = 0;

// SHARED: who has one has what is here, and the card; guard: volume lock
struct CVolumeLock
{
	CVolumeLock (void)	{ ff_mutex_take (Drive); }
	~CVolumeLock (void)	{ ff_mutex_give (Drive); }
};

static void Kick (void)
{
	if (s_pKick != 0)
	{
		(*s_pKick) ();
	}
}

static bool GetBit (const uint8_t *pBits, uint32_t n)	{ return pBits[n / 8] >> n % 8 & 1; }
static void SetBit (uint8_t *pBits, uint32_t n, bool bOn)
{
	pBits[n / 8] = (pBits[n / 8] & ~(1 << n % 8)) | bOn << n % 8;
}

static TEntry *Entry (LBA_t nSector, bool bMake)
{
	uint32_t &rGroup = s_pGroups[nSector / PageSectors / GroupPages];
	if (rGroup == 0 && (!bMake || (rGroup = NewZeroedPage ()) == 0))
	{
		return 0;
	}
	return (TEntry *) PageAt (rGroup) + nSector / PageSectors % GroupPages;
}

// A sector that is here, or 0
static const uint8_t *Held (LBA_t nSector)
{
	const TEntry *pEntry = nSector < s_nEnd ? Entry (nSector, false) : 0;
	const unsigned n = nSector % PageSectors;
	return pEntry != 0 && (pEntry->nValid >> n & 1) ? PageAt (pEntry->nPage) + n * SectorSize : 0;
}

// The part of a transfer that is in one page: its sectors, and their bits
static unsigned Part (LBA_t nSector, UINT nCount, uint8_t *pMask)
{
	const unsigned nAt = nSector % PageSectors;
	const unsigned n = nCount < PageSectors - nAt ? nCount : PageSectors - nAt;
	*pMask = ((1u << n) - 1) << nAt;
	return n;
}

static unsigned Bits (uint8_t n)	{ return __builtin_popcount (n); }

static bool IsZero (const uint8_t *p, size_t nBytes)
{
	return p[0] == 0 && memcmp (p, p + 1, nBytes - 1) == 0;
}

// bOver: also over what is here. False: no memory
static bool Store (const uint8_t *p, LBA_t nSector, UINT nCount, bool bOver)
{
	if (nSector >= s_nEnd || nCount > s_nEnd - nSector)
	{
		return false;
	}
	uint8_t nMask;
	for (unsigned n; nCount > 0; nSector += n, nCount -= n, p += n * SectorSize)
	{
		n = Part (nSector, nCount, &nMask);
		TEntry *pEntry = Entry (nSector, true);
		if (pEntry == 0)
		{
			return false;
		}
		const uint8_t nWrite = bOver ? nMask : nMask & ~pEntry->nValid;
		if (nWrite == 0)
		{
			continue;
		}
		if (pEntry->nPage <= ZeroPage && IsZero (p, n * SectorSize))
		{
			pEntry->nPage = ZeroPage;
		}
		else
		{
			if (pEntry->nPage <= ZeroPage)
			{
				const uint32_t nPage = NewZeroedPage ();
				if (nPage == 0)
				{
					return false;
				}
				pEntry->nPage = nPage;
			}
			uint8_t *pPage = PageAt (pEntry->nPage);
			for (unsigned i = 0; i < n; i++)
			{
				const unsigned nAt = nSector % PageSectors + i;
				if (nWrite >> nAt & 1)
				{
					memcpy (pPage + nAt * SectorSize, p + i * SectorSize, SectorSize);
				}
			}
		}
		pEntry->nValid |= nWrite;
	}
	return true;
}

// Sectors forgotten; how many of them the card did not have yet
static unsigned Forget (LBA_t nSector, UINT nCount)
{
	unsigned nDirty = 0;
	uint8_t nMask;
	for (unsigned n; nCount > 0 && nSector < s_nEnd; nSector += n, nCount -= n)
	{
		n = Part (nSector, nCount, &nMask);
		TEntry *pEntry = Entry (nSector, false);
		if (pEntry == 0 || pEntry->nPage == 0)
		{
			continue;
		}
		nDirty += Bits (pEntry->nDirty & nMask);
		pEntry->nDirty &= ~nMask;
		pEntry->nValid &= ~nMask;
		if (pEntry->nValid == 0)
		{
			FreePage (pEntry->nPage);
			pEntry->nPage = 0;
		}
	}
	return nDirty;
}

// ---- The volume, as FatFs has it (FATFS): its clusters, from 2

static bool IsData (LBA_t nSector)		{ return nSector >= s_pFS->database && nSector < s_nEnd; }
static uint32_t ClusterOf (LBA_t nSector)	{ return (nSector - s_pFS->database) / s_pFS->csize + 2; }
static LBA_t SectorOf (uint32_t nCluster)	{ return s_pFS->database + (LBA_t) s_pFS->csize * (nCluster - 2); }
static bool IsCluster (uint32_t nCluster)	{ return nCluster >= 2 && nCluster < s_pFS->n_fatent; }

// A cluster's entry in the FAT here: the next one, 0 a free one; ~0: the FAT is not here
static uint32_t FATEntry (uint32_t nCluster)
{
	const bool b16 = s_pFS->fs_type == FS_FAT16;
	const unsigned nPerSector = b16 ? SectorSize / 2 : SectorSize / 4;
	const uint8_t *p = Held (s_pFS->fatbase + nCluster / nPerSector);
	if (p == 0)
	{
		return ~0u;
	}
	const uint32_t n = nCluster % nPerSector;
	return b16 ? ((const uint16_t *) p)[n]
		   : ((const uint32_t *) p)[n] & (s_pFS->fs_type == FS_FAT32 ? 0x0FFFFFFF : ~0u);
}

static bool InUse (uint32_t nCluster)
{
	if (s_pFS->fs_type != FS_EXFAT)
	{
		return FATEntry (nCluster) != 0;
	}
	const uint32_t n = nCluster - 2;
	const uint8_t *p = Held (s_pFS->bitbase + n / 8 / SectorSize);
	return p == 0 || GetBit (p, n % (8 * SectorSize));
}

// What Hold was given, a run of sectors at a time
static struct
{
	LBA_t nSector;					// the run's rest
	uint32_t nCount;
	uint32_t nCluster, nLeft;			// the clusters after it: the first, how many at most
	uint32_t nData;					// sectors that are a file's: the rest of its last cluster is zeros here
	bool bLine;					// they follow one another (exFAT: the FAT does not say)
	bool bArea;					// one of Same's (the system's, a folder)
	bool bSystem;					// "", and the next of its areas
	unsigned nSystem;
}
s_Next;

static void Follow (const FFOBJID &rObject, uint64_t nBytes, bool bFolder)
{
	memset (&s_Next, 0, sizeof s_Next);
	const uint32_t nClusterBytes = s_pFS->csize * SectorSize;
	s_Next.nCluster = rObject.sclust;
	s_Next.bLine = s_pFS->fs_type == FS_EXFAT && rObject.stat == 2;
	s_Next.nLeft = s_Next.bLine || !bFolder ? (nBytes + nClusterBytes - 1) / nClusterBytes : s_pFS->n_fatent;
	s_Next.nData = bFolder ? ~0u : (nBytes + SectorSize - 1) / SectorSize;
	s_Next.bArea = bFolder;
}

static bool NextRun (void)
{
	if (s_Next.bSystem)
	{
		// The partition table, the volume's own sectors, the FAT (the second is only ever written), then the
		// root folder, or exFAT's bitmap
		const FATFS &F = *s_pFS;
		const bool bExFAT = F.fs_type == FS_EXFAT;
		const LBA_t Areas[][2] =
		{
			{ 0, 1 }, { F.volbase, F.fatbase - F.volbase }, { F.fatbase, F.fsize },
			{ bExFAT ? F.bitbase : F.dirbase,
			  bExFAT ? (F.n_fatent - 2 + 8 * SectorSize - 1) / (8 * SectorSize)
				 : F.fs_type == FS_FAT16 ? F.database - F.dirbase : 0 }
		};
		if (s_Next.nSystem == sizeof Areas / sizeof Areas[0])
		{
			return false;
		}
		s_Next.nSector = Areas[s_Next.nSystem][0];
		s_Next.nCount = Areas[s_Next.nSystem++][1];
	}
	else
	{
		if (!IsCluster (s_Next.nCluster) || s_Next.nLeft == 0)
		{
			return false;
		}
		s_Next.nSector = SectorOf (s_Next.nCluster);
		uint32_t nLast;
		do
		{
			nLast = s_Next.nCluster;
			s_Next.nCount += s_pFS->csize;
			s_Next.nCluster = s_Next.bLine ? nLast + 1 : FATEntry (nLast);
		}
		while (--s_Next.nLeft > 0 && s_Next.nCluster == nLast + 1 && s_Next.nCount < 8192
		       && IsCluster (s_Next.nCluster));
		while (s_Next.nCount > s_Next.nData)
		{
			s_bNoRoom = !Store (PageAt (ZeroPage), s_Next.nSector + --s_Next.nCount, 1, false) || s_bNoRoom;
		}
		s_Next.nData -= s_Next.bArea ? 0 : s_Next.nCount;
	}
	if (s_Next.bArea && s_nAreas < MaxAreas)
	{
		s_pAreas[s_nAreas++] = { (uint32_t) s_Next.nSector, s_Next.nCount, 0 };
	}
	return true;
}

// ---- Loading

const char *CRAMCard::Begin (void)
{
	if (s_State != Off)
	{
		return s_State == On ? "it is in RAM already" : 0;
	}
	DIR Dir;
	if (f_opendir (&Dir, "SD:/") != FR_OK)
	{
		return "it cannot be read";
	}
	s_pFS = Dir.obj.fs;
	f_closedir (&Dir);
	if (s_pFS->fs_type == FS_FAT12)
	{
		return "it is FAT12 (format it as FAT32)";
	}
	s_nEnd = s_pFS->database + (LBA_t) s_pFS->csize * (s_pFS->n_fatent - 2);

	const size_t nGroups = (s_nEnd / PageSectors / GroupPages + 1) * sizeof (uint32_t);
	const size_t nBits = (s_pFS->n_fatent / 8 + 8) & ~(size_t) 7;
	const size_t nBuffer = MaxRun * SectorSize;
	const size_t nTables = nBuffer + (MaxAreas + MaxPieces) * sizeof (TRun) + 2 * nBits + nGroups;
	s_pTables = (uint8_t *) CArena::Large ().Allocate (nTables);
	if (s_pTables == 0)
	{
		return "no memory";
	}
	memset (s_pTables, 0, nTables);
	uint8_t *p = s_pTables;
	s_pBuffer = p;			p += nBuffer;
	s_pAreas = (TRun *) p;		p += MaxAreas * sizeof (TRun);
	s_pPieces = (TRun *) p;		p += MaxPieces * sizeof (TRun);
	s_pUsed = p;			p += nBits;
	s_pBlank = p;			p += nBits;
	s_pGroups = (uint32_t *) p;
	s_nAreas = s_nPieces = 0;
	s_nDirty = 0;
	s_bNoRoom = false;
	s_Cut = CutNone;
	memset (&s_Next, 0, sizeof s_Next);
	s_State = Loading;
	if (NewZeroedPage () != ZeroPage)
	{
		GiveUp ();
		return "no memory";
	}
	return 0;
}

void CRAMCard::GiveUp (void)
{
	if (s_State != Loading)
	{
		return;
	}
	s_State = Off;
	for (unsigned i = 0; i < s_nChunks; i++)
	{
		CArena::Large ().Free (s_pChunk[i]);
	}
	s_nChunks = s_nPages = s_nFreePage = s_nFreePages = 0;
	CArena::Large ().Free (s_pTables);
	s_pTables = 0;
}

int CRAMCard::Hold (const char *pPath)
{
	if (s_State != Loading || pPath == 0)
	{
		return -FR_NOT_READY;
	}
	if (*pPath == '\0')
	{
		memset (&s_Next, 0, sizeof s_Next);
		s_Next.bSystem = s_Next.bArea = true;
		return (s_pFS->fsize + s_pFS->database - s_pFS->volbase) / 2;
	}
	DIR Dir;
	FRESULT Result = f_opendir (&Dir, pPath);
	if (Result == FR_OK)
	{
		if (Dir.obj.sclust == 0 && s_pFS->fs_type != FS_FAT16)
		{
			Dir.obj.sclust = s_pFS->dirbase;	// (the root)
		}
		Follow (Dir.obj, Dir.obj.objsize, true);
		f_closedir (&Dir);
		return 0;
	}
	FIL File;
	Result = f_open (&File, pPath, FA_READ);
	if (Result != FR_OK)
	{
		return -Result;
	}
	Follow (File.obj, f_size (&File), false);
	const int nKB = s_Next.nLeft * (uint64_t) s_pFS->csize / 2;
	f_close (&File);
	return nKB;
}

int CRAMCard::HoldStep (unsigned nSectors)
{
	CVolumeLock Lock;
	unsigned nRead = 0;
	for (unsigned i = 0; i < 1000 && nRead < nSectors; i++)
	{
		if (s_State != Loading)			// (the card was changed: disk_initialize)
		{
			return -1;
		}
		if (s_Next.nCount == 0 && !NextRun ())
		{
			return nRead;
		}
		unsigned n = 0;				// (what is here is newer: it was written since)
		while (n < s_Next.nCount && n < MaxRun && n < nSectors - nRead && Held (s_Next.nSector + n) == 0)
		{
			n++;
		}
		if (n > 0)
		{
			if (!DiskCard (false, s_pBuffer, s_Next.nSector, n))
			{
				return -1;
			}
			if (!Store (s_pBuffer, s_Next.nSector, n, false))
			{
				return -2;
			}
			nRead += n;
		}
		else
		{
			while (n < s_Next.nCount && n < 8192 && Held (s_Next.nSector + n) != 0)
			{
				n++;
			}
		}
		s_Next.nSector += n;
		s_Next.nCount -= n;
	}
	return nRead > 0 ? nRead : 1;
}

// ---- Whether it is the card that was loaded: hashes of its FAT and folders, as it has them

static uint64_t Hash (const uint8_t *pData, size_t nBytes, uint64_t h)
{
	const uint64_t *p = (const uint64_t *) pData;
	for (size_t i = 0; i < nBytes / sizeof *p; i++)
	{
		h = (h ^ p[i]) * 0x9E3779B97F4A7C15ull;
		h ^= h >> 29;
	}
	return h;
}

// What is in RAM now is what the card has: the clusters in use there, and the hashes. (A part that is all zeros is
// left out: what a PC writes changes others too)
static void TakeAsCard (void)
{
	for (uint32_t c = 2; c < s_pFS->n_fatent; c++)
	{
		SetBit (s_pUsed, c, InUse (c));
	}
	Kick ();
	s_nPieces = 0;
	for (unsigned i = 0; i < s_nAreas; i++)
	{
		const TRun &A = s_pAreas[i];
		for (uint32_t nAt = 0; nAt < A.nCount && s_nPieces < MaxPieces; nAt += MaxRun)
		{
			TRun Piece = { A.nSector + nAt, A.nCount - nAt < MaxRun ? A.nCount - nAt : MaxRun, 0 };
			bool bAll = true, bZero = true;
			for (unsigned n = 0; n < Piece.nCount && bAll; n++)
			{
				const uint8_t *p = Held (Piece.nSector + n);
				bAll = p != 0;			// (not: a folder that was removed)
				if (bAll)
				{
					bZero = bZero && IsZero (p, SectorSize);
					Piece.nHash = Hash (p, SectorSize, Piece.nHash);
				}
			}
			if (bAll && !bZero)
			{
				s_pPieces[s_nPieces++] = Piece;
			}
		}
	}
	Kick ();
}

static bool Same (void)
{
	for (unsigned i = 0; i < s_nPieces; i++)
	{
		const TRun &P = s_pPieces[i];
		if (   !DiskCard (false, s_pBuffer, P.nSector, P.nCount)
		    || Hash (s_pBuffer, P.nCount * SectorSize, 0) != P.nHash)
		{
			return false;
		}
		Kick ();
	}
	return true;
}

// ---- The journal: sectors that say where the data is for (128 in each), then that data, one after another

struct TJournal						// SD:/data/sync.dat, one sector
{
	uint32_t nMagic, nVersion;
	uint32_t nFirst;				// its first sector
	uint32_t nCount;				// of data
	uint64_t nHash;					// of all of it
	uint8_t Unused[SectorSize - 4 * 4 - 2 * 8];
	uint64_t nCheck;				// of this sector
};
static_assert (sizeof (TJournal) == SectorSize, "one sector");
static const uint32_t Magic = 0x5953444D;		// "MDSY"
static const unsigned PerIndex = SectorSize / sizeof (uint32_t);
static TJournal s_Journal;				// (the main loop's, or a task's that has the volume)

static uint64_t CheckOf (const TJournal &J)
{
	return Hash ((const uint8_t *) &J, sizeof J - sizeof J.nCheck, 1);
}

// One is named in s_Journal, read from nSector: written where it belongs, then no longer named. If not all of it is there
// nothing is written, and it stays: an earlier try may have written a part
enum TReplay { Replayed, CardFailed, Damaged };
// STEPS: 1 the journal read whole, 2 its data where it belongs, 3 its name off; cut after 1: the same again, from 1; retry: only while it is whole (Damaged: never)
// CRITICAL (transaction): half a sync on the card: folders of two times; held by: all of it read and its hash right before any of it is written; its name off last
static TReplay Replay (LBA_t nSector, uint8_t *pBuffer)
{
	const TJournal &J = s_Journal;
	const uint32_t nIndex = (J.nCount + PerIndex - 1) / PerIndex, nAll = nIndex + J.nCount;
	uint64_t nHash = 0;
	for (uint32_t i = 0, n; i < nAll; i += n)
	{
		n = nAll - i < MaxRun ? nAll - i : MaxRun;
		if (!DiskCard (false, pBuffer, J.nFirst + i, n))
		{
			return CardFailed;
		}
		nHash = Hash (pBuffer, n * SectorSize, nHash);
		Kick ();
	}
	if (nHash != J.nHash)
	{
		return Damaged;
	}
	static uint32_t To[PerIndex];
	for (uint32_t i = 0; i < J.nCount;)
	{
		if (i % PerIndex == 0 && !DiskCard (false, To, J.nFirst + i / PerIndex, 1))
		{
			return CardFailed;
		}
		const unsigned nAt = i % PerIndex;
		unsigned n = 1;
		while (n < J.nCount - i && nAt + n < PerIndex && To[nAt + n] == To[nAt] + n)
		{
			n++;
		}
		if (   !DiskCard (false, pBuffer, J.nFirst + nIndex + i, n)
		    || !DiskCard (true, pBuffer, To[nAt], n))
		{
			return CardFailed;
		}
		i += n;
		Kick ();
	}
	memset (&s_Journal, 0, sizeof s_Journal);
	return DiskCard (true, &s_Journal, nSector, 1) ? Replayed : CardFailed;
}

// s_Journal read from nSector: what it is. MarkerDamaged: it named one, but where that is cannot be trusted (or a later
// version's): some of it may be written where it belongs, so it is not taken for nothing
enum TMarker { MarkerNone, MarkerNamed, MarkerDamaged, MarkerUnread };
static TMarker ReadJournal (LBA_t nSector)
{
	if (!DiskCard (false, &s_Journal, nSector, 1))
	{
		return MarkerUnread;
	}
	if (s_Journal.nMagic != Magic)
	{
		return MarkerNone;
	}
	return s_Journal.nVersion == 1 && s_Journal.nCheck == CheckOf (s_Journal) ? MarkerNamed : MarkerDamaged;
}

static LBA_t FileSector (const FIL &rFile)
{
	const FATFS *pFS = rFile.obj.fs;
	return pFS->database + (LBA_t) pFS->csize * (rFile.obj.sclust - 2);
}

// STEPS: 1 a journal looked for, 2 Replay; cut: the next start does it; retry: none in this boot: the card is locked (Unfinished)
CRAMCard::TFinish CRAMCard::Finish (void)
{
	s_bUnfinished = false;
	FIL File;
	const FRESULT Result = f_open (&File, SyncFile, FA_READ);
	if (Result == FR_DISK_ERR)
	{
		s_bUnfinished = true;			// (it is not known whether there is one)
		return Unfinished;
	}
	if (Result != FR_OK)
	{
		return NoSync;
	}
	const LBA_t nSector = f_size (&File) == SectorSize ? FileSector (File) : 0;
	f_close (&File);
	const TMarker Marker = nSector != 0 ? ReadJournal (nSector) : MarkerNone;
	if (Marker == MarkerNone)
	{
		return NoSync;
	}
	if (Marker == MarkerNamed)
	{
		uint32_t *pBuffer = new uint32_t[MaxRun * SectorSize / 4];
		s_bUnfinished = Replay (nSector, (uint8_t *) pBuffer) != Replayed;
		delete [] pBuffer;
	}
	else
	{
		s_bUnfinished = true;
	}
	return s_bUnfinished ? Unfinished : Finished;
}

// STEPS: 1 the journal's file made on the card, 2 what is in RAM taken for the card's, 3 On; cut after 1: an empty journal; retry: the card is used as ever
const char *CRAMCard::LetGo (void)
{
	if (s_State != Loading)
	{
		return "it was changed as it was read";
	}
	if (s_bNoRoom)
	{
		return "no memory";
	}
	s_nSyncSector = 0;
	if (!DiskProtected (Drive))			// (through FatFs, to the card and here)
	{
		(void) f_mkdir (Folder);		// (there already, or the open below says)
		UINT nWritten = 0;
		if (f_open (&s_SyncFile, SyncFile, FA_READ | FA_WRITE | FA_OPEN_ALWAYS) != FR_OK)
		{
			return "SD:/data/sync.dat cannot be made";
		}
		TMarker Marker = MarkerNone;
		if (f_size (&s_SyncFile) != SectorSize)
		{
			memset (&s_Journal, 0, sizeof s_Journal);
			if (   f_truncate (&s_SyncFile) != FR_OK
			    || f_write (&s_SyncFile, &s_Journal, sizeof s_Journal, &nWritten) != FR_OK
			    || f_sync (&s_SyncFile) != FR_OK)
			{
				nWritten = 0;
			}
		}
		else
		{
			CVolumeLock Lock;
			Marker = ReadJournal (FileSector (s_SyncFile));
			nWritten = Marker != MarkerUnread ? SectorSize : 0;
		}
		if (nWritten != SectorSize || Marker != MarkerNone)
		{
			f_close (&s_SyncFile);
			return Marker == MarkerNamed || Marker == MarkerDamaged ? "a sync that was cut could not be finished" : "SD:/data/sync.dat cannot be written";
		}
		s_nSyncSector = FileSector (s_SyncFile);
	}
	bool bOK;
	{
		CVolumeLock Lock;
		bOK = s_State == Loading && !s_bNoRoom;		// (another task may have written meanwhile)
		if (bOK)
		{
			TakeAsCard ();
			for (uint32_t c = 2; c < s_pFS->n_fatent; c++)
			{
				SetBit (s_pBlank, c, !GetBit (s_pUsed, c));
			}
			s_State = On;
		}
	}
	if (bOK)
	{
		return 0;
	}
	if (s_nSyncSector != 0)
	{
		f_close (&s_SyncFile);
	}
	return "it was changed as it was read";
}

// ---- What diskio.cpp asks

int CRAMCard::Read (uint8_t *pData, LBA_t nSector, UINT nCount)
{
	if (nSector >= s_nEnd || nCount > s_nEnd - nSector)
	{
		return s_State == On ? -1 : 0;
	}
	uint8_t nMask;
	for (unsigned n; nCount > 0; nSector += n, nCount -= n, pData += n * SectorSize)
	{
		n = Part (nSector, nCount, &nMask);
		const TEntry *pEntry = Entry (nSector, false);
		if (pEntry != 0 && (pEntry->nValid & nMask) == nMask)
		{
			memcpy (pData, PageAt (pEntry->nPage) + nSector % PageSectors * SectorSize, n * SectorSize);
			continue;
		}
		if (s_State != On)
		{
			return 0;
		}
		for (unsigned i = 0; i < n; i++)
		{
			const uint8_t *p = Held (nSector + i);
			if (p != 0)
			{
				memcpy (pData + i * SectorSize, p, SectorSize);
			}
			else if (IsData (nSector + i) && GetBit (s_pBlank, ClusterOf (nSector + i)))
			{
				memset (pData + i * SectorSize, 0, SectorSize);
			}
			else
			{
				return -1;
			}
		}
	}
	return 1;
}

bool CRAMCard::Write (const uint8_t *pData, LBA_t nSector, UINT nCount)
{
	uint8_t nMask;
	for (unsigned n; nCount > 0; nSector += n, nCount -= n, pData += n * SectorSize)
	{
		n = Part (nSector, nCount, &nMask);
		if (!Store (pData, nSector, n, true))
		{
			return false;
		}
		TEntry *pEntry = Entry (nSector, false);
		s_nDirty += Bits (nMask & ~pEntry->nDirty);
		pEntry->nDirty |= nMask;
	}
	return true;
}

void CRAMCard::Written (const uint8_t *pData, LBA_t nSector, UINT nCount, bool bOK)
{
	if (!bOK || !Store (pData, nSector, nCount, true))
	{
		s_bNoRoom = s_bNoRoom || bOK;
		Forget (nSector, nCount);		// (what the card has is not known, or not here)
	}
}

void CRAMCard::Trim (LBA_t nFirst, LBA_t nLast)
{
	s_nDirty -= Forget (nFirst, nLast - nFirst + 1);
	for (uint32_t c = ClusterOf (nFirst); c <= ClusterOf (nLast); c++)
	{
		SetBit (s_pBlank, c, true);
	}
}

bool CRAMCard::Holds (const FIL &rFile)
{
	if (s_State != On || rFile.obj.fs != s_pFS)
	{
		return true;
	}
	const uint32_t nClusterBytes = s_pFS->csize * SectorSize;
	uint32_t nLeft = (f_size (&rFile) + nClusterBytes - 1) / nClusterBytes;
	for (uint32_t c = rFile.obj.sclust; nLeft > 0 && IsCluster (c); nLeft--)
	{
		if (Held (SectorOf (c)) == 0 && !GetBit (s_pBlank, c))
		{
			return false;
		}
		c = s_pFS->fs_type == FS_EXFAT && rFile.obj.stat == 2 ? c + 1 : FATEntry (c);
	}
	return true;
}

bool CRAMCard::Holds (const char *pPath)
{
	FIL File;
	if (s_State != On || pPath == 0 || f_open (&File, pPath, FA_READ) != FR_OK)
	{
		return true;				// (what is wrong with it, its reader is told)
	}
	const bool bHeld = Holds (File);
	f_close (&File);
	return bHeld;
}

unsigned CRAMCard::GetHeld (void)
{
	return s_State == Off ? 0 : (s_nPages - s_nFreePages) * (PageSize / 1024);
}

unsigned CRAMCard::GetRoom (void)
{
	const uint32_t nPages = s_nChunks * ChunkPages - s_nPages + s_nFreePages;
	return CArena::Large ().GetFree () / 1024 + nPages * (PageSize / 1024);
}

// ---- Sync

// What the card has not, in the card's order: fn (its sector, its data) until one says false
template <class F> static bool EachDirty (F fn)
{
	const uint32_t nGroups = s_nEnd / PageSectors / GroupPages + 1;
	for (uint32_t g = 0; g < nGroups; g++)
	{
		if (s_pGroups[g] == 0)
		{
			continue;
		}
		const TEntry *pEntry = (const TEntry *) PageAt (s_pGroups[g]);
		for (unsigned i = 0; i < GroupPages; i++, pEntry++)
		{
			for (unsigned n = 0; n < PageSectors && pEntry->nDirty >> n != 0; n++)
			{
				if (   (pEntry->nDirty >> n & 1)
				    && !fn (((LBA_t) g * GroupPages + i) * PageSectors + n,
					    PageAt (pEntry->nPage) + n * SectorSize))
				{
					return false;
				}
			}
		}
	}
	return true;
}

// Sectors written in as few commands as they allow
struct CRuns
{
	LBA_t nSector = 0;
	unsigned nCount = 0;
	bool Flush (void)
	{
		const bool bOK = nCount == 0 || DiskCard (true, s_pBuffer, nSector, nCount);
		nCount = 0;
		Kick ();
		return bOK;
	}
	bool Add (LBA_t nTo, const void *pData)
	{
		if ((nCount == MaxRun || nTo != nSector + nCount) && !Flush ())
		{
			return false;
		}
		if (nCount == 0)
		{
			nSector = nTo;
		}
		memcpy (s_pBuffer + nCount++ * SectorSize, pData, SectorSize);
		return true;
	}
};

// On a cluster that is free on the card: whoever reads the card does not see it before the FAT names it
static bool IsNew (LBA_t nSector)
{
	return IsData (nSector) && !GetBit (s_pUsed, ClusterOf (nSector));
}

// It has something that the card has not. Of a file that is open the last clusters may be in no FAT here yet (FatFs
// has that sector in hand), so they look free: a journal put there would be all that the card gets of them
static bool HasDirty (uint32_t nCluster)
{
	const LBA_t nFirst = SectorOf (nCluster);
	uint8_t nMask;
	for (unsigned nAt = 0, n; nAt < s_pFS->csize; nAt += n)
	{
		n = Part (nFirst + nAt, s_pFS->csize - nAt, &nMask);
		const TEntry *pEntry = Entry (nFirst + nAt, false);
		if (pEntry != 0 && (pEntry->nDirty & nMask) != 0)
		{
			return true;
		}
	}
	return false;
}

// So many sectors in one piece that are free on the card and here, or 0
static LBA_t FreePlace (uint32_t nSectors)
{
	const uint32_t nClusters = (nSectors + s_pFS->csize - 1) / s_pFS->csize;
	uint32_t nFound = 0;
	for (uint32_t c = 2; c < s_pFS->n_fatent; c++)
	{
		nFound = GetBit (s_pUsed, c) || InUse (c) || HasDirty (c) ? 0 : nFound + 1;
		if (nFound == nClusters)
		{
			return SectorOf (c - nFound + 1);
		}
	}
	return 0;
}

// STEPS: 1 data on free clusters, 2 the rest to the journal, 3 its name, 4 the rest where it belongs, 5 the name off; cut after 3: Finish does 4 and 5 at the next start; retry: s_Cut says from where, and only on the card that was loaded
static const char *SyncVolume (void)
{
	static const char Failed[] = "the SD card failed as it was written: nothing is lost here, try again";
	// (one taken out and put back fails once)
	if (   !DiskCard (false, s_pBuffer, 0, 1)
	    && !DiskCard (false, s_pBuffer, 0, 1))
	{
		return "the SD card does not answer: nothing is written";
	}
	// A sync that failed as it was written where it belongs: only this card has its journal. (None: the other card, or
	// it was finished though the card said that it failed. Same tells)
	static const char Lost[] = "the last sync is half written, and the SD card has damaged the rest: fetch what you saved over FTP";
	TMarker Marker = MarkerNone;
	if (s_Cut == CutReplay)
	{
		Marker = ReadJournal (s_nSyncSector);
		if (Marker == MarkerUnread)
		{
			return Failed;
		}
		if (Marker == MarkerNamed && s_Journal.nCheck == s_nCutCheck)
		{
			switch (Replay (s_nSyncSector, s_pBuffer))
			{
			case CardFailed:
				return Failed;
			case Damaged:
				return Lost;
			case Replayed:
				break;
			}
		}
	}
	if (!Same ())
	{
		// (a damaged name of a sync: this card, most likely, with a part of it written)
		return Marker == MarkerDamaged ? Lost : "not the SD card that was loaded, or it was changed since: nothing is written";
	}
	// ... or as it was named: nothing was written where it belongs, so the card is as it was
	if (s_Cut == CutTakeBack)
	{
		memset (&s_Journal, 0, sizeof s_Journal);
		if (!DiskCard (true, &s_Journal, s_nSyncSector, 1))
		{
			return Failed;
		}
	}
	s_Cut = CutNone;

	uint32_t nCount = 0;
	EachDirty ([&] (LBA_t n, const uint8_t *) { nCount += !IsNew (n); return true; });
	const uint32_t nIndex = (nCount + PerIndex - 1) / PerIndex;
	const LBA_t nPlace = FreePlace (nIndex + nCount);
	if (nCount > 0 && nPlace == 0)
	{
		return "the SD card is too full for a safe sync: nothing is written";
	}

	// What is new, where it belongs
	CRuns Runs;
	if (   !EachDirty ([&] (LBA_t n, const uint8_t *p) { return !IsNew (n) || Runs.Add (n, p); })
	    || !Runs.Flush ())
	{
		return Failed;
	}
	auto Done = []
	{
		EachDirty ([] (LBA_t n, const uint8_t *) { Entry (n, false)->nDirty = 0; return true; });
		return (const char *) 0;
	};
	if (nCount == 0)				// (a file that is still open: the FAT comes when it is closed)
	{
		return Done ();
	}
	// The rest to the journal: where it is for, and what
	uint64_t nHash = 0;
	static uint32_t To[PerIndex];
	LBA_t nAt = nPlace;
	unsigned nTo = 0;
	auto Put = [&] (const void *p)
	{
		nHash = Hash ((const uint8_t *) p, SectorSize, nHash);
		return Runs.Add (nAt++, p);
	};
	memset (To, 0, sizeof To);
	bool bOK = EachDirty ([&] (LBA_t n, const uint8_t *)
	{
		if (IsNew (n))
		{
			return true;
		}
		To[nTo++] = n;
		if (nTo < PerIndex)
		{
			return true;
		}
		nTo = 0;
		const bool bPut = Put (To);
		memset (To, 0, sizeof To);
		return bPut;
	});
	bOK =    bOK && (nTo == 0 || Put (To))
	      && EachDirty ([&] (LBA_t n, const uint8_t *p) { return IsNew (n) || Put (p); })
	      && Runs.Flush ();
	if (!bOK)
	{
		return Failed;
	}
	// Named: from here on the sync is done, whatever happens
	memset (&s_Journal, 0, sizeof s_Journal);
	s_Journal.nMagic = Magic;
	s_Journal.nVersion = 1;
	s_Journal.nFirst = nPlace;
	s_Journal.nCount = nCount;
	s_Journal.nHash = nHash;
	s_Journal.nCheck = CheckOf (s_Journal);
	s_nCutCheck = s_Journal.nCheck;
	s_Cut = CutTakeBack;
	if (!DiskCard (true, &s_Journal, s_nSyncSector, 1))
	{
		return Failed;
	}
	s_Cut = CutReplay;
	bOK = EachDirty ([&] (LBA_t n, const uint8_t *p) { return IsNew (n) || Runs.Add (n, p); }) && Runs.Flush ();
	TakeAsCard ();
	memset (&s_Journal, 0, sizeof s_Journal);
	if (!bOK || !DiskCard (true, &s_Journal, s_nSyncSector, 1))
	{
		return Failed;
	}
	s_Cut = CutNone;
	return Done ();
}

const char *CRAMCard::Sync (void (*pKick) (void))
{
	if (DiskProtected (Drive))
	{
		return "the SD card is read-only (boot.mode)";
	}
	CVolumeLock Lock;
	if (s_State != On || s_nDirty == 0)
	{
		return 0;
	}
	s_pKick = pKick;
	const char *pWhy = SyncVolume ();
	s_pKick = 0;
	if (pWhy == 0)
	{
		s_nDirty = 0;
	}
	return pWhy;
}
