// Port of unlittwotexture_ps2x.fxc for the ps20b label. Rules: PORTING.md.
// HLSL: materialsystem/stdshaders/unlittwotexture_ps2x.fxc.
// DYNAMIC: "PIXELFOGTYPE"				"0..1"
// DYNAMIC: "LIGHTING_PREVIEW"			"0..2"	[PC]
// DYNAMIC: "LIGHTING_PREVIEW"			"0..0"	[XBOX]
// DYNAMIC: "WRITE_DEPTH_TO_DESTALPHA"	"0..1"	[ps20b] [PC]
// DYNAMIC: "WRITE_DEPTH_TO_DESTALPHA"	"0..0"	[ps20b] [XBOX]

// STATIC: "CONVERT_TO_SRGB"			"0..1"	[ps20b][= g_pHardwareConfig->NeedsShaderSRGBConversion()] [PC]
// STATIC: "CONVERT_TO_SRGB"			"0..0"	[= 0] [XBOX]

// CONVERT_TO_SRGB 1 stops at the #error in common_ps_fxc.metal (no gamma table sampler).

// Valve's build passes /DSHADER_MODEL_PS_2_B=1 for a ps20b program; the loader does not (yet).
#ifndef SHADER_MODEL_PS_2_B
#define SHADER_MODEL_PS_2_B 1
#endif

#if defined( SHADER_MODEL_PS_2_0 )
#	define WRITE_DEPTH_TO_DESTALPHA 0
#endif

// HLSL: #include "common_ps_fxc.h" and "shader_constant_register_map.h", which includes
// common_vertexlitgeneric_dx9.h. The register names are in common_ps_fxc.metal, which
// common_vertexlitgeneric_dx9.metal includes.
#include "common_vertexlitgeneric_dx9.metal"

#define g_DiffuseModulation				(c.pc[1])					// HLSL: const HALF4
#if !FLASHLIGHT
		// we don't use these with HDR.
		#define g_EnvmapContrast		(c.pc[2].xyz)				// HLSL: const HALF3
		#define g_EnvmapSaturation		(c.pc[3].xyz)				// HLSL: const HALF3
#endif

#define g_FogParams						(c.pc[PSREG_FOG_PARAMS])
#define g_EyePos_SpecExponent			(c.pc[PSREG_EYEPOS_SPEC_EXPONENT])

#define g_FlashlightAttenuationFactors	(c.pc[22])
#define g_FlashlightPos					(c.pc[23].xyz)				// HLSL: const HALF3
#define g_FlashlightWorldToTexture		(c.pc + 24)					// float4x4, c24 through c27

struct PS_SAMPLERS
{
	SOURCE_SAMPLER_2D(BaseTextureSampler, 0);
	SOURCE_SAMPLER_2D(BaseTextureSampler2, 1);
};

// HLSL HALF2 fields are the .xy of a float4 here (rule 6).
struct PS_INPUT
{
	float4 fragCoord				[[position]];			// HLSL: projPos : POSITION
	float4 baseTexCoord				[[user(TEXCOORD0)]];	// HALF2: Base texture coordinate
	float4 baseTexCoord2			[[user(TEXCOORD1)]];	// HALF2: Base texture coordinate
	float4 worldPos_projPosZ		[[user(TEXCOORD7)]];	// Necessary for water fog dest alpha
	float4 fogFactorW				[[user(COLOR1)]];

	// _X360 only: vColor (COLOR0) left out.
};

// HLSL: with LIGHTING_PREVIEW == 2 main returns LPREVIEW_PS_OUT (four render targets); pixelMain
// returns one color.
#if LIGHTING_PREVIEW == 2
#error "LIGHTING_PREVIEW 2 not ported: Hammer's lighting preview writes four render targets"
#endif
static float4 pixelMain( PS_INPUT i, PS_SAMPLERS s, constant SourceConstants &c )
{

#if LIGHTING_PREVIEW
# if LIGHTING_PREVIEW == 1
	return FinalOutput( float4( 0.0f, 0.0f, 0.0f, 1.0f ), 0, PIXEL_FOG_TYPE_NONE, TONEMAP_SCALE_LINEAR, c );
# else
	// LIGHTING_PREVIEW == 2: LPREVIEW_PS_OUT, see the #error above pixelMain.
# endif
#else
	HALF4 baseColor = tex2D( SAMPLER_2D(s, BaseTextureSampler), i.baseTexCoord.xy );
	HALF4 baseColor2 = tex2D( SAMPLER_2D(s, BaseTextureSampler2), i.baseTexCoord2.xy );
	HALF4 result = baseColor * baseColor2 * g_DiffuseModulation;
	float alpha = 1.0f;

	float fogFactor = CalcPixelFogFactor( PIXELFOGTYPE, g_FogParams, g_EyePos_SpecExponent.z, i.worldPos_projPosZ.z, i.worldPos_projPosZ.w );
	return FinalOutput( float4( result.rgb, alpha ), fogFactor, PIXELFOGTYPE, TONEMAP_SCALE_LINEAR, (WRITE_DEPTH_TO_DESTALPHA != 0), i.worldPos_projPosZ.w, c );
#endif
}
