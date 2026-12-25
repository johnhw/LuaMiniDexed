// Included first in the browser build: the part of CConfig (src/core/config.h)
// that the engine and effects use, so that config.h itself (Circle's
// network and file system) is not compiled
#if defined (__cplusplus) && !defined (_config_h)
#define _config_h
class CConfig
{
public:
	static const unsigned AllToneGenerators = 32;
	static const unsigned MaxNotes = 64;		// CToneGenerator::MaxVoices
	static const unsigned MaxChunkSize = 4096;
	static const unsigned DefaultNotes = 16;
};
#endif
