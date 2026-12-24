// Circle's, for tests/host/xhci: the controller works while the task waits
#pragma once
void ControllerRun ();
class CScheduler { public: static CScheduler *Get () { static CScheduler S; return &S; } void Yield () { ControllerRun (); } };
