// Circle's barrier and critical sections, as ThreadSanitizer understands them (tests/host/races: model.cpp)
#pragma once
#include "model.h"
#define TASK_LEVEL	0
#define IRQ_LEVEL	1
#define DataMemBarrier()	Model::Fence ()
#define DataSyncBarrier()	Model::Fence ()
static inline void EnterCritical (unsigned = IRQ_LEVEL)	{ Model::EnterCritical (); }
static inline void LeaveCritical (void)			{ Model::LeaveCritical (); }

#define DATA_CACHE_LINE_LENGTH_MIN	64
#define DATA_CACHE_LINE_LENGTH_MAX	64
#define DMA_BUFFER(type, name, num)	alignas (64) type name[(((num) * sizeof (type) - 1) | 63) + 1]
