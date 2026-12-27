//
// driftresampler.h
//
// A second sound output's drift: the synth runs to the first output's
// clock (the DAC's), and a second (HDMI, a USB audio interface) runs to
// its own, a few parts per million away. Its samples go through this: a cubic (Catmull-Rom)
// resampler whose rate follows the second output's queue, kept near a
// target fill by a slow PI loop on its average. The first output's
// samples are not touched (notes/hdmi.md).
//
// Header only, no Circle: tests/host/sound/drift-test.cpp runs it
// against simulated clocks.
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
#ifndef _driftresampler_h
#define _driftresampler_h

class CDriftResampler
{
public:
	static const unsigned Channels = 2;

	// The output's sizes, in frames. It takes nTake at a time (HDMI's DMA:
	// DMAFrames, one IEC958 block). For writes of nWriteFrames, the fill
	// kept is one of those and as many frames as a write may come late (its
	// own length, at full load; at least DMAFrames), and the
	// queue twice what it holds after a write (the loop's swings)
	static const unsigned DMAFrames = 192;
	static constexpr unsigned TargetFrames (unsigned nWriteFrames, unsigned nTake = DMAFrames)
	{
		return nTake + (nWriteFrames > DMAFrames ? nWriteFrames : DMAFrames);
	}
	static constexpr unsigned QueueFrames (unsigned nWriteFrames, unsigned nTake = DMAFrames)
	{
		return 2 * (TargetFrames (nWriteFrames, nTake) + nWriteFrames);
	}

	// What the loop sees: the frames still to play, those queued (nFill)
	// and what is left of those taken last, nPlayed frames ago
	// (smooth, where the queue alone steps)
	static constexpr unsigned SmoothFill (unsigned nFill, unsigned nPlayed, unsigned nTake = DMAFrames)
	{
		return nFill + nTake - (nPlayed < nTake ? nPlayed : nTake);
	}

	// The loop. The fill's error e (frames) follows
	//	e'' = -Rate (Kp e' + Ki Calls e)
	// (Calls: Process's a second at LoopFrames a call, 375): critically
	// damped (zeta 1) at omega 0.05 rad/s, settling in about a minute, slow
	// enough that the fill's steps (the DMA takes DMAFrames at a time),
	// averaged over about a second, move the rate by only some 10 ppm.
	// Smoothing and Ki act once a call: Process scales them by its frames /
	// LoopFrames, so the loop is the same in time for any write's length.
	// MaxAdjust is the most it corrects: 1000 ppm, far past any two clocks'
	// difference. (tests/host/sound/drift-test.cpp: +-150 ppm, never dry
	// once settled.)
	static const unsigned LoopFrames = 128;
	static constexpr double Smoothing = 0.0027;
	static constexpr double Kp = 2.1e-6;
	static constexpr double Ki = 1.4e-10;
	static constexpr double MaxAdjust = 1.0e-3;

	CDriftResampler (void) { Reset (0); }

	// At the start: the fill to keep (TargetFrames ()), and nothing learnt
	void Reset (unsigned nTargetFrames)
	{
		m_nTarget = nTargetFrames;
		for (unsigned i = 0; i < 3 * Channels; i++)
		{
			m_History[i] = 0.0f;
		}
		m_fPos = 1.0;
		m_fFillAvg = nTargetFrames;
		m_fIntegral = 0.0;
		m_fAdjust = 0.0;
		m_nDry = 0;
		m_bPrimed = false;
	}

	// Before Process: the silence to write first if the queue is empty, up
	// to the target (0: none needed): at the first write (the queue's
	// priming), and when it ran dry (the main loop stalled: a dry spell,
	// counted). The rate learnt is kept.
	unsigned Refill (unsigned nFill)
	{
		if (nFill > 0)
		{
			return 0;
		}
		if (m_bPrimed)
		{
			m_nDry++;
		}
		m_bPrimed = true;
		// the silence reads as too full: the average starts again, and the
		// integral takes the correction now (as it was, not wound further
		// the wrong way at each dry spell)
		m_fIntegral = m_fAdjust;
		m_fFillAvg = m_nTarget;
		return m_nTarget;
	}
	unsigned DrySpells (void) const { return m_nDry; }

	// The most output frames nIn input frames make (at the fastest rate)
	static constexpr unsigned MaxOut (unsigned nIn)
	{
		return nIn + 3 + (unsigned) (nIn * MaxAdjust);
	}

	// The output frames for nIn input frames (interleaved), at most nMaxOut
	// (MaxOut (nIn): fewer would lose the input's place); nFill: the frames
	// in the output's queue now, before these
	unsigned Process (const float *pIn, unsigned nIn, float *pOut, unsigned nMaxOut,
			  unsigned nFill)
	{
		// the loop: too full, read the input faster (fewer frames out)
		double fCalls = (double) nIn / LoopFrames;	// (this call, in loop calls)
		m_fFillAvg += (nFill - m_fFillAvg) * Smoothing * fCalls;
		double fError = m_fFillAvg - m_nTarget;
		m_fIntegral = Clamp (m_fIntegral + Ki * fCalls * fError, MaxAdjust);
		m_fAdjust = Clamp (Kp * fError + m_fIntegral, MaxAdjust);
		double fStep = 1.0 + m_fAdjust;

		// B[k]: the 3 frames kept, then the input's; between B[i] and
		// B[i+1] needs B[i-1] and B[i+2], so i <= nIn
		unsigned nOut = 0;
		while (nOut < nMaxOut)
		{
			unsigned i = (unsigned) m_fPos;
			if (i > nIn)
			{
				break;
			}
			float t = (float) (m_fPos - i);
			for (unsigned c = 0; c < Channels; c++)
			{
				float x0 = Frame (pIn, i - 1, c), x1 = Frame (pIn, i, c);
				float x2 = Frame (pIn, i + 1, c), x3 = Frame (pIn, i + 2, c);
				float a = -0.5f * x0 + 1.5f * x1 - 1.5f * x2 + 0.5f * x3;
				float b = x0 - 2.5f * x1 + 2.0f * x2 - 0.5f * x3;
				float d = -0.5f * x0 + 0.5f * x2;
				*pOut++ = ((a * t + b) * t + d) * t + x1;
			}
			nOut++;
			m_fPos += fStep;
		}

		// the last 3 frames kept for the next (through a copy: with nIn
		// under 3, Frame reads some of them from m_History itself)
		float Kept[3 * Channels];
		for (unsigned k = 0; k < 3; k++)
		{
			for (unsigned c = 0; c < Channels; c++)
			{
				Kept[k * Channels + c] = Frame (pIn, nIn + k, c);
			}
		}
		for (unsigned i = 0; i < 3 * Channels; i++)
		{
			m_History[i] = Kept[i];
		}
		m_fPos -= nIn;
		if (m_fPos < 1.0)		// (nMaxOut below MaxOut (nIn): the rest dropped)
		{
			m_fPos = 1.0;
		}

		return nOut;
	}

	// the correction, in parts per million (> 0: the output runs slow)
	int AdjustPPM (void) const { return (int) (m_fAdjust * 1.0e6 + (m_fAdjust < 0 ? -0.5 : 0.5)); }
	double Adjust (void) const { return m_fAdjust; }
	unsigned FillAverage (void) const { return (unsigned) (m_fFillAvg + 0.5); }

private:
	float Frame (const float *pIn, unsigned k, unsigned c) const
	{
		return k < 3 ? m_History[k * Channels + c] : pIn[(k - 3) * Channels + c];
	}

	static double Clamp (double v, double m) { return v > m ? m : v < -m ? -m : v; }

private:
	unsigned m_nTarget;
	float m_History[3 * Channels];
	double m_fPos;
	double m_fFillAvg;
	double m_fIntegral;
	double m_fAdjust;
	unsigned m_nDry;			// dry spells (Refill's, after the priming)
	bool m_bPrimed;			// Refill has filled the queue once
};

#endif
