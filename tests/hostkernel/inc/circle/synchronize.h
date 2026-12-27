// synchronize.h: Circle's barriers, caches and interrupt masks, which a program has not
#ifndef _circle_synchronize_h
#define _circle_synchronize_h
#include <circle/macros.h>
#include <circle/types.h>
#define TASK_LEVEL 0
#define IRQ_LEVEL 1
#define FIQ_LEVEL 2
extern "C" {
unsigned CurrentExecutionLevel (void);
void EnterCritical (unsigned nTargetLevel = IRQ_LEVEL);
void LeaveCritical (void);
}
#define EnableIRQs() ((void) 0)
#define DisableIRQs() ((void) 0)
#define EnableFIQs() ((void) 0)
#define DisableFIQs() ((void) 0)
#define DATA_CACHE_LINE_LENGTH_MAX 64
#define DATA_CACHE_LINE_LENGTH_MIN 64
#define CACHE_ALIGN ALIGN (DATA_CACHE_LINE_LENGTH_MAX)
#define CACHE_ALIGN_SIZE(type, num) (((((num)*sizeof (type) - 1) | (DATA_CACHE_LINE_LENGTH_MAX-1)) + 1) / sizeof (type))
#define IS_CACHE_ALIGNED(ptr, size) 1
#define DMA_BUFFER(type, name, num) type name[CACHE_ALIGN_SIZE (type, num)] CACHE_ALIGN
#define InvalidateInstructionCache() ((void) 0)
#define CleanDataCache() ((void) 0)
#define InvalidateDataCacheRange(a, n) ((void) 0)
#define CleanDataCacheRange(a, n) ((void) 0)
#define CleanAndInvalidateDataCacheRange(a, n) ((void) 0)
#define SyncDataAndInstructionCache() ((void) 0)
#define DataSyncBarrier() __sync_synchronize ()
#define DataMemBarrier() __sync_synchronize ()
#define InstructionSyncBarrier() ((void) 0)
#define InstructionMemBarrier() ((void) 0)
#define CompilerBarrier() asm volatile ("" ::: "memory")
#define PeripheralEntry() ((void) 0)
#define PeripheralExit() ((void) 0)
#define WaitForInterrupt() ((void) 0)
#define WaitForEvent() ((void) 0)
#define SendEvent() ((void) 0)
#endif
