//
// filetask.h
//
// Files read and written beside the main loop: a task on core 0 does what Lua's jobs want of a card (lua/files.lua), and the
// boot guard, so that notes are played while the card pauses. One piece of work at a time (support/filework.h says who
// touches what); the task steps aside while Lua itself is at work with files, as FTP's does (CFTPWorker::CWithCard).
//
// This file is part of MiniDexed (GPL v3 or later).
//
#ifndef _filetask_h
#define _filetask_h

class CFileTask
{
public:
	// pCall is called once, from the task: a write that C++ wants done soon, and that nobody waits for. In the
	// place of one that still waits (the main loop's only)
	static void Call (void (*pCall) (void));

	// Lua ends, or starts again: what it asked for is done to its end, and the result dropped
	static void Finish (void);

	// A step of what there is to do. False: nothing (the task's; the host kernel's main loop, which has no tasks)
	static bool Step (void);
};

#endif
