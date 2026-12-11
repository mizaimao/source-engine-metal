// Port of sprite_ps2x.fxc for the ps20b label. Rules: PORTING.md.
// STATIC: "CONVERT_TO_SRGB"		"0..1"	[ps20b][= g_pHardwareConfig->NeedsShaderSRGBConversion()] [PC]
// STATIC: "CONVERT_TO_SRGB"		"0..0"	[= 0] [XBOX]
// STATIC: "VERTEXCOLOR"			"0..1"
// STATIC: "CONSTANTCOLOR"			"0..1"
// STATIC: "HDRTYPE"				"0..2"
// STATIC: "SRGB"					"0..1"
// STATIC: "SRGB_OUTPUT_ADAPTER"	"0..1"	[ps20b]

// DYNAMIC: "HDRENABLED"			"0..1"
// DYNAMIC: "PIXELFOGTYPE"			"0..1"

// Valve's build passes /DSHADER_MODEL_PS_2_B=1 for a ps20b program; the loader does not (yet).
#ifndef SHADER_MODEL_PS_2_B
#define SHADER_MODEL_PS_2_B 1
#endif
// common_ps_fxc.metal holds shader_constant_register_map.h too. That header's include of
// common_vertexlitgeneric_dx9.h is not needed here: nothing in this program uses it.
#include "common_ps_fxc.metal"

#define g_Color					(c.pc[0])		// HALF4
#define g_HDRColorScale			(c.pc[1].x)		// float

#define g_FogParams				(c.pc[PSREG_FOG_PARAMS])
#define g_EyePos_SpecExponent	(c.pc[PSREG_EYEPOS_SPEC_EXPONENT])

// sampler TexSampler	: register( s0 );

struct PS_INPUT {
    float4 fragCoord [[position]];
    float4 baseTexCoord [[user(TEXCOORD0)]];			// HALF2 Base texture coordinate
    float4 color [[user(TEXCOORD2)]];					// Vertex color (from lighting or unlit)

    float4 worldPos_projPosZ [[user(TEXCOORD7)]];		// Necessary for pixel fog
};
struct PS_SAMPLERS {
    SOURCE_SAMPLER_2D(TexSampler, 0);
};

static float4 pixelMain(PS_INPUT i, PS_SAMPLERS s, constant SourceConstants &c) {
	float4 result, sample = tex2D( SAMPLER_2D(s, TexSampler), i.baseTexCoord.xy );

#if VERTEXCOLOR
	sample *= i.color;
#endif

#if CONSTANTCOLOR
	sample *= g_Color;
#endif

#if HDRTYPE && HDRENABLED
	sample.xyz *= g_HDRColorScale;
#endif

	float fogFactor = CalcPixelFogFactor( PIXELFOGTYPE, g_FogParams, g_EyePos_SpecExponent.z, i.worldPos_projPosZ.z, i.worldPos_projPosZ.w );
#if SRGB
	result = FinalOutput( sample, fogFactor, PIXELFOGTYPE, TONEMAP_SCALE_LINEAR, c );
#else
	result = FinalOutput( sample, fogFactor, PIXELFOGTYPE, TONEMAP_SCALE_GAMMA, c );
#endif

	// On Posix, we're being forced through a linear-to-gamma curve but don't want it, so we do the opposite here first
#if SRGB_OUTPUT_ADAPTER
	result = GammaToLinear( result );
#endif

	return result;
}
