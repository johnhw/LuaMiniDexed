// The browser build's stand-in for Circle's barriers (one thread)
#ifndef _circle_synchronize_h
#define _circle_synchronize_h
static inline void DataMemBarrier (void) {}
static inline void EnterCritical (unsigned = 0) {}
static inline void LeaveCritical (void) {}
#endif
