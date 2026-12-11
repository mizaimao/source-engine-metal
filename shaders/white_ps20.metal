// Port of white_ps2x.fxc for the ps20 label. Rules: PORTING.md.
// STATIC: "CONVERT_TO_SRGB" "0..1"	[ps20b][= g_pHardwareConfig->NeedsShaderSRGBConversion()] [PC]
// STATIC: "CONVERT_TO_SRGB" "0..0"	[= 0] [XBOX]

// Valve's build passes /DSHADER_MODEL_PS_2_0=1 for a ps20 program; the loader does not (yet).
#ifndef SHADER_MODEL_PS_2_0
#define SHADER_MODEL_PS_2_0 1
#endif
#include "common_ps_fxc.metal"

struct PS_INPUT {
    float4 fragCoord [[position]];	// the HLSL PS_INPUT is empty
};
struct PS_SAMPLERS {
};

static float4 pixelMain(PS_INPUT i, PS_SAMPLERS s, constant SourceConstants &c) {
    return FinalOutput( float4( 1.0f, 1.0f, 1.0f, 1.0f ), 0, PIXEL_FOG_TYPE_NONE, TONEMAP_SCALE_NONE, c );
}
