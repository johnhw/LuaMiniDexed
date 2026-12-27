// Included first in the browser build: the part of CConfig (src/core/config.h)
// that the engine and effects use, so that config.h itself (Circle's
// network and file system) is not compiled
#if defined (__cplusplus) && !defined (_config_h)
#define _config_h
#define DEFAULT_Polyphony	16
class CConfig
{
public:
	static const unsigned AllToneGenerators = 32;
	static const unsigned MaxNotes = 64;		// CToneGenerator::MaxVoices
	static const unsigned MaxChunkSize = 4096;
};
#endif

// GCC's own, which the synth cores use with masks that are known as they compile
#if defined (__cplusplus) && defined (__clang__) && !defined (__builtin_shuffle)
template <class TVector, class TMask> static inline TVector ShuffleTwo (TVector a, TVector b, TMask Mask)
{
	const unsigned nLanes = sizeof (TVector) / sizeof (a[0]);
	TVector r = {};
	for (unsigned i = 0; i < nLanes; i++)
	{
		const unsigned k = (unsigned) Mask[i] % (2 * nLanes);
		r[i] = k < nLanes ? a[k] : b[k - nLanes];
	}
	return r;
}
#define __builtin_shuffle ShuffleTwo
#endif
