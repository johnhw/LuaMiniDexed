// The TG's settings, for a core's test that renders its voices to listen to: TONE="cutoff=50 filter.mode=2 ..." in the
// environment, by their names and in their numbers in src/core/tgparam.h. The rest at their defaults, but for the
// compressor, which is off for every core but the DX7
#include "tgparam.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

template <class TCore> static void SetTone (TCore &rTG)
{
#define TG_PARAM_INFO(id, name, min, max, def, setting)	{ name, min, max, def, setting },
	static const TTGParamInfo Info[TGParamCount] = { TG_PARAMETERS (TG_PARAM_INFO) };
#undef TG_PARAM_INFO
	float P[TGParamCount];
	for (unsigned i = 0; i < TGParamCount; i++) P[i] = Info[i].nDefault;
	P[TGParamCompressor] = 0;
	char Text[500] = "";
	if (getenv ("TONE")) strncpy (Text, getenv ("TONE"), sizeof Text - 1);
	for (char *p = strtok (Text, " "); p != 0; p = strtok (0, " "))
	{
		char *pValue = strchr (p, '=');
		if (pValue) *pValue++ = 0;
		unsigned i = 0;
		while (i < TGParamCount && strcmp (Info[i].pName, p)) i++;
		if (!pValue || i == TGParamCount) { fprintf (stderr, "TONE: no setting %s\n", p); exit (1); }
		P[i] = atof (pValue);
	}
	for (unsigned i = 0; i < TGParamCount; i++) rTG.ApplyParam (i, P);
}
