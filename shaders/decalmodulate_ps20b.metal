// Port of decalmodulate_ps2x.fxc for the ps20b label. Rules: PORTING.md.
// Drawn with vertexlit_and_unlit_generic_vs20 (TEXCOORD0 baseTexCoord, TEXCOORD7 worldPos_ProjPosZ).

// STATIC: "CONVERT_TO_SRGB"	"0..1"	[ps20b][= g_pHardwareConfig->NeedsShaderSRGBConversion()] [PC]
// STATIC: "CONVERT_TO_SRGB"	"0..1"	[ps30][= g_pHardwareConfig->NeedsShaderSRGBConversion()] [PC]
// STATIC: "CONVERT_TO_SRGB"	"0..0"	[= 0] [XBOX]

// DYNAMIC: "PIXELFOGTYPE"		"0..1"

// Valve's build passes /DSHADER_MODEL_PS_2_B=1 for a ps20b program; the loader does not (yet).
#ifndef SHADER_MODEL_PS_2_B
#define SHADER_MODEL_PS_2_B 1
#endif
// common_ps_fxc.metal holds shader_constant_register_map.h too. That header's include of
// common_vertexlitgeneric_dx9.h is not needed here: nothing in this program uses it.
#include "common_ps_fxc.metal"

// sampler TexSampler	: register( s0 );

#define g_FogParams				(c.pc[PSREG_FOG_PARAMS])
#define g_EyePos_SpecExponent	(c.pc[PSREG_EYEPOS_SPEC_EXPONENT])

struct PS_INPUT {
    float4 fragCoord [[position]];
    float4 baseTexCoord [[user(TEXCOORD0)]];			// HALF2 Base texture coordinate

    float4 worldPos_projPosZ [[user(TEXCOORD7)]];		// Necessary for pixel fog
    // float4 fogFactorW : COLOR1 is never read; left out so the pair does not depend on the
    // vertex program writing it.

    // (_X360 only: detailTexCoord, color, worldVertToEyeVector, worldSpaceNormal, vProjPos)
};
struct PS_SAMPLERS {
    SOURCE_SAMPLER_2D(TexSampler, 0);
};

static float4 pixelMain(PS_INPUT i, PS_SAMPLERS s, constant SourceConstants &c) {
	float4 result = tex2D( SAMPLER_2D(s, TexSampler), i.baseTexCoord.xy );

	float fogFactor = CalcPixelFogFactor( PIXELFOGTYPE, g_FogParams, g_EyePos_SpecExponent.z, i.worldPos_projPosZ.z, i.worldPos_projPosZ.w );

	// Since we're blending with a mod2x, we need to compensate with this hack
	// NOTE: If the fog color (not fog density) is extremely dark, this can makes some decals seem
	//       a little transparent, but it's better than not doing this
	fogFactor = pow( saturate( fogFactor ), 0.4f );

	return FinalOutput( result, fogFactor, PIXELFOGTYPE, TONEMAP_SCALE_NONE, c );
}
