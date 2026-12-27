//
// probe.h: the Bluetooth chip tried on a real Pi (the console's "ble"), step by step, each said in the log
//
// Not part of any usual kernel: make BLE=1. What it finds out, and what may go wrong: notes/ble.md, The probe.
//
#ifndef _ble_probe_h
#define _ble_probe_h

#include <circle/sched/task.h>
#include <circle/types.h>

class CBTUART;

class CBLEProbe : public CTask
{
public:
	// Only asks the chip what it is (nSteps 1); with its firmware as well (2: pFirmware, a copy is made); and then
	// advertises, takes a connection and plays what comes as if it had come on serial MIDI (3). False: it runs already
	static bool Start (unsigned nSteps, const u8 *pFirmware, unsigned nFirmware);
	static void Stop (void)		{ s_bStop = true; }

	void Run (void) override;

	static CBTUART *GetUART (void)	{ return s_pThis ? s_pThis->m_pUART : 0; }

private:
	CBLEProbe (unsigned nSteps, u8 *pFirmware, unsigned nFirmware);
	~CBLEProbe (void);
	void Steps (void);
	bool Command (u16 nOpcode, const u8 *pParams, unsigned nParams, unsigned nTimeoutMs = 1000);
	bool Ask (void);
	bool Load (void);
	void Serve (void);

	static CBLEProbe *s_pThis;
	static volatile bool s_bStop;

	unsigned m_nSteps;
	u8 *m_pFirmware;
	unsigned m_nFirmware;
	CBTUART *m_pUART;
	u8 m_Answer[260];		// the last event: code, length, ...
};

#endif
