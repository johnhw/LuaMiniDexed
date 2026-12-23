// The host's stand-in for Circle's barriers (tests/host/recorder)
#ifndef _circle_synchronize_h
#define _circle_synchronize_h
#define DataMemBarrier() __sync_synchronize ()
#endif
