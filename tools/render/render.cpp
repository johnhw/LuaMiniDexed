//
// render.cpp: MiniDexed's sound engine on the host, for render.lua.
//
// The TGs are Synth_Dexed with MiniDexed's patches (operator waves and
// all), mixed by volume and pan as CMiniDexed mixes them, then the effects
// by their route (src/core/effects.cpp, the same code as on the Pi), then
// the master volume. No MIDI, no Lua state, no curves: render.lua reads
// the performance with the kernel's own Lua modules, calls the natives
// below that they need, and plays the notes and moves the parameters
// itself. The output is a 16-bit stereo WAV file.
//
// Built as a shared library by render.sh, loaded by render.lua (ffi.load).
//
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdarg.h>
#include <math.h>
#include <vector>
#include "dexed.h"
#include "effects.h"
#include "delayline.h"
#include "fm_op_kernel.h"

// trace.h's, for effects.cpp
volatile unsigned g_nTraceMask = 0;
void TraceWrite (unsigned, const char *, ...) {}

static const unsigned Chunk = 256;		// frames a block, as a Pi's chunk / 2

static unsigned s_nTGs, s_nRate;
// Dexed, with its float output (CToneGenerator's, without its queue)
class CTG : public Dexed
{
public:
	CTG (uint8_t nNotes, uint32_t nRate, int nOver) : Dexed (nNotes, nRate, nOver) {}
	using Dexed::getSamples;
};

static std::vector<CTG *> s_TG;
static AudioStereoMixer<CConfig::AllToneGenerators> *s_pMixer;
static CEffects *s_pEffects;
static std::vector<CDelayLine *> s_Delay;
static std::vector<unsigned> s_nDelay;
static std::vector<float> s_Volume, s_Expression;
static float s_fMaster = 1.0f;
static std::vector<int16_t> s_Out;		// interleaved L, R
static std::vector<double> s_TGSum;		// each TG's sum of squares
static std::vector<float> s_TGPeak;
static double s_MixSum;
static float s_MixPeak;
static unsigned long s_nClipped, s_nFrames;
static float s_Buffer[CConfig::AllToneGenerators][CConfig::MaxChunkSize];
static float s_Last[CConfig::AllToneGenerators][Chunk];	// (r_tg_last)

static unsigned s_nNotes;		// engine.polyphony
static bool Valid (unsigned nTG) { return nTG >= 1 && nTG <= s_nTGs; }	// from 1, as Lua

extern "C" {

// Makes the engine: nTGs TGs of nNotes notes (engine.polyphony; a TG's
// polyphony can be up to CConfig::MaxNotes) at nRate Hz; engine: 0 msfa,
// 1 mki, 2 opl (as engine.type); nOver: engine.oversampling. Returns 0 if
// it cannot.
int r_init (unsigned nTGs, unsigned nNotes, unsigned nRate, unsigned nEngine, unsigned nOver)
{
	if (nTGs < 1 || nTGs > CConfig::AllToneGenerators) return 0;
	if (nNotes < 1 || nNotes > CConfig::MaxNotes) return 0;
	s_nTGs = nTGs;
	s_nNotes = nNotes;
	s_nRate = nRate;
	s_pMixer = new AudioStereoMixer<CConfig::AllToneGenerators> (Chunk);
	s_pEffects = new CEffects ((float32_t) nRate, Chunk);
	for (unsigned i = 0; i < nTGs; i++)
	{
		CTG *pTG = new CTG ((uint8_t) CConfig::MaxNotes, nRate, nOver);
		pTG->setMaxNotes ((uint8_t) nNotes);
		pTG->setEngineType ((uint8_t) nEngine);
		pTG->seedPhase (0x9E3779B9u * (i + 1));	// as CSynthEngine's TGs
		pTG->activate ();
		s_TG.push_back (pTG);
		s_Delay.push_back (new CDelayLine);
		s_Delay.back ()->Allocate (nRate / 5);		// 200 ms, as delay_ms goes
		s_nDelay.push_back (0);
		s_Volume.push_back (100.0f);
		s_Expression.push_back (127.0f);
		s_TGSum.push_back (0.0);
		s_TGPeak.push_back (0.0f);
	}
	return 1;
}

// The natives the voice modules call (src/lua_support/luaapi.h)
unsigned md_tg_count (void) { return s_nTGs; }

unsigned md_voice_byte_max (unsigned nOffset)
{
	static const uint8_t OpMax[21] =
		{ 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 3, 3, 7, 3, 7, 99, 1, 31, 99, 14 };
	static const uint8_t VoiceMax[] =
		{ 99, 99, 99, 99, 99, 99, 99, 99, 127, 7, 1, 99, 99, 99, 99, 1, 5, 7, 48 };	// (algorithm: 33-128 a script's)
	if (nOffset < 126) return OpMax[nOffset % 21];
	if (nOffset < 145) return VoiceMax[nOffset - 126];
	return nOffset < 156 ? 127 : 0;
}

unsigned md_op_ext_max (unsigned nField)
{
	return Dexed::getOpExtMax ((uint8_t) (nField < 256 ? nField : 255));
}

void md_tg_voice_load (unsigned nTG, const uint8_t *pVoice)
{
	if (!Valid (nTG)) return;
	uint8_t Voice[156];
	for (unsigned i = 0; i < 156; i++)
	{
		uint8_t uchMax = (uint8_t) md_voice_byte_max (i);
		Voice[i] = pVoice[i] < uchMax ? pVoice[i] : uchMax;
	}
	s_TG[nTG - 1]->loadVoiceParameters (Voice);
	s_TG[nTG - 1]->resetOpExt ();
	s_TG[nTG - 1]->setOPAll (0b111111);
}

void md_tg_op_ext_set (unsigned nTG, unsigned nOp, const uint8_t *pExt)
{
	if (Valid (nTG) && nOp >= 1 && nOp <= 6) s_TG[nTG - 1]->setOpExt ((uint8_t) (nOp - 1), pExt);
}

void md_tg_op_ext_get (unsigned nTG, unsigned nOp, uint8_t *pExt)
{
	memset (pExt, 0, OP_EXT_SIZE);
	if (Valid (nTG) && nOp >= 1 && nOp <= 6) s_TG[nTG - 1]->getOpExt ((uint8_t) (nOp - 1), pExt);
}

double md_tx81z_freq (const uint8_t *pExt) { return pExt != 0 ? tx81z_freq_value (pExt) : 0.0; }

// Table slots from 1, 0 none (the engine's -1), as on the Pi
int md_wave_table (int nSlot, const float *pAmps, const float *pPhases, unsigned nCount)
{
	if (pAmps == 0 || nSlot < 1 || nSlot > (int) FmOpKernel::TableSlots) return 0;
	nSlot--;
	for (unsigned t = 0; t < s_nTGs; t++)
		if (s_TG[t]->playsTable (nSlot)) return 0;
	return nCount <= (unsigned) FmOpKernel::MaxHarmonics
	       && FmOpKernel::build_table (nSlot, pAmps, pPhases, (int) nCount) ? 1 : 0;
}

unsigned md_wave_table_slots (void) { return FmOpKernel::TableSlots; }

// (the modules' warnings, a wave with no table left say: on the terminal)
void md_log (int nLevel, const char *pMessage) { fprintf (stderr, "%s\n", pMessage); }

void md_tg_op_tables_set (unsigned nTG, unsigned nOp, const int8_t *pSlots, unsigned nCount)
{
	if (!Valid (nTG) || nOp < 1 || nOp > 6) return;
	int8_t Slots[FmTableSeq::Most];
	unsigned n = pSlots == 0 ? 0 : nCount < sizeof Slots ? nCount : sizeof Slots;
	for (unsigned i = 0; i < n; i++) Slots[i] = pSlots[i] > 0 ? pSlots[i] - 1 : -1;
	s_TG[nTG - 1]->setOpTables ((uint8_t) (nOp - 1), Slots, (int) n);
}

unsigned md_tg_op_tables_get (unsigned nTG, unsigned nOp, int8_t *pSlots)
{
	if (!Valid (nTG) || nOp < 1 || nOp > 6) return 0;
	const FmTableSeq *pSeq = s_TG[nTG - 1]->getOpTables ((uint8_t) (nOp - 1));
	for (int i = 0; pSlots != 0 && i < pSeq->n; i++) pSlots[i] = pSeq->slots[i] + 1;
	return pSeq->n;
}

int md_tg_op_table_get (unsigned nTG, unsigned nOp)
{
	return Valid (nTG) && nOp >= 1 && nOp <= 6 ? s_TG[nTG - 1]->getOpTable ((uint8_t) (nOp - 1)) + 1 : 0;
}

void md_tg_op_amount_offset (unsigned nTG, unsigned nOp, int nOffset)
{
	if (Valid (nTG) && nOp >= 1 && nOp <= 6) s_TG[nTG - 1]->setOpAmountOffset ((uint8_t) (nOp - 1), nOffset);
}

void md_tg_op_gain (unsigned nTG, unsigned nOp, int nGain)
{
	if (Valid (nTG) && nOp >= 1 && nOp <= 6) s_TG[nTG - 1]->setOpGain ((uint8_t) (nOp - 1), nGain);
}

// A TG's output in the last block rendered (Chunk frames, before its
// delay line): for tools that look at a TG's envelope
unsigned r_tg_last (unsigned nTG, float *pOut)
{
	if (!Valid (nTG)) return 0;
	memcpy (pOut, s_Last[nTG - 1], Chunk * sizeof (float));
	return Chunk;
}

// A TG setting, by the performance file's name, in its units. Returns 0 for
// a name it does not know.
int r_tg (unsigned nTG, const char *pName, float fValue)
{
	if (!Valid (nTG)) return 0;
	Dexed *pTG = s_TG[nTG - 1];
	unsigned i = nTG - 1;
	int n = (int) lrintf (fValue);
	if (!strcmp (pName, "volume") || !strcmp (pName, "expression"))
	{
		(pName[0] == 'v' ? s_Volume : s_Expression)[i] = fValue;
		pTG->setGain (s_Volume[i] * s_Expression[i] / (127.0f * 127.0f));
	}
	else if (!strcmp (pName, "pan"))
	{
		s_pMixer->pan (i, fValue / 127.0f);
		s_pEffects->SetPan (i, fValue / 127.0f);
	}
	else if (!strcmp (pName, "reverb_send"))	s_pEffects->SetSend (CEffects::BusReverb, i, fValue / 99.0f);
	else if (!strcmp (pName, "delay_send"))		s_pEffects->SetSend (CEffects::BusDelay, i, fValue / 99.0f);
	else if (!strcmp (pName, "delay_ms"))		s_nDelay[i] = (unsigned) lrintf (fValue * s_nRate / 1000.0f);
	else if (!strcmp (pName, "detune"))		pTG->setMasterTune ((int8_t) n);
	else if (!strcmp (pName, "cutoff"))		pTG->setFilterCutoff (fValue / 99.0f);
	else if (!strcmp (pName, "resonance"))		pTG->setFilterResonance (fValue / 99.0f);
	else if (!strcmp (pName, "filter.mode"))	pTG->setFilterMode ((uint8_t) n);
	else if (!strcmp (pName, "filter.drive"))	pTG->setFilterDrive (fValue / 99.0f);
	else if (!strcmp (pName, "filter.output"))	pTG->setFilterOutput ((uint8_t) n);
	else if (!strcmp (pName, "filter.poles"))	pTG->setFilterPoles ((uint8_t) n);
	else if (!strcmp (pName, "overdrive"))		pTG->setOverdrive (fValue);
	else if (!strcmp (pName, "compressor.enabled"))	pTG->setCompressor (n != 0);
	else if (!strcmp (pName, "compressor.pre_gain"))	pTG->setCompressorPreGain_dB (fValue);
	else if (!strcmp (pName, "compressor.threshold"))	pTG->setCompressorThresh_dBFS (fValue);
	else if (!strcmp (pName, "compressor.ratio"))	pTG->setCompressionRatio (fValue);
	else if (!strcmp (pName, "compressor.attack"))	pTG->setCompressorAttack_sec (fValue / 1000.0f);
	else if (!strcmp (pName, "compressor.release"))	pTG->setCompressorRelease_sec (fValue / 1000.0f);
	else if (!strcmp (pName, "mono"))		{ pTG->setMonoMode (n != 0); pTG->doRefreshVoice (); }
	else if (!strcmp (pName, "phase"))		pTG->setPhaseMode ((uint8_t) (n != 0 ? CTG::PhaseSync : CTG::PhaseRandom));
	else if (!strcmp (pName, "polyphony"))		pTG->setMaxNotes ((uint8_t) (n > 0 ? n : s_nNotes));	// 0: engine.polyphony
	else if (!strcmp (pName, "pitch_bend.range"))	pTG->setPitchbendRange ((uint8_t) n);
	else if (!strcmp (pName, "portamento.time"))	pTG->setPortamentoTime ((uint8_t) n);
	else if (!strcmp (pName, "mod_wheel.range"))	pTG->setModWheelRange ((uint8_t) n);
	else if (!strcmp (pName, "mod_wheel.target"))	pTG->setModWheelTarget ((uint8_t) n);	// bits: pitch 1, amplitude 2, EG bias 4
	else if (!strcmp (pName, "aftertouch.range"))	pTG->setAftertouchRange ((uint8_t) n);
	else if (!strcmp (pName, "aftertouch.target"))	pTG->setAftertouchTarget ((uint8_t) n);
	else return 0;
	pTG->ControllersRefresh ();
	return 1;
}

// A controller as received: mod_wheel, aftertouch, sustain (0-127)
int r_control (unsigned nTG, const char *pName, unsigned nValue)
{
	if (!Valid (nTG)) return 0;
	Dexed *pTG = s_TG[nTG - 1];
	if (!strcmp (pName, "mod_wheel"))		pTG->setModWheel ((uint8_t) nValue);
	else if (!strcmp (pName, "aftertouch"))		pTG->setAftertouch ((uint8_t) nValue);
	else if (!strcmp (pName, "sustain"))		pTG->setSustain (nValue >= 64);
	else return 0;
	pTG->ControllersRefresh ();
	return 1;
}

// An effect parameter by its names (effects.h: "reverb", "dattorro",
// "delay", "chorus", "eq"; the parameter's Lua name, or "enabled").
// Returns 0 if there is no such parameter.
int r_fx (const char *pEffect, const char *pParam, float fValue)
{
	for (unsigned e = 0; e < CEffects::EffectUnknown; e++)
	{
		if (strcmp (CEffects::GetName (e), pEffect)) continue;
		for (unsigned p = 0; p < s_pEffects->GetParameterCount (e); p++)
		{
			const TEffectParameter *pInfo = s_pEffects->GetParameterInfo (e, p);
			if (pInfo && !strcmp (pInfo->pName, pParam))
			{
				s_pEffects->SetParameter (e, p, fValue);
				return 1;
			}
		}
	}
	return 0;
}

// sound.master_volume (0..1, squared as CMiniDexed squares it)
void r_master (float fVolume)
{
	fVolume = fVolume < 0.0f ? 0.0f : fVolume > 1.0f ? 1.0f : fVolume;
	s_fMaster = fVolume * fVolume;
}

// A note on (velocity 1-127, its gain 0 to 1) or off (0)
void r_key (unsigned nTG, unsigned nNote, unsigned nVelocity, float fGain)
{
	if (!Valid (nTG) || nNote > 127) return;
	if (nVelocity > 0) s_TG[nTG - 1]->keydown ((uint8_t) nNote, (uint8_t) (nVelocity > 127 ? 127 : nVelocity), fGain);
	else s_TG[nTG - 1]->keyup ((uint8_t) nNote);
}

// Lets the TGs take what was set (a voice load is applied at the next
// block, to the notes then playing: as on the Pi, where the audio runs on
// before any note comes), without output
void r_settle (void)
{
	for (unsigned t = 0; t < s_nTGs; t++) s_TG[t]->getSamples (s_Buffer[t], Chunk);
}

// Renders nFrames more (in whole blocks)
void r_run (unsigned nFrames)
{
	for (unsigned nDone = 0; nDone < nFrames; nDone += Chunk)
	{
		for (unsigned t = 0; t < s_nTGs; t++)
		{
			s_TG[t]->getSamples (s_Buffer[t], Chunk);
			memcpy (s_Last[t], s_Buffer[t], sizeof s_Last[t]);
			CDelayLine &Line = *s_Delay[t];
			for (unsigned i = 0; i < Chunk; i++)
			{
				Line.Write (s_Buffer[t][i]);
				s_Buffer[t][i] = Line.Tap (s_nDelay[t]);
				Line.Advance ();
				float v = s_Buffer[t][i];
				s_TGSum[t] += (double) v * v;
				if (fabsf (v) > s_TGPeak[t]) s_TGPeak[t] = fabsf (v);
			}
		}
		float32_t *pMix[2];
		s_pMixer->getBuffers (pMix);
		s_pMixer->zeroFill ();
		for (unsigned t = 0; t < s_nTGs; t++) s_pMixer->doAddMix (t, s_Buffer[t]);
		s_pEffects->BeginSends (Chunk);
		for (unsigned t = 0; t < s_nTGs; t++) s_pEffects->AddSends (t, s_Buffer[t], s_Buffer[t]);
		s_pEffects->ProcessSteps (pMix[0], pMix[1], Chunk);
		for (unsigned i = 0; i < Chunk; i++)
		{
			for (unsigned c = 0; c < 2; c++)
			{
				float v = pMix[c][i] * s_fMaster;
				s_MixSum += (double) v * v;
				if (fabsf (v) > s_MixPeak) s_MixPeak = fabsf (v);
				if (v > 1.0f) { v = 1.0f; s_nClipped++; }
				if (v < -1.0f) { v = -1.0f; s_nClipped++; }
				s_Out.push_back ((int16_t) lrintf (v * 32767.0f));
			}
		}
		s_nFrames += Chunk;
	}
}

// The levels so far: each TG's RMS and peak (dBFS, before the mix), the
// mix's (after the master volume), and the samples clipped
void r_stats (float *pTGRMS, float *pTGPeak, float *pMix, unsigned long *pClipped)
{
	double n = s_nFrames > 0 ? (double) s_nFrames : 1.0;
	for (unsigned t = 0; t < s_nTGs; t++)
	{
		pTGRMS[t] = (float) (10.0 * log10 (s_TGSum[t] / n + 1e-20));
		pTGPeak[t] = (float) (20.0 * log10 (s_TGPeak[t] + 1e-10));
	}
	pMix[0] = (float) (10.0 * log10 (s_MixSum / (2.0 * n) + 1e-20));
	pMix[1] = (float) (20.0 * log10 (s_MixPeak + 1e-10));
	*pClipped = s_nClipped;
}

// Writes what was rendered as a 16-bit stereo WAV file. 0 if it cannot.
int r_write (const char *pPath)
{
	FILE *f = fopen (pPath, "wb");
	if (!f) return 0;
	uint32_t nData = (uint32_t) (s_Out.size () * 2), nRate = s_nRate, nBytes = s_nRate * 4;
	uint32_t nRIFF = 36 + nData, nFmt = 16;
	uint16_t nPCM = 1, nChannels = 2, nAlign = 4, nBits = 16;
	fwrite ("RIFF", 1, 4, f); fwrite (&nRIFF, 4, 1, f); fwrite ("WAVEfmt ", 1, 8, f);
	fwrite (&nFmt, 4, 1, f); fwrite (&nPCM, 2, 1, f); fwrite (&nChannels, 2, 1, f);
	fwrite (&nRate, 4, 1, f); fwrite (&nBytes, 4, 1, f); fwrite (&nAlign, 2, 1, f);
	fwrite (&nBits, 2, 1, f); fwrite ("data", 1, 4, f); fwrite (&nData, 4, 1, f);
	fwrite (s_Out.data (), 2, s_Out.size (), f);
	return fclose (f) == 0;
}

}	// extern "C"
