//
// minidexed.h
//
// MiniDexed - Dexed FM synthesizer for bare metal Raspberry Pi
// Copyright (C) 2022  The MiniDexed Team
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program.  If not, see <http://www.gnu.org/licenses/>.
//
#ifndef _minidexed_h
#define _minidexed_h

#include "dexedadapter.h"
#include "config.h"
#include "userinterface.h"
#include "sysexfileloader.h"
#include "performanceconfig.h"
#include "midikeyboard.h"
#include "pckeyboard.h"
#include "serialmididevice.h"
#include "perftimer.h"
#include <fatfs/ff.h>
#include <stdint.h>
#include <string>
#include <atomic>
#include <circle/types.h>
#include <circle/interrupt.h>
#include <circle/gpiomanager.h>
#include <circle/i2cmaster.h>
#include <circle/spimaster.h>
#include <circle/multicore.h>
#include <circle/sound/soundbasedevice.h>
#include <circle/sched/scheduler.h>
#include <circle/net/netsubsystem.h>
#include <wlan/bcm4343.h>
#include <wlan/hostap/wpa_supplicant/wpasupplicant.h>
#include "net/mdnspublisher.h"
#include <circle/spinlock.h>
#include "common.h"
#include "luaapi.h"
#include "effect_mixer.hpp"
#include "effect_platervbstereo.h"
#include "udpmididevice.h"
#include "net/ftpdaemon.h"
 
class CMiniDexed
#ifdef ARM_ALLOW_MULTI_CORE
:	public CMultiCoreSupport
#endif
{
public:
	CMiniDexed (CConfig *pConfig, CInterruptSystem *pInterrupt,
		    CGPIOManager *pGPIOManager, CI2CMaster *pI2CMaster, CSPIMaster *pSPIMaster, FATFS *pFileSystem);
	~CMiniDexed (void); // Add destructor

	bool Initialize (void);

	void Process (bool bPlugAndPlayUpdated);

#ifdef ARM_ALLOW_MULTI_CORE
	void Run (unsigned nCore);
#endif

	CSysExFileLoader *GetSysExFileLoader (void);
	unsigned GetToneGenerators (void) const { return m_nToneGenerators; }
	CPerformanceConfig *GetPerformanceConfig (void);
	CUserInterface *GetUserInterface (void) { return &m_UI; }

	void BankSelect    (unsigned nBank, unsigned nTG);
	void BankSelectPerformance    (unsigned nBank);
	void BankSelectMSB (unsigned nBankMSB, unsigned nTG);
	void BankSelectMSBPerformance (unsigned nBankMSB);
	void BankSelectLSB (unsigned nBankLSB, unsigned nTG);
	void BankSelectLSBPerformance (unsigned nBankLSB);
	void ProgramChange (unsigned nProgram, unsigned nTG);
	void ProgramChangePerformance (unsigned nProgram);
	void SetVolume (unsigned nVolume, unsigned nTG);
	void SetExpression (unsigned nExpression, unsigned nTG);
	void SetPan (unsigned nPan, unsigned nTG);			// 0 .. 127
	void SetMasterTune (int nMasterTune, unsigned nTG);		// -99 .. 99
	void SetCutoff (int nCutoff, unsigned nTG);			// 0 .. 99
	void SetResonance (int nResonance, unsigned nTG);		// 0 .. 99
	void SetMIDIChannel (uint8_t uchChannel, unsigned nTG);

	void keyup (int16_t pitch, unsigned nTG);
	void keydown (int16_t pitch, uint8_t velocity, unsigned nTG);

	void setSustain (bool sustain, unsigned nTG);
	void setSostenuto (bool sostenuto, unsigned nTG);
	void setHoldMode(bool holdmode, unsigned nTG);
	void panic (uint8_t value, unsigned nTG);
	void notesOff (uint8_t value, unsigned nTG);
	void setModWheel (uint8_t value, unsigned nTG);
	void setPitchbend (int16_t value, unsigned nTG);
	void ControllersRefresh (unsigned nTG);

	void setFootController (uint8_t value, unsigned nTG);
	void setBreathController (uint8_t value, unsigned nTG);
	void setAftertouch (uint8_t value, unsigned nTG);

	void SetReverbSend (unsigned nReverbSend, unsigned nTG);			// 0 .. 127

	void setMonoMode(uint8_t mono, uint8_t nTG);
	void setPitchbendRange(uint8_t range, uint8_t nTG);
	void setPitchbendStep(uint8_t step, uint8_t nTG);
	void setPortamentoMode(uint8_t mode, uint8_t nTG);
	void setPortamentoGlissando(uint8_t glissando, uint8_t nTG);
	void setPortamentoTime(uint8_t time, uint8_t nTG);
	void setModWheelRange(uint8_t range, uint8_t nTG);
	void setModWheelTarget(uint8_t target, uint8_t nTG);
	void setFootControllerRange(uint8_t range, uint8_t nTG);
	void setFootControllerTarget(uint8_t target, uint8_t nTG);
	void setBreathControllerRange(uint8_t range, uint8_t nTG);
	void setBreathControllerTarget(uint8_t target, uint8_t nTG);
	void setAftertouchRange(uint8_t range, uint8_t nTG);
	void setAftertouchTarget(uint8_t target, uint8_t nTG);
	void loadVoiceParameters(const uint8_t* data, uint8_t nTG);
	void setVoiceDataElement(uint8_t data, uint8_t number, uint8_t nTG);
	void getSysExVoiceDump(uint8_t* dest, uint8_t nTG);
	void setOPMask(uint8_t uchOPMask, uint8_t nTG);

	void setModController (unsigned controller, unsigned parameter, uint8_t value, uint8_t nTG);
	unsigned getModController (unsigned controller, unsigned parameter, uint8_t nTG);

	int16_t checkSystemExclusive(const uint8_t* pMessage, const uint16_t nLength, uint8_t nTG);

	std::string GetPerformanceFileName(unsigned nID);
	std::string GetPerformanceName(unsigned nID);
	unsigned GetLastPerformance();
	unsigned GetPerformanceBank();
	unsigned GetLastPerformanceBank();
	unsigned GetActualPerformanceID();
	void SetActualPerformanceID(unsigned nID);
	unsigned GetActualPerformanceBankID();
	void SetActualPerformanceBankID(unsigned nBankID);
	bool SetNewPerformance(unsigned nID);
	bool SetNewPerformanceBank(unsigned nBankID);
	void SetFirstPerformance(void);
	void DoSetFirstPerformance(void);
	bool SavePerformanceNewFile ();
	
	bool DoSavePerformanceNewFile (void);
	bool DoSetNewPerformance (void);
	bool DoSetNewPerformanceBank (void);
	bool GetPerformanceSelectToLoad(void);

	// For lua/performance.lua (phase H1), see synthapi.cpp
	void SetNoteLimits (unsigned nLow, unsigned nHigh, int nShift, unsigned nTG);
	void LoadPerformanceVoice (const uint8_t *pVoice, unsigned nTG);
	void GetTGPerformance (unsigned nTG, md_tg_perf *pOut);
	void SyncPerformance (unsigned nBank, unsigned nID);

	// For lua/synth.lua (phase H3): the bank and program as stored, and a
	// voice of the C++ voice banks (to check Lua's)
	void StoreTGVoice (unsigned nBank, unsigned nBankMSB, unsigned nProgram, unsigned nTG);
	void GetBankVoice (unsigned nBank, unsigned nVoice, uint8_t *pVoice);

	// With LuaSynth, main.lua loads the voice banks and applies the
	// start-up performance. C++ loads the banks instead when Lua stops or
	// hands the synthesizer back, and applies the performance too if Lua
	// did not start (bApply). Only acts once.
	void TakeOverStartup (bool bApply);

	// For synth.boot() (phase J): a TG's controller as the engine has it
	// (kind 0 pitch bend: range and step; 1 modulation wheel, 2 foot,
	// 3 breath, 4 aftertouch: range, assignment and mode), without the
	// stored parameters, as Initialize() set it
	void SetTGController (unsigned nTG, unsigned nKind, unsigned nRange,
			      unsigned nAssign, unsigned nMode);
	// Tests: the engine's own state of a TG, or (nTG < 0) of the effects
	// and the master volume, as text
	void DumpEngine (int nTG, char *pBuffer, unsigned nSize);
	bool SavePerformance (bool bSaveAsDeault);
	unsigned GetPerformanceSelectChannel (void);
	void SetPerformanceSelectChannel (unsigned uCh);
	bool IsValidPerformance(unsigned nID);
	bool IsValidPerformanceBank(unsigned nBankID);

	// Must match the order in CUIMenu::TParameter
	enum TParameter
	{
		ParameterCompressorEnable,
		ParameterReverbEnable,
		ParameterReverbSize,
		ParameterReverbHighDamp,
		ParameterReverbLowDamp,
		ParameterReverbLowPass,
		ParameterReverbDiffusion,
		ParameterReverbLevel,
		ParameterPerformanceSelectChannel,
		ParameterPerformanceBank,
		ParameterUnknown
	};

	void SetParameter (TParameter Parameter, int nValue);
	int GetParameter (TParameter Parameter);

	std::string GetNewPerformanceDefaultName(void);
	void SetNewPerformanceName(const std::string &Name);
	void SetVoiceName (const std::string &VoiceName, unsigned nTG);
	bool DeletePerformance(unsigned nID);
	bool DoDeletePerformance(void);

	// Must match the order in CUIMenu::TGParameter
	enum TTGParameter
	{
		TGParameterVoiceBank,
		TGParameterVoiceBankMSB,
		TGParameterVoiceBankLSB,
		TGParameterProgram,
		TGParameterVolume,
		TGParameterPan,
		TGParameterMasterTune,
		TGParameterCutoff,
		TGParameterResonance,
		TGParameterMIDIChannel,
		TGParameterReverbSend,
		TGParameterPitchBendRange, 
		TGParameterPitchBendStep,
		TGParameterPortamentoMode,
		TGParameterPortamentoGlissando,
		TGParameterPortamentoTime,
		TGParameterMonoMode,  
				
		TGParameterMWRange,
		TGParameterMWPitch,
		TGParameterMWAmplitude,
		TGParameterMWEGBias,
		
		TGParameterFCRange,
		TGParameterFCPitch,
		TGParameterFCAmplitude,
		TGParameterFCEGBias,
		
		TGParameterBCRange,
		TGParameterBCPitch,
		TGParameterBCAmplitude,
		TGParameterBCEGBias,
		
		TGParameterATRange,
		TGParameterATPitch,
		TGParameterATAmplitude,
		TGParameterATEGBias,
		
		TGParameterUnknown
	};

	void SetTGParameter (TTGParameter Parameter, int nValue, unsigned nTG);
	int GetTGParameter (TTGParameter Parameter, unsigned nTG);

	// access (global or OP-related) parameter of the active voice of a TG
	static const unsigned NoOP = 6;		// for global parameters
	void SetVoiceParameter (uint8_t uchOffset, uint8_t uchValue, unsigned nOP, unsigned nTG);
	uint8_t GetVoiceParameter (uint8_t uchOffset, unsigned nOP, unsigned nTG);

	std::string GetVoiceName (unsigned nTG);

	bool SavePerformance (void);
	bool DoSavePerformance (void);

	void setMasterVolume (float32_t vol);
	void ChangeMasterVolume (int nDelta);
	int GetMasterVolume127() const { float32_t fVolume = nMasterVolume.load (std::memory_order_relaxed); return (int)(fVolume >= 1.0f ? 127 : (fVolume <= 0.0f ? 0 : sqrtf (fVolume) * 127.0f)); }

	bool InitNetwork();
	void UpdateNetwork();

	// The steps of the network bring-up (phase I), used by InitNetwork() and
	// UpdateNetwork() and by lua/net.lua, which decides when to take them.
	// Each is traced ("net"). IP addresses as CIPAddress::Get() (0: none).
	bool NetStart (const char *pType, const char *pHostname, u32 nIP, u32 nMask,
		       u32 nGateway, u32 nDNS, const char *pFirmwarePath,
		       const char *pWPAConfig);	// nIP 0: DHCP
	bool NetRunning (void);			// running, link up or WLAN connected
	u32 NetIPAddress (void);
	void NetStartUDPMIDI (void);
	bool NetStartFTP (const char *pUser, const char *pPassword);
	bool NetPublish (const char *pName, const char *pType, unsigned nPort,
			 const char *pText);	// TXT records separated by '\n'
	void NetUnpublish (const char *pName);
	void NetStartSyslog (u32 nServer, unsigned nPort);
	void NetSetReady (bool bInit, bool bReady);	// C++'s copy of net.lua's state
	void NetTestLink (int nState) { m_nNetTestLink = nState; }	// tests: 0 down, 1 up, -1 real

	// With LuaSynth, lua/net.lua brings the network up. C++ does when Lua did
	// not start or stops: InitNetwork() if Lua has not started it, and
	// UpdateNetwork() from then on.
	void TakeOverNetwork (void);

private:
	int16_t ApplyNoteLimits (int16_t pitch, unsigned nTG);	// returns < 0 to ignore note
	uint8_t m_uchOPMask[CConfig::AllToneGenerators];
	void LoadPerformanceParameters(void); 
	void ProcessSound (void);
	const char* GetNetworkDeviceShortName() const;

#ifdef ARM_ALLOW_MULTI_CORE
	enum TCoreStatus
	{
		CoreStatusInit,
		CoreStatusIdle,
		CoreStatusBusy,
		CoreStatusExit,
		CoreStatusUnknown
	};
#endif

private:
	CConfig *m_pConfig;

	int m_nParameter[ParameterUnknown];			// global (non-TG) parameters
	
	unsigned m_nToneGenerators;
	unsigned m_nPolyphony;

	CDexedAdapter *m_pTG[CConfig::AllToneGenerators];

	unsigned m_nVoiceBankID[CConfig::AllToneGenerators];
	unsigned m_nVoiceBankIDMSB[CConfig::AllToneGenerators];
	unsigned m_nVoiceBankIDPerformance;
	unsigned m_nVoiceBankIDMSBPerformance;
	unsigned m_nProgram[CConfig::AllToneGenerators];
	unsigned m_nVolume[CConfig::AllToneGenerators];
	unsigned m_nExpression[CConfig::AllToneGenerators];
	unsigned m_nPan[CConfig::AllToneGenerators];
	int m_nMasterTune[CConfig::AllToneGenerators];
	int m_nCutoff[CConfig::AllToneGenerators];
	int m_nResonance[CConfig::AllToneGenerators];
	unsigned m_nMIDIChannel[CConfig::AllToneGenerators];
	unsigned m_nPitchBendRange[CConfig::AllToneGenerators];	
	unsigned m_nPitchBendStep[CConfig::AllToneGenerators];	
	unsigned m_nPortamentoMode[CConfig::AllToneGenerators];	
	unsigned m_nPortamentoGlissando[CConfig::AllToneGenerators];	
	unsigned m_nPortamentoTime[CConfig::AllToneGenerators];	
	bool m_bMonoMode[CConfig::AllToneGenerators]; 
				
	unsigned m_nModulationWheelRange[CConfig::AllToneGenerators];
	unsigned m_nModulationWheelTarget[CConfig::AllToneGenerators];
	unsigned m_nFootControlRange[CConfig::AllToneGenerators];
	unsigned m_nFootControlTarget[CConfig::AllToneGenerators];
	unsigned m_nBreathControlRange[CConfig::AllToneGenerators];	
	unsigned m_nBreathControlTarget[CConfig::AllToneGenerators];	
	unsigned m_nAftertouchRange[CConfig::AllToneGenerators];	
	unsigned m_nAftertouchTarget[CConfig::AllToneGenerators];
		
	unsigned m_nNoteLimitLow[CConfig::AllToneGenerators];
	unsigned m_nNoteLimitHigh[CConfig::AllToneGenerators];
	int m_nNoteShift[CConfig::AllToneGenerators];

	unsigned m_nReverbSend[CConfig::AllToneGenerators];
  
	uint8_t m_nRawVoiceData[156]; 
	
	
	std::atomic<float32_t> nMasterVolume;

	CUserInterface m_UI;
	CSysExFileLoader m_SysExFileLoader;
	CPerformanceConfig m_PerformanceConfig;

	CMIDIKeyboard *m_pMIDIKeyboard[CConfig::MaxUSBMIDIDevices];
	CPCKeyboard m_PCKeyboard;
	CSerialMIDIDevice m_SerialMIDI;
	bool m_bUseSerial;
	bool m_bQuadDAC8Chan;

	CSoundBaseDevice *m_pSoundDevice;
	bool m_bChannelsSwapped;
	unsigned m_nQueueSizeFrames;

#ifdef ARM_ALLOW_MULTI_CORE
//	unsigned m_nActiveTGsLog2;
	volatile TCoreStatus m_CoreStatus[CORES];
	volatile unsigned m_nFramesToProcess;
	float32_t m_OutputLevel[CConfig::AllToneGenerators][CConfig::MaxChunkSize];
#endif

	CPerformanceTimer m_GetChunkTimer;
	bool m_bProfileEnabled;

	AudioEffectPlateReverb* reverb;
	AudioStereoMixer<CConfig::AllToneGenerators>* tg_mixer;
	AudioStereoMixer<CConfig::AllToneGenerators>* reverb_send_mixer;

	CSpinLock m_ReverbSpinLock;

	// Network
	CNetSubSystem* m_pNet;
	CNetDevice* m_pNetDevice;
	CBcm4343Device* m_WLAN; // Changed to pointer
	CWPASupplicant* m_WPASupplicant; // Changed to pointer
	bool m_bNetworkReady;
	bool m_bNetworkInit;
	CUDPMIDIDevice* m_UDPMIDI; // Changed to pointer
	CFTPDaemon* m_pFTPDaemon;
	CmDNSPublisher *m_pmDNSPublisher;
	CString m_FTPUser;		// CFTPDaemon keeps the pointers
	CString m_FTPPassword;
	bool m_bLuaNetwork;		// lua/net.lua brings the network up
	int m_nNetTestLink;		// NetRunning() forced by a test, -1 if not

	bool m_bSavePerformance;
	bool m_bSavePerformanceNewFile;
	bool m_bSetNewPerformance;
	unsigned m_nSetNewPerformanceID;	
	bool m_bSetNewPerformanceBank;
	unsigned m_nSetNewPerformanceBankID;	
	bool m_bSetFirstPerformance;
	bool	m_bDeletePerformance;
	unsigned m_nDeletePerformanceID;
	bool m_bLoadPerformanceBusy;
	bool m_bLoadPerformanceBankBusy;
	bool m_bSaveAsDeault;

	// While Lua owns the performances (device "perf" routed), requests
	// are queued for lua/performance.lua. Returns true if one was.
	bool ForwardPerformance (unsigned nOp, unsigned nValue);
	unsigned m_nPerfDevice;

	void LoadVoiceBanks (void);
	void ApplyStartupPerformance (void);
	void ApplyGlobalDefaults (void);	// not with LuaSynth: synth.boot()
	void ApplyTGDefaults (unsigned nTG);
	bool m_bLuaStartup;		// banks and start-up performance left to Lua
	bool m_bStartupPerformanceOK;	// the start-up performance was read
};

#endif
