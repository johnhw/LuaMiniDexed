// Host stand-in for Circle's synchronize.h (tests/host/tgqueue: one thread)
#pragma once
static inline void EnterCritical (void) {}
static inline void LeaveCritical (void) {}
static inline void DataMemBarrier (void) {}
