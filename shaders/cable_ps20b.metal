// Port of cable_ps2x.fxc for the ps20b label. Rules: PORTING.md.
// DYNAMIC: "PIXELFOGTYPE"				"0..1"
// DYNAMIC: "WRITE_DEPTH_TO_DESTALPHA"	"0..1"		[ps20b] [PC]
// DYNAMIC: "WRITE_DEPTH_TO_DESTALPHA"	"0..0"		[ps20b] [XBOX]

// STATIC: "CONVERT_TO_SRGB" "0..1"	[ps20b][= g_pHardwareConfig->NeedsShaderSRGBConversion()] [PC]
// STATIC: "CONVERT_TO_SRGB" "0..0"	[= 0] [XBOX]

// Valve's build passes /DSHADER_MODEL_PS_2_B=1 for a ps20b program; the loader does not (yet).
#ifndef SHADER_MODEL_PS_2_B
#define SHADER_MODEL_PS_2_B 1
#endif

#if defined( SHADER_MODEL_PS_2_0 )
#	define WRITE_DEPTH_TO_DESTALPHA 0
#endif

// common_ps_fxc.metal holds shader_constant_register_map.h too. That header's include of
// common_vertexlitgeneric_dx9.h is not needed here: nothing in this program uses it.
#include "common_ps_fxc.metal"

// sampler NormalSampler	: register( s0 );
// sampler BaseTextureSampler	: register( s1 );

#define g_FogParams				(c.pc[PSREG_FOG_PARAMS])
#define g_EyePos_SpecExponent	(c.pc[PSREG_EYEPOS_SPEC_EXPONENT])

struct PS_INPUT {
    float4 fragCoord [[position]];
    float4 vTexCoord0 [[user(TEXCOORD0)]];				// float2
    float4 vTexCoord1 [[user(TEXCOORD1)]];				// float2

    float4 worldPos_projPosZ [[user(TEXCOORD7)]];		// Necessary for pixel fog

    float4 directionalLightColor [[user(COLOR0)]];
    float4 fogFactorW [[user(COLOR1)]];
};
struct PS_SAMPLERS {
    SOURCE_SAMPLER_2D(NormalSampler, 0);
    SOURCE_SAMPLER_2D(BaseTextureSampler, 1);
};

static float4 pixelMain(PS_INPUT i, PS_SAMPLERS s, constant SourceConstants &c) {
	float3 vNormalMapDir = tex2D( SAMPLER_2D(s, NormalSampler), i.vTexCoord0.xy ).xyz; // Get the 3-vector from the normal map
	float4 textureColor = tex2D( SAMPLER_2D(s, BaseTextureSampler), i.vTexCoord1.xy ); // Interpret tcoord t1 as color data.

	//Expand compacted vectors
	//TODO: find if there's a better way to expand a color normal to a full vector ( _bx2 was used in the assembly code )
	vNormalMapDir = (vNormalMapDir - 0.5) * 2.0;
	float3 vLightDir = float3( 0.0f, 0.0f, 1.0f );

	float lightDirDotNormalMap = dot( vNormalMapDir, vLightDir ); //normalMap dot dirLightDir

	// do half-lambert on the dot
	lightDirDotNormalMap = lightDirDotNormalMap * 0.5 + 0.5;
	lightDirDotNormalMap = lightDirDotNormalMap * lightDirDotNormalMap;

	float4 resultColor;
	resultColor.xyz = lightDirDotNormalMap * ( textureColor.rgb * i.directionalLightColor.rgb );
	resultColor.a = textureColor.a * i.directionalLightColor.a;

	float fogFactor = CalcPixelFogFactor( PIXELFOGTYPE, g_FogParams, g_EyePos_SpecExponent.z, i.worldPos_projPosZ.z, i.worldPos_projPosZ.w );
	return FinalOutput( resultColor, fogFactor, PIXELFOGTYPE, TONEMAP_SCALE_LINEAR, (WRITE_DEPTH_TO_DESTALPHA != 0), i.worldPos_projPosZ.w, c );
}
