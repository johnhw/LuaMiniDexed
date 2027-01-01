// What is in a sound at 48 kHz, for the cores' tests: its spectrum, and how much of it is no harmonic
#ifndef _spectrum_h
#define _spectrum_h
#include <math.h>
#include <algorithm>
#include <complex>
#include <vector>

static std::vector<std::complex<double>> Spectrum (const float *pX, unsigned N)		// (a power of 2; Blackman-Harris)
{
	std::vector<std::complex<double>> A (N);
	for (unsigned i = 0; i < N; i++)
	{
		const double t = 2 * M_PI * i / N;
		A[i] = pX[i] * (.35875 - .48829 * cos (t) + .14128 * cos (2 * t) - .01168 * cos (3 * t));
	}
	for (unsigned i = 1, j = 0; i < N; i++)
	{
		unsigned b = N >> 1;
		for (; j & b; b >>= 1) j ^= b;
		j ^= b;
		if (i < j) std::swap (A[i], A[j]);
	}
	for (unsigned l = 2; l <= N; l <<= 1) for (unsigned i = 0; i < N; i += l) for (unsigned k = 0; k < l / 2; k++)
	{
		const std::complex<double> u = A[i + k], v = A[i + k + l / 2] * std::polar (1., -2 * M_PI * k / l);
		A[i + k] = u + v;
		A[i + k + l / 2] = u - v;
	}
	return A;
}
static double HzOf (double fKey) { return 440 * pow (2, (fKey - 69) / 12); }

// Up to 18 kHz: all that is further than fNear Hz from a multiple of fHz, against what is not, dB
static double Beside (const std::vector<float> &rX, double fHz, double fNear)
{
	const auto A = Spectrum (&rX[0], rX.size ());
	const double fBin = 48000. / rX.size ();
	double fIn = 0, fOut = 0;
	for (unsigned j = 20; j * fBin < 18000; j++)
		(fabs (j * fBin / fHz - round (j * fBin / fHz)) * fHz <= fNear ? fIn : fOut) += norm (A[j]);
	return 10 * log10 (fOut / fIn);
}

#endif
