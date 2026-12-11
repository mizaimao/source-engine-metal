// DYNAMIC: "PIXELFOGTYPE"		"0..1"

// STATIC: "CONVERT_TO_SRGB"	"0..1"	[ps20b][= g_pHardwareConfig->NeedsShaderSRGBConversion()] [PC]
// STATIC: "CONVERT_TO_SRGB"	"0..0"	[= 0] [XBOX]
// STATIC: "DEPTHBLEND"			"0..1"	[ps20b]

// Port of particlesphere_ps2x.fxc for the ps20b label. Rules: PORTING.md.
// HLSL: materialsystem/stdshaders/particlesphere_ps2x.fxc.

// Valve's build passes /DSHADER_MODEL_PS_2_B=1 for a ps20b program; the loader does not (yet).
#ifndef SHADER_MODEL_PS_2_B
#define SHADER_MODEL_PS_2_B 1
#endif
// HLSL: #include "shader_constant_register_map.h", which includes common_vertexlitgeneric_dx9.h.
// The register names are in common_ps_fxc.metal, which common_vertexlitgeneric_dx9.metal includes.
#include "common_vertexlitgeneric_dx9.metal"

#define g_FogParams					(c.pc[PSREG_FOG_PARAMS])
#define g_EyePos_SpecExponent		(c.pc[PSREG_EYEPOS_SPEC_EXPONENT])


#define g_DepthFeatheringConstants	(c.pc[0])

// particlesphere_dx9.cpp binds $bumpmap at s0 and, with $depthblend, the full-frame depth texture
// (TEXTURE_FRAME_BUFFER_FULL_DEPTH, a 2D render target) at s1.
struct PS_SAMPLERS
{
	SOURCE_SAMPLER_2D( BumpmapSampler, 0 );
	SOURCE_SAMPLER_2D( DepthSampler, 1 );
};

// HLSL float2 and float3 fields are the .xy and .xyz of a float4 here (rule 6).
struct PS_INPUT
{
	float4 fragCoord [[position]];
	float4 vBumpTexCoord [[user(TEXCOORD0)]];			// float2
	float4 vTangentSpaceLightDir [[user(TEXCOORD1)]];	// float3
	float4 vAmbientColor [[user(TEXCOORD2)]];			// float3
	// _X360 only: vScreenPos_ReverseZ (TEXCOORD3) left out.
	float4 vScreenPos [[user(TEXCOORD3)]];

	float4 vDirLightScale [[user(COLOR0)]];

	float4 worldPos_projPosZ [[user(TEXCOORD7)]];		// Necessary for pixel fog
};

static float4 pixelMain( PS_INPUT i, PS_SAMPLERS s, constant SourceConstants &c )
{
	// The HLSL's global samplers (see PS_SAMPLERS).
	Sampler2D BumpmapSampler = SAMPLER_2D( s, BumpmapSampler );
#if (DEPTHBLEND == 1)
	Sampler2D DepthSampler = SAMPLER_2D( s, DepthSampler );
#endif

	float4 baseColor = tex2D( BumpmapSampler, i.vBumpTexCoord.xy );

	// Dot the bump normal and the light vector.
	float4 vBumpMapNormal = (baseColor - 0.5);				// The format of the sphere map is 0 to 1,
															// so this is now -0.5 to 0.5.

	float3 vTangentSpaceLightDir = (i.vTangentSpaceLightDir.xyz - 0.5) * 2;	// This is  -1  to 1
	// HLSL dot( float4, float3 ): the float4 is truncated to .xyz; the scalar result is replicated
	// into the float4.
	float4 vOutput = float4( dot( vBumpMapNormal.xyz, vTangentSpaceLightDir ) + 0.5 );

	// Scale by the light color outputted by the vertex shader (ie: based on distance).
	vOutput *= i.vDirLightScale;

	// Add ambient.
	vOutput += float4( i.vAmbientColor.x, i.vAmbientColor.y, i.vAmbientColor.z, 0 );

	// Alpha = normal map alpha * vertex alpha
	vOutput.a = baseColor.a * i.vDirLightScale.a;

	//Soft Particles FTW
#	if (DEPTHBLEND == 1)
#		if defined( _X360 )
#error "_X360 only: DepthFeathering from vScreenPos_ReverseZ is not ported"
#		else
			vOutput.a *= DepthFeathering( DepthSampler, i.vScreenPos.xy / i.vScreenPos.w, i.vScreenPos.z, i.vScreenPos.w, g_DepthFeatheringConstants, c );
#		endif
#	endif

	float fogFactor = CalcPixelFogFactor( PIXELFOGTYPE, g_FogParams, g_EyePos_SpecExponent.z, i.worldPos_projPosZ.z, i.worldPos_projPosZ.w );
	return FinalOutput( vOutput, fogFactor, PIXELFOGTYPE, TONEMAP_SCALE_LINEAR, c );
}
