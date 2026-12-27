//
// diskio.h
//
// The disk functions that FatFs asks the application for (fatfs/diskio.h: disk_read, disk_write and the
// rest), over Circle's devices: "SD:" is emmc1, "USB:" umsd1. FatFs calls them, under its lock of the volume,
// and so may who has a sector of its own on the card (CBootGuard). All on core 0, in any task. Besides
// what Circle's own diskio.cpp does, which is not in the kernel:
//
//   a cache     of 1024 single sectors, those FatFs reads one at a time (folders, the FAT, the ends of files),
//               written through. Of a drive read in order, eight sectors at once are read into it
//   a card put  back after a PC wrote to it: after an error, the card is compared with the cache, and
//               if it is not the same FatFs mounts it again, or the next save would damage it
//   a lock      (DiskProtect) and whether the card is busy (DiskCardBusy)
//
//   the card in RAM  (ramcard.h): asked first, and once it is on nothing goes to the card but a sync
//
// This file is part of MiniDexed (GPL v3 or later).
//
#ifndef _diskio_h
#define _diskio_h

// A volume nothing writes to: FatFs refuses, before it changes anything, what would (FR_WRITE_PROTECTED). The
// card's driver has a lock of its own, for who goes round FatFs (CEMMCDevice::SetReadOnly; CBootMode sets both)
void DiskProtect (unsigned nDrive, bool bOn);
bool DiskProtected (unsigned nDrive);

// Sectors of the SD card itself, word aligned, past all of the above (CRAMCard, which has its lock)
bool DiskCard (bool bWrite, void *pData, unsigned nSector, unsigned nCount);

// A task is in a read or a write of the SD card, which may pause for 2.5 s in one: who can wait, waits
bool DiskCardBusy (void);

#endif
