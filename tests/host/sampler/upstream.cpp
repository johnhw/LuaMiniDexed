// TinySoundFont as its author has it (sampler-test.sh takes it from the submodule's commit)
#include "tsf-upstream.h"
#define TSF_STATIC
#define TSF_IMPLEMENTATION
#include "tsf-upstream.h"
void *UpstreamLoad (const void *p, int n)
{
	tsf *f = tsf_load_memory (p, n);
	if (f != 0) tsf_set_output (f, TSF_STEREO_UNWEAVED, 48000, 0);
	return f;
}
int UpstreamPresets (void *f)				{ return tsf_get_presetcount ((tsf *) f); }
void UpstreamNote (void *f, int nPreset, int nKey, float fV)	{ tsf_reset ((tsf *) f); tsf_note_on ((tsf *) f, nPreset, nKey, fV); }
void UpstreamOff (void *f)				{ tsf_note_off_all ((tsf *) f); }
void UpstreamRender (void *f, float *p, int n)		{ tsf_render_float ((tsf *) f, p, n, 0); }
void UpstreamLowpass (double fQInv, float fFc, float *p, int n)
{
	tsf_voice_lowpass F;
	F.QInv = fQInv, F.z1 = F.z2 = 0;
	tsf_voice_lowpass_setup (&F, fFc);
	for (int i = 0; i < n; i++) p[i] = tsf_voice_lowpass_process (&F, p[i]);
}
