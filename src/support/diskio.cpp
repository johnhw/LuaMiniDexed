//
// diskio.cpp
//
// See diskio.h. From Circle's addon/fatfs/diskio.cpp (by R. Stange <rsta2@o2online.de>, GPL v3 or later),
// which is from FatFs's skeleton ((C) ChaN, 2019). A change of theirs is taken over by hand.
//
// This file is part of MiniDexed (GPL v3 or later).
//
#include "diskio.h"
#include "ramcard.h"
#include <fatfs/ff.h>
#include <fatfs/diskio.h>
#include <circle/device.h>
#include <circle/devicenameservice.h>
#include <circle/types.h>
#include <circle/util.h>
#include <assert.h>

#if FF_MIN_SS != FF_MAX_SS
	#error FF_MIN_SS != FF_MAX_SS is not supported!
#endif
static const unsigned SectorSize = FF_MIN_SS;

static const unsigned AheadSectors = 8;	// so many sectors at once take three times as long as one on a Pi 4
static const BYTE CardDrive = 0;	// the first of:

static const char *const DeviceNames[] =	// (as FF_VOLUME_STRS)
	{ "emmc1", "emmc2", "umsd1", "umsd2", "umsd3", "ufd1", "nvme1" };
static_assert (sizeof DeviceNames / sizeof DeviceNames[0] == FF_VOLUMES, "a device for each volume");

struct TVolume
{
	CDevice *pDevice;		// 0: not there, or not mounted
	u8 *pBuffer;			// for a transfer that is not word aligned. One a volume, as each has
	unsigned nBufferSize;		// its own lock: another task may be in a transfer with another
	bool bNoAhead;			// it failed: a bad sector near by would hold up each read of the good ones
	volatile bool bProtected;	// SHARED: the boot sets it, any task that writes reads it; guard: atomic
	u32 Ahead[AheadSectors * SectorSize / 4];
};
// SHARED: the tasks in a volume, each under its own lock; and the drive's removal, in the main loop; guard: volume lock + no yield
static TVolume s_Volume[FF_VOLUMES];

// SHARED: the tasks in the SD card's volume; guard: volume lock
static bool s_bCardFailed = false;		// an access to it did (CardChanged)

static volatile unsigned s_nInCard = 0;		// SHARED: the tasks in a transfer with it, counted; guard: no yield

void DiskProtect (unsigned nDrive, bool bOn)
{
	if (nDrive < FF_VOLUMES)
	{
		s_Volume[nDrive].bProtected = bOn;
	}
}

bool DiskProtected (unsigned nDrive)
{
	return nDrive < FF_VOLUMES && s_Volume[nDrive].bProtected;
}

bool DiskCardBusy (void)
{
	return s_nInCard != 0;
}

// ---- The cache. Each sector read from a card takes about 0.23 ms on a Pi 4, and every file opened looks its
// path up again, folder by folder from the root. Direct mapped (the sector modulo CacheSectors)

static const unsigned CacheSectors = 1024;

static u8 *s_pCache = 0;			// their data
// SHARED: every volume's tasks: another drive's sector may take a place while one waits, so an entry is looked at again after a transfer; guard: no yield
static struct TCached
{
	LBA_t nSector;
	BYTE nDrive;
	bool bValid;
}
s_Cached[CacheSectors];

static u8 *CacheData (unsigned i)
{
	return s_pCache + i * SectorSize;
}

static void CacheForget (BYTE nDrive)
{
	for (TCached &Cached : s_Cached)
	{
		if (Cached.nDrive == nDrive)
		{
			Cached.bValid = false;
		}
	}
}

// The entry of a sector, or -1
static int CacheFind (BYTE nDrive, LBA_t nSector)
{
	const unsigned i = nSector % CacheSectors;
	return s_Cached[i].bValid && s_Cached[i].nSector == nSector && s_Cached[i].nDrive == nDrive ? (int) i : -1;
}

static void CacheStore (BYTE nDrive, LBA_t nSector, const BYTE *pData)
{
	if (s_pCache == 0)
	{
		s_pCache = new u8[CacheSectors * SectorSize];
		if (s_pCache == 0)
		{
			return;
		}
	}
	const unsigned i = nSector % CacheSectors;
	memcpy (CacheData (i), pData, SectorSize);
	s_Cached[i] = { nSector, nDrive, true };
}

// ---- A transfer, word aligned

// The most bytes that the SD card's driver takes at once (0: any). A Pi 3's and Zero 2's (USE_SDHOST, tools/build.sh) refuses
// more (max_req_size, sdhost.cpp), and a recording is written 2 MB at a time (recording.h)
#if RASPPI == 3
static const size_t CardMost = 512 * 1024;
#else
static const size_t CardMost = 0;
#endif

static bool Transfer (BYTE nDrive, bool bWrite, void *pData, LBA_t nSector, UINT nCount)
{
	CDevice *pDevice = s_Volume[nDrive].pDevice;
	if (pDevice == 0)
	{
		return false;			// (it went as the last transfer failed)
	}
	const size_t nSize = nCount * SectorSize;
	const bool bCard = nDrive == CardDrive;

	if (bCard) s_nInCard = s_nInCard + 1;
	bool bOK = true;
	for (size_t nAt = 0; bOK && nAt < nSize;)
	{
		size_t n = nSize - nAt;
		if (bCard && CardMost != 0 && n > CardMost)
		{
			n = CardMost;
		}
		u8 *p = (u8 *) pData + nAt;
		pDevice->Seek ((u64) nSector * SectorSize + nAt);	// (a transfer does not move it)
		bOK = (bWrite ? pDevice->Write (p, n) : pDevice->Read (p, n)) >= 0;
		nAt += n;
	}
	if (bCard) s_nInCard = s_nInCard - 1;

	if (!bOK && bCard)
	{
		s_bCardFailed = true;
	}
	return bOK;
}

bool DiskCard (bool bWrite, void *pData, unsigned nSector, unsigned nCount)
{
	return Transfer (CardDrive, bWrite, pData, nSector, nCount);
}

// The caller's buffer if it is word aligned, else the volume's
static u8 *Aligned (TVolume &Volume, const BYTE *pData, UINT nCount)
{
	if (((uintptr) pData & 3) == 0)
	{
		return (u8 *) pData;
	}
	const unsigned nSize = nCount * SectorSize;
	if (Volume.nBufferSize < nSize)
	{
		delete [] Volume.pBuffer;
		Volume.pBuffer = new u8[nSize];
		assert (Volume.pBuffer != 0);
		Volume.nBufferSize = nSize;
	}
	return Volume.pBuffer;
}

// A few sectors: from the cache; or, if the one before them is in it (a folder, a file read in order), read
// with those after them. False: to be read as asked for
// CRITICAL (race): an old sector written over a new one: the card's files are lost; held by: the volume's lock; an entry looked for again after each transfer
static bool CacheRead (BYTE nDrive, BYTE *pData, LBA_t nSector, UINT nCount)
{
	UINT n = 0;
	while (n < nCount && CacheFind (nDrive, nSector + n) >= 0)
	{
		n++;
	}
	if (n == nCount)
	{
		for (n = 0; n < nCount; n++)
		{
			memcpy (pData + n * SectorSize, CacheData (CacheFind (nDrive, nSector + n)), SectorSize);
		}
		return true;
	}

	TVolume &Volume = s_Volume[nDrive];
	if (Volume.bNoAhead || CacheFind (nDrive, nSector - 1) < 0)
	{
		return false;
	}
	if (!Transfer (nDrive, false, Volume.Ahead, nSector, AheadSectors))
	{
		Volume.bNoAhead = true;
		return false;
	}
	const BYTE *pAhead = (const BYTE *) Volume.Ahead;
	for (n = 0; n < AheadSectors; n++)
	{
		CacheStore (nDrive, nSector + n, pAhead + n * SectorSize);
	}
	memcpy (pData, pAhead, nCount * SectorSize);
	return true;
}

// ---- What FatFs calls (fatfs/diskio.h)

// After an access to the card failed, it may be back from a computer that wrote to it. FatFs would go on with
// the FAT and the folders as they were, and the next save write those over the new ones. The cache has what
// was read or written last: if a sector of it is not as the card has it, FatFs is to mount the volume again
// (what is open fails). After an error only, all goes on as it was. (The volume is locked)
// CRITICAL (transaction): another card written with this one's folders; held by: one that came back changed is refused until it is mounted
static bool CardChanged (void)
{
	if (!s_bCardFailed)
	{
		return false;
	}

	static u32 Sector[SectorSize / 4];
	for (unsigned i = 0; i < CacheSectors; i++)
	{
		if (!s_Cached[i].bValid || s_Cached[i].nDrive != CardDrive)
		{
			continue;
		}
		const LBA_t nSector = s_Cached[i].nSector;
		if (   !Transfer (CardDrive, false, Sector, nSector, 1)
		    // (as this waited, another drive's sector may have taken its place)
		    || (CacheFind (CardDrive, nSector) == (int) i && memcmp (Sector, CacheData (i), SectorSize) != 0))
		{
			return true;		// (until disk_initialize)
		}
	}
	s_bCardFailed = false;
	return false;
}

DSTATUS disk_status (BYTE nDrive)
{
	if (nDrive == CardDrive && CRAMCard::IsOn ())
	{
		return 0;
	}
	if (nDrive >= FF_VOLUMES || s_Volume[nDrive].pDevice == 0 || (nDrive == CardDrive && CardChanged ()))
	{
		return STA_NOINIT;
	}
	return s_Volume[nDrive].bProtected ? STA_PROTECT : 0;
}

static void Removed (CDevice *, void *pContext)
{
	TVolume *pVolume = (TVolume *) pContext;
	pVolume->pDevice = 0;
	CacheForget (pVolume - s_Volume);
}

static CDevice *FindDevice (BYTE nDrive)
{
	return CDeviceNameService::Get ()->GetDevice (DeviceNames[nDrive], TRUE);
}

DSTATUS disk_initialize (BYTE nDrive)
{
	if (nDrive >= FF_VOLUMES)
	{
		return STA_NOINIT;
	}

	if (nDrive == CardDrive && CRAMCard::IsOn ())
	{
		return 0;
	}

	TVolume &Volume = s_Volume[nDrive];
	CacheForget (nDrive);		// (another card, perhaps)
	Volume.bNoAhead = false;
	if (nDrive == CardDrive)
	{
		CRAMCard::GiveUp ();
		s_bCardFailed = false;
	}
	Volume.pDevice = FindDevice (nDrive);
	if (Volume.pDevice == 0)
	{
		return STA_NOINIT;
	}
	Volume.pDevice->RegisterRemovedHandler (Removed, &Volume);
	return Volume.bProtected ? STA_PROTECT : 0;
}

DRESULT disk_read (BYTE nDrive, BYTE *pData, LBA_t nSector, UINT nCount)
{
	if (nDrive >= FF_VOLUMES)
	{
		return RES_PARERR;
	}
	if (nDrive == CardDrive && CRAMCard::GetState () != CRAMCard::Off)
	{
		const int nHere = CRAMCard::Read (pData, nSector, nCount);
		if (nHere != 0)
		{
			return nHere > 0 ? RES_OK : RES_ERROR;
		}
	}
	TVolume &Volume = s_Volume[nDrive];
	if (Volume.pDevice == 0)
	{
		return RES_NOTRDY;
	}
	if (nCount < AheadSectors && CacheRead (nDrive, pData, nSector, nCount))
	{
		return RES_OK;
	}

	u8 *pBuffer = Aligned (Volume, pData, nCount);
	if (!Transfer (nDrive, false, pBuffer, nSector, nCount))
	{
		return RES_ERROR;
	}
	if (pBuffer != pData)
	{
		memcpy (pData, pBuffer, nCount * SectorSize);
	}
	if (nCount == 1)
	{
		CacheStore (nDrive, nSector, pData);
	}
	return RES_OK;
}

// CRITICAL (transaction): what a locked card was to keep is written to it, or a write said done that is not; held by: the card in RAM and bProtected looked at first; the cache has only what the device took
DRESULT disk_write (BYTE nDrive, const BYTE *pData, LBA_t nSector, UINT nCount)
{
	if (nDrive >= FF_VOLUMES)
	{
		return RES_PARERR;
	}
	if (nDrive == CardDrive && CRAMCard::IsOn ())
	{
		return CRAMCard::Write (pData, nSector, nCount) ? RES_OK : RES_ERROR;
	}
	TVolume &Volume = s_Volume[nDrive];
	if (Volume.bProtected)
	{
		return RES_WRPRT;
	}
	if (Volume.pDevice == 0)
	{
		return RES_NOTRDY;
	}

	u8 *pBuffer = Aligned (Volume, pData, nCount);
	if (pBuffer != pData)
	{
		memcpy (pBuffer, pData, nCount * SectorSize);
	}
	const bool bOK = Transfer (nDrive, true, pBuffer, nSector, nCount);
	if (nDrive == CardDrive && CRAMCard::GetState () == CRAMCard::Loading)
	{
		CRAMCard::Written (pData, nSector, nCount, bOK);
	}

	// The sectors cached: as written, or forgotten (as they are is not known)
	for (UINT n = 0; n < nCount; n++)
	{
		const int i = CacheFind (nDrive, nSector + n);
		if (i >= 0 && bOK)
		{
			memcpy (CacheData (i), pData + n * SectorSize, SectorSize);
		}
		else if (i >= 0)
		{
			s_Cached[i].bValid = false;
		}
	}
	return bOK ? RES_OK : RES_ERROR;
}

DRESULT disk_ioctl (BYTE nDrive, BYTE nCommand, void *pData)
{
	if (nCommand == GET_SECTOR_SIZE)
	{
		*(WORD *) pData = SectorSize;
		return RES_OK;
	}
	if (nDrive == CardDrive && CRAMCard::GetState () != CRAMCard::Off && nCommand == CTRL_TRIM)
	{
		const LBA_t *pRange = (const LBA_t *) pData;
		CRAMCard::Trim (pRange[0], pRange[1]);
		return RES_OK;
	}
	if (nDrive == CardDrive && CRAMCard::IsOn () && nCommand == CTRL_SYNC)
	{
		return RES_OK;
	}
	if (nDrive >= FF_VOLUMES || (nCommand != GET_SECTOR_COUNT && nCommand != CTRL_SYNC))
	{
		return RES_PARERR;
	}
	CDevice *pDevice = FindDevice (nDrive);
	if (pDevice == 0)
	{
		return RES_NOTRDY;
	}

	if (nCommand == CTRL_SYNC)
	{
		pDevice->IOCtl (DEVICE_IOCTL_SYNC, 0);		// (fails if the device has none)
		return RES_OK;
	}
	const u64 nSize = pDevice->GetSize ();
	if (nSize == (u64) -1)
	{
		return RES_PARERR;
	}
	*(LBA_t *) pData = (LBA_t) (nSize / SectorSize);
	return RES_OK;
}
