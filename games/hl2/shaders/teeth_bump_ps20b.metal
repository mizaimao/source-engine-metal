// Port of teeth_bump_ps2x.fxc for the ps20b label. Rules: PORTING.md.
// The pixel program of the teeth's normal pass with a $bumpmap (DrawUsingVertexShader in
// teeth.cpp), paired with teeth_bump_vs20.

// STATIC: "CONVERT_TO_SRGB"			"0..1"	[ps20b][= g_pHardwareConfig->NeedsShaderSRGBConversion()] [PC]
// STATIC: "CONVERT_TO_SRGB"			"0..1"	[ps30][= g_pHardwareConfig->NeedsShaderSRGBConversion()] [PC]
// STATIC: "CONVERT_TO_SRGB"			"0..0"	[= 0] [XBOX]

// DYNAMIC: "PIXELFOGTYPE"				"0..1"
// DYNAMIC: "NUM_LIGHTS"				"0..2"	[ps20]
// DYNAMIC: "NUM_LIGHTS"				"0..4"	[ps20b]
// DYNAMIC: "NUM_LIGHTS"				"0..4"	[ps30]
// DYNAMIC: "AMBIENT_LIGHT"				"0..1"
// DYNAMIC: "WRITE_DEPTH_TO_DESTALPHA"	"0..1"	[ps20b] [PC]
// DYNAMIC: "WRITE_DEPTH_TO_DESTALPHA"	"0..0"	[ps20b] [XBOX]
// DYNAMIC: "WRITE_DEPTH_TO_DESTALPHA"	"0..1"	[ps30]

// Valve's build passes /DSHADER_MODEL_PS_2_B=1 for a ps20b program; the loader does not (yet).
#ifndef SHADER_MODEL_PS_2_B
#define SHADER_MODEL_PS_2_B 1
#endif

#if defined( SHADER_MODEL_PS_2_0 )
#	define WRITE_DEPTH_TO_DESTALPHA 0
#endif

// HLSL: #include "shader_constant_register_map.h", which includes common_vertexlitgeneric_dx9.h
// (and through it common_ps_fxc.h). The PSREG_* numbers are in common_ps_fxc.metal.
// CONVERT_TO_SRGB 1 stops with #error in common_ps_fxc.metal (SRGBOutput's gamma table sampler).
#include "common_vertexlitgeneric_dx9.metal"

#define cAmbientCube			(c.pc + PSREG_AMBIENT_CUBE)					// float3 [6]: use .xyz
#define g_FogParams				(c.pc[PSREG_FOG_PARAMS])
#define g_EyePos_SpecExponent	(c.pc[PSREG_EYEPOS_SPEC_EXPONENT])
// 2 registers each - 6 registers total
#define cLightInfo ((constant PixelShaderLightInfo *)(c.pc + PSREG_LIGHT_INFO_ARRAY))		// [3]

// What DrawUsingVertexShader (teeth.cpp) binds with a bump map: s0 $basetexture, s1 $bumpmap and
// s2 the signed normalization cube map (TEXTURE_NORMALIZATION_CUBEMAP_SIGNED). NormalizeSampler is
// one untyped sampler in the HLSL, passed both where the helpers take the normalizing cube map
// (which ps20b never samples) and where they take a 2D warp texture (which is not sampled, since
// the HLSL passes false for both warps). It is declared as the cube map teeth.cpp binds; pixelMain
// shows what stands in for the 2D uses.
struct PS_SAMPLERS
{
	SOURCE_SAMPLER_2D( BaseTextureSampler, 0 );
	SOURCE_SAMPLER_2D( BumpTextureSampler, 1 );
	SOURCE_SAMPLER_CUBE( NormalizeSampler, 2 );
};

// tangentSpaceTranspose (HLSL float3x3 at TEXCOORD2 to TEXCOORD4) holds one column per register,
// as teeth_bump_vs20.metal explains.
struct PS_INPUT
{
	float4 fragCoord						[[position]];
	float4 baseTexCoord						[[user(TEXCOORD0)]];	// float2
	float4 worldVertToEyeVector_Darkening	[[user(TEXCOORD1)]];
	float4 tangentSpaceTranspose0			[[user(TEXCOORD2)]];	// float3x3 column 0 (.xyz)
	float4 tangentSpaceTranspose1			[[user(TEXCOORD3)]];	// column 1
	float4 tangentSpaceTranspose2			[[user(TEXCOORD4)]];	// column 2
	float4 worldPos_projPosZ				[[user(TEXCOORD5)]];
	float4 lightAtten01						[[user(TEXCOORD6)]];	// float2
	float4 lightAtten23						[[user(TEXCOORD7)]];	// float2
};



#if ((defined(SHADER_MODEL_PS_2_B) || defined(SHADER_MODEL_PS_3_0)))

#define worldVertToEyeVector i.worldVertToEyeVector_Darkening.xyz
#define fDarkening i.worldVertToEyeVector_Darkening.w

#endif



static float4 pixelMain( PS_INPUT i, PS_SAMPLERS s, constant SourceConstants &c )
{
	Sampler2D BaseTextureSampler = SAMPLER_2D( s, BaseTextureSampler );
	Sampler2D BumpTextureSampler = SAMPLER_2D( s, BumpTextureSampler );
	SamplerCube NormalizeSampler = SAMPLER_CUBE( s, NormalizeSampler );
	// Not in the HLSL: where the HLSL passes NormalizeSampler as the lightwarp and specular warp
	// sampler, the helpers take a Sampler2D and never sample it (both warp flags are false); the
	// base texture stands in, as in flashlight_ps20b.metal.
	Sampler2D NormalizeSampler2D = BaseTextureSampler;

	bool bAmbientLight = AMBIENT_LIGHT ? true : false;
	int nNumLights = NUM_LIGHTS;

	float4 vLightAtten = float4( i.lightAtten01.xy, i.lightAtten23.xy );
	float4 baseSample = tex2D( BaseTextureSampler, i.baseTexCoord.xy );

	float3 worldSpaceNormal, tangentSpaceNormal = float3(0, 0, 1);
	float fSpecExp = g_EyePos_SpecExponent.w;

	float4 normalTexel = tex2D( BumpTextureSampler, i.baseTexCoord.xy );
	tangentSpaceNormal = 2.0f * normalTexel.xyz - 1.0f;
	// HLSL mul( i.tangentSpaceTranspose, tangentSpaceNormal ): each row dotted with the vector,
	// which is the sum of the column registers scaled by its components (see PS_INPUT).
	worldSpaceNormal = normalize( i.tangentSpaceTranspose0.xyz * tangentSpaceNormal.x +
								  i.tangentSpaceTranspose1.xyz * tangentSpaceNormal.y +
								  i.tangentSpaceTranspose2.xyz * tangentSpaceNormal.z );

	// If the exponent passed in as a constant is zero, use the value from the map as the exponent
	if ( fSpecExp == 0 )
		fSpecExp = 1.0f * ( 1.0f - normalTexel.w ) + 150.0f * normalTexel.w;

	// Summation of diffuse illumination from all local lights
	float3 diffuseLighting = PixelShaderDoLighting(	i.worldPos_projPosZ.xyz, worldSpaceNormal,
													float3( 0.0f, 0.0f, 0.0f ), false,
													bAmbientLight, vLightAtten,
													cAmbientCube, NormalizeSampler, nNumLights, cLightInfo, true,
													false, 0, false, NormalizeSampler2D );

#if ((defined(SHADER_MODEL_PS_2_B) || defined(SHADER_MODEL_PS_3_0)))

	float3 vDummy, specularLighting;

	// Summation of specular from all local lights
	PixelShaderDoSpecularLighting( i.worldPos_projPosZ.xyz, worldSpaceNormal, fSpecExp, normalize(worldVertToEyeVector),
								   vLightAtten, nNumLights, cLightInfo,
								   false, 1.0f, false, NormalizeSampler2D, 1.0f, false, 1.0f,

								   // Outputs
								   specularLighting, vDummy );

	// Specular plus diffuse, all darkened as a function of mouth openness
	float3 result = (specularLighting * baseSample.a + baseSample.rgb * diffuseLighting) * fDarkening;

#else
	float3 result = baseSample.rgb * diffuseLighting * i.worldVertToEyeVector_Darkening.w;
#endif

	float fogFactor = CalcPixelFogFactor( PIXELFOGTYPE, g_FogParams, g_EyePos_SpecExponent.xyz, i.worldPos_projPosZ.xyz, i.worldPos_projPosZ.w );
	return FinalOutput( float4(result, 1.0f), fogFactor, PIXELFOGTYPE, TONEMAP_SCALE_LINEAR, (WRITE_DEPTH_TO_DESTALPHA != 0), i.worldPos_projPosZ.w, c );
}
