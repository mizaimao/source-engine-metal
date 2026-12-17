// Port of sky_hdr_compressed_rgbs_ps2x.fxc for the ps20b label. Rules: PORTING.md.
// HLSL: materialsystem/stdshaders/sky_hdr_compressed_rgbs_ps2x.fxc.
// STATIC: "CONVERT_TO_SRGB"			"0..1"	[ps20b][= g_pHardwareConfig->NeedsShaderSRGBConversion()] [PC]
// STATIC: "CONVERT_TO_SRGB"			"0..0"	[= 0] [XBOX]
// DYNAMIC: "WRITE_DEPTH_TO_DESTALPHA"	"0..1"	[ps20b] [PC]
// DYNAMIC: "WRITE_DEPTH_TO_DESTALPHA"	"0..0"	[ps20b] [XBOX]

// Valve's build passes /DSHADER_MODEL_PS_2_B=1 for a ps20b program; the loader does not (yet).
#ifndef SHADER_MODEL_PS_2_B
#define SHADER_MODEL_PS_2_B 1
#endif
#include "common_ps_fxc.metal"

#if defined( SHADER_MODEL_PS_2_0 )
#	define WRITE_DEPTH_TO_DESTALPHA 0
#endif

// sampler RGBSTextureSampler	: register( s0 );
#define InputScale			(c.pc[0])		// HALF4

// float2 texWidthHeight : register( c1 ) and float4 texOffsets : register( c2 ) are declared in
// the HLSL and never read.

struct PS_SAMPLERS
{
	SOURCE_SAMPLER_2D( RGBSTextureSampler, 0 );
};

struct PS_INPUT
{
	float4 fragCoord [[position]];
//#if defined( _X360 )
//	float2 baseTexCoord		: TEXCOORD0;
//#else
	float4 baseTexCoord00 [[user(TEXCOORD0)]];			// float2
	float4 baseTexCoord01 [[user(TEXCOORD1)]];			// float2
	float4 baseTexCoord10 [[user(TEXCOORD2)]];			// float2
	float4 baseTexCoord11 [[user(TEXCOORD3)]];			// float2
	float4 baseTexCoord_In_Pixels [[user(TEXCOORD4)]];	// float2
//#endif
};

static float4 pixelMain( PS_INPUT i, PS_SAMPLERS s, constant SourceConstants &c )
{
	// The HLSL's global sampler (see PS_SAMPLERS).
	Sampler2D RGBSTextureSampler = SAMPLER_2D( s, RGBSTextureSampler );

	float3 result;

	// (The HLSL has an Xbox 360 tfetch2D path here, already commented out there.)
	float4 s00 = tex2D(RGBSTextureSampler, i.baseTexCoord00.xy);
	float4 s10 = tex2D(RGBSTextureSampler, i.baseTexCoord10.xy);
	float4 s01 = tex2D(RGBSTextureSampler, i.baseTexCoord01.xy);
	float4 s11 = tex2D(RGBSTextureSampler, i.baseTexCoord11.xy);

	float2 fracCoord = fract(i.baseTexCoord_In_Pixels.xy);

	s00.rgb*=s00.a;
	s10.rgb*=s10.a;

	// HLSL assigns the float4 lerp to .xyz, which drops its alpha.
	s00.xyz = lerp(s00, s10, fracCoord.x).xyz;

	s01.rgb*=s01.a;
	s11.rgb*=s11.a;
	s01.xyz = lerp(s01, s11, fracCoord.x).xyz;

	result = lerp(s00, s01, fracCoord.y).xyz;

	// This is never fogged.
	// HLSL multiplies the HALF4 register by the float3, which uses its .xyz.
	return FinalOutput( float4( InputScale.xyz*result, 1.0f ), 0, PIXEL_FOG_TYPE_NONE, TONEMAP_SCALE_LINEAR, WRITE_DEPTH_TO_DESTALPHA, 1e20f, c ); //when writing depth to dest alpha, write a value guaranteed to saturate
}
