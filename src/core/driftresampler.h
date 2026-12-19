//
// driftresampler.h
//
// A second sound output's drift: the synth runs to the first output's
// clock (the DAC's), and a second (HDMI) runs to its own, a few parts
// per million away. Its samples go through this: a cubic (Catmull-Rom)
// resampler whose rate follows the second output's queue, kept near a
// target fill by a slow PI loop on its average. The first output's
// samples are not touched (notes/hdmi-audio.md).
//
// Header only, no Circle: tests/host/sound/drift-test.cpp runs it
// against simulated clocks.
//
#ifndef _driftresampler_h
#define _driftresampler_h

class CDriftResampler
{
public:
	static const unsigned Channels = 2;

	// The loop. The fill's error e (frames) follows
	//	e'' = -Rate (Kp e' + Ki Calls e)
	// (Calls: Process's a second, 375 at 128 frames): critically damped
	// (zeta 1) at omega 0.05 rad/s, settling in about a minute, slow enough
	// that the fill's steps (the DMA takes 192 frames at a time), averaged
	// over about a second, move the rate by only some 10 ppm. MaxAdjust is
	// the most it corrects: 1000 ppm, far past any two clocks' difference.
	// (tests/host/sound/drift-test.cpp: +-150 ppm, never dry once settled.)
	static constexpr double Smoothing = 0.0027;
	static constexpr double Kp = 2.1e-6;
	static constexpr double Ki = 1.4e-10;
	static constexpr double MaxAdjust = 1.0e-3;

	CDriftResampler (void) { Reset (0); }

	// at the start, and after the queue ran dry or overflowed
	void Reset (unsigned nTargetFrames)
	{
		m_nTarget = nTargetFrames;
		for (unsigned i = 0; i < 3 * Channels; i++)
		{
			m_History[i] = 0.0f;
		}
		m_Pos = 1.0;
		m_FillAvg = nTargetFrames;
		m_Integral = 0.0;
		m_Adjust = 0.0;
		m_nRefills = 0;
	}

	// Before Process: the silence to write first if the queue ran dry (the
	// main loop stalled), bringing it back to the target (0: none needed).
	// The rate learnt is kept.
	unsigned Refill (unsigned nFill)
	{
		if (nFill > 0)
		{
			return 0;
		}
		m_FillAvg = m_nTarget;
		m_nRefills++;
		return m_nTarget;
	}
	unsigned Refills (void) const { return m_nRefills; }

	// The output frames for nIn input frames (interleaved), at most nMaxOut
	// (nIn + 2 is always enough); nFill: the frames in the output's queue
	// now, before these
	unsigned Process (const float *pIn, unsigned nIn, float *pOut, unsigned nMaxOut,
			  unsigned nFill)
	{
		// the loop: too full, read the input faster (fewer frames out)
		m_FillAvg += (nFill - m_FillAvg) * Smoothing;
		double Error = m_FillAvg - m_nTarget;
		m_Integral = Clamp (m_Integral + Ki * Error, MaxAdjust);
		m_Adjust = Clamp (Kp * Error + m_Integral, MaxAdjust);
		double Step = 1.0 + m_Adjust;

		// B[k]: the 3 frames kept, then the input's; between B[i] and
		// B[i+1] needs B[i-1] and B[i+2], so i <= nIn
		unsigned nOut = 0;
		while (nOut < nMaxOut)
		{
			unsigned i = (unsigned) m_Pos;
			if (i > nIn)
			{
				break;
			}
			float t = (float) (m_Pos - i);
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
			m_Pos += Step;
		}

		// the last 3 frames kept for the next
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
		m_Pos -= nIn;

		return nOut;
	}

	// the correction, in parts per million (> 0: the output runs slow)
	int AdjustPPM (void) const { return (int) (m_Adjust * 1.0e6 + (m_Adjust < 0 ? -0.5 : 0.5)); }
	double Adjust (void) const { return m_Adjust; }
	unsigned FillAverage (void) const { return (unsigned) (m_FillAvg + 0.5); }

private:
	float Frame (const float *pIn, unsigned k, unsigned c) const
	{
		return k < 3 ? m_History[k * Channels + c] : pIn[(k - 3) * Channels + c];
	}

	static double Clamp (double v, double m) { return v > m ? m : v < -m ? -m : v; }

private:
	unsigned m_nTarget;
	float m_History[3 * Channels];
	double m_Pos;
	double m_FillAvg;
	double m_Integral;
	double m_Adjust;
	unsigned m_nRefills;
};

#endif
