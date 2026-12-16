// The browser build's stand-in for Circle's spin lock: one thread renders
// and takes events (the AudioWorklet), so there is nothing to lock
#ifndef _circle_spinlock_h
#define _circle_spinlock_h
class CSpinLock
{
public:
	CSpinLock (unsigned = 0) {}
	void Acquire (void) {}
	void Release (void) {}
};
#endif
