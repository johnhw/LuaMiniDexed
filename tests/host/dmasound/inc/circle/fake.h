// fake.h: the little of Circle that its DMA sound code needs, for the host:
// the DMA's registers are the test's (dmasound-test.cpp)
#ifndef _fake_h
#define _fake_h
#include <stdint.h>
#include <stddef.h>
#include <string.h>
#include <assert.h>
typedef uint8_t u8; typedef uint16_t u16; typedef uint32_t u32; typedef uint64_t u64;
typedef int8_t s8; typedef int16_t s16; typedef int32_t s32; typedef int64_t s64;
typedef uintptr_t uintptr; typedef int boolean;
#define FALSE 0
#define TRUE 1
#define PACKED __attribute__ ((packed))
#define BIT(n) (1U << (n))
#define ARM_DMA_BASE 0
#define ARM_IRQ_DMA0 16
#define GPU_IO_BASE 0x7E000000
u32 BusAddress (uintptr nAddress);
#define BUS_ADDRESS(a) BusAddress (a)
#define PeripheralEntry()
#define PeripheralExit()
#define DataMemBarrier() __sync_synchronize ()
#define CleanAndInvalidateDataCacheRange(p, n) ((void) (p), (void) (n))
#define HEAP_DMA30 1
#define DMA_CHANNEL_MAX 7
#define DMA_CHANNEL_LITE 0x82
#define DMA_CHANNEL_NONE 0x80
inline void *operator new (size_t n, int) { return ::operator new (n); }
inline void *operator new[] (size_t n, int) { return ::operator new[] (n); }
u32 read32 (uintptr nReg);
void write32 (uintptr nReg, u32 nValue);
static inline int parity32 (unsigned n) { return __builtin_parity (n); }
class CDevice { public: virtual ~CDevice (void) {} };
#define ASSERT_STATIC(e) static_assert (e, #e)
class CSpinLock { public: void Acquire (void) {} void Release (void) {} };
class CTimer { public: static void SimpleusDelay (unsigned) {} };
class CMachineInfo
{
public:
	static CMachineInfo *Get (void) { static CMachineInfo Info; return &Info; }
	unsigned AllocateDMAChannel (unsigned) { return 5; }
	void FreeDMAChannel (unsigned) {}
};
typedef void TIRQHandler (void *pParam);
class CInterruptSystem
{
public:
	void ConnectIRQ (unsigned, TIRQHandler *p, void *q) { pHandler = p; pParam = q; }
	void DisconnectIRQ (unsigned) { pHandler = 0; }
	TIRQHandler *pHandler = 0;
	void *pParam = 0;
};
#endif
