// Port of luminance_compare_ps2x.fxc for the ps20b label. Rules: PORTING.md.
// STATIC: "CONVERT_TO_SRGB" "0..1"	[ps20b][= g_pHardwareConfig->NeedsShaderSRGBConversion()] [PC]
// STATIC: "CONVERT_TO_SRGB" "0..0"	[= 0] [XBOX]

// Valve's build passes /DSHADER_MODEL_PS_2_B=1 for a ps20b program; the loader does not (yet).
#ifndef SHADER_MODEL_PS_2_B
#define SHADER_MODEL_PS_2_B 1
#endif

#define HDRTYPE HDR_TYPE_NONE
#include "common_ps_fxc.metal"

// This pixel shader compares the luminance against a constant value and retruns all 1's when greater

// sampler TexSampler	: register( s0 );

struct PS_INPUT {
    float4 fragCoord [[position]];
    float4 uv0 [[user(TEXCOORD0)]];						// float2

    // (_X360 only: ZeroTexCoord TEXCOORD1, bloomTexCoord TEXCOORD2)
};
struct PS_SAMPLERS {
    SOURCE_SAMPLER_2D(TexSampler, 0);
};

#define g_vComparisonMinMaxScale (c.pc[0].xyz)	// float3
#define g_flComparisonMin   g_vComparisonMinMaxScale.x
#define g_flComparisonMax   g_vComparisonMinMaxScale.y
#define g_flComparisonScale g_vComparisonMinMaxScale.z

// HLSL PS_OUTPUT is { float4 color : COLOR0; float depth : DEPTH; }. pixelMain returns only the
// color; the HLSL's "o.depth = 0.0f" cannot be expressed (the renderer writes the interpolated
// depth). That depth is 0 as well: the game draws this through DrawScreenSpaceRectangle
// (tier2/renderutils.cpp), whose vertices have z = fDepth, default 0.0, and screenspaceeffect_vs20
// passes the position through as float4( vPos, 1 ). Depth writes are off (EnableDepthWrites( false )).
struct PS_OUTPUT
{
    float4 color;	// COLOR0
    float  depth;	// DEPTH
};

static float4 pixelMain(PS_INPUT i, PS_SAMPLERS s, constant SourceConstants &c) {
	float3 color = ( tex2D( SAMPLER_2D(s, TexSampler), i.uv0.xy ) * g_flComparisonScale ).xyz;

	// Formula for calculating luminance based on NTSC standard
	float3 tmpv = { 0.2125f, 0.7154f, 0.0721f };
	float flLuminance = dot( color.rgb, tmpv.rgb );

	// Alternate formula for calculating luminance for linear RGB space (Widely used in color hue and saturation computations)
	//float3 tmpv = { 0.3086f, 0.6094f, 0.0820f };
	//float flLuminance = dot( color.rgb, tmpv.rgb );

	// Simple average
	//float flLuminance = ( color.r + color.g + color.b ) * 0.33333f;

	PS_OUTPUT o;
	o.color.rgba = float4( step( g_flComparisonMin, flLuminance ) * step( flLuminance, g_flComparisonMax ) );
	o.depth = 0.0f;
	return o.color;
}
