// Port of depthtodestalpha_ps20b.fxc. Rules: PORTING.md.
// HLSL: materialsystem/stdshaders/depthtodestalpha_ps20b.fxc.
// (no STATIC or DYNAMIC combos)

// Valve's build passes /DSHADER_MODEL_PS_2_B=1 for a ps20b program; the loader does not (yet).
#ifndef SHADER_MODEL_PS_2_B
#define SHADER_MODEL_PS_2_B 1
#endif
#include "common_ps_fxc.metal"

struct PS_INPUT
{
	float4 fragCoord [[position]];
	float4 projPosZ [[user(TEXCOORD0)]];		// float
};
struct PS_SAMPLERS
{
};

static float4 pixelMain( PS_INPUT i, PS_SAMPLERS s, constant SourceConstants &c )
{
	return FinalOutput( float4( 0, 0, 0, 1.0f ), 0.0f, PIXEL_FOG_TYPE_NONE, TONEMAP_SCALE_NONE, true, i.projPosZ.x, c );
}
