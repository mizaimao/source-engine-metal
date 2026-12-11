// Port of shadow_ps2x.fxc for the ps20b label. Rules: PORTING.md.
// DYNAMIC: "PIXELFOGTYPE"		"0..1"

// STATIC: "CONVERT_TO_SRGB"	"0..1"	[ps20b][= g_pHardwareConfig->NeedsShaderSRGBConversion()] [PC]
// STATIC: "CONVERT_TO_SRGB"	"0..0"	[= 0] [XBOX]

// Valve's build passes /DSHADER_MODEL_PS_2_B=1 for a ps20b program; the loader does not (yet).
#ifndef SHADER_MODEL_PS_2_B
#define SHADER_MODEL_PS_2_B 1
#endif

#define HDRTYPE HDR_TYPE_NONE
#include "common_ps_fxc.metal"

#define g_ShadowColor	(c.pc[1])		// HALF4
#define g_EyePos		(c.pc[2].xyz)	// HALF3
#define g_FogParams		(c.pc[3])		// HALF4

// sampler ShadowSampler	: register( s0 );

// CENTROID: TEXCOORD0
// CENTROID: TEXCOORD1
// CENTROID: TEXCOORD2
// CENTROID: TEXCOORD3
// CENTROID: TEXCOORD4
// ToGL declares these five as "centroid varying" for shadow_ps (CentroidMaskFromName in
// togl/linuxwin/dxabstract.cpp returns 0x1F), so they are centroid here too.
struct PS_INPUT {
    float4 fragCoord [[position]];
    float4 texCoord0 [[user(TEXCOORD0), centroid_perspective]];		// float2
    float4 texCoord1 [[user(TEXCOORD1), centroid_perspective]];		// float2
    float4 texCoord2 [[user(TEXCOORD2), centroid_perspective]];		// float2
    float4 texCoord3 [[user(TEXCOORD3), centroid_perspective]];		// float2
    float4 texCoord4 [[user(TEXCOORD4), centroid_perspective]];		// float2
    float4 worldPos_projPosZ [[user(TEXCOORD5)]];					// HALF4
    float4 shadowColor [[user(COLOR0)]];							// HALF4
    float4 fogFactorW [[user(COLOR1)]];								// HALF4
};
struct PS_SAMPLERS {
    SOURCE_SAMPLER_2D(ShadowSampler, 0);
};

static float4 pixelMain(PS_INPUT i, PS_SAMPLERS s, constant SourceConstants &c) {
	HALF4 samples[5];
	samples[0] = tex2D( SAMPLER_2D(s, ShadowSampler), i.texCoord0.xy );
	samples[1] = tex2D( SAMPLER_2D(s, ShadowSampler), i.texCoord1.xy );
	samples[2] = tex2D( SAMPLER_2D(s, ShadowSampler), i.texCoord2.xy );
	samples[3] = tex2D( SAMPLER_2D(s, ShadowSampler), i.texCoord3.xy );
	samples[4] = tex2D( SAMPLER_2D(s, ShadowSampler), i.texCoord4.xy );

	// Interpolate between a bunch of jittered shadow samples.
	HALF shadowCoverage = (samples[0].a + samples[1].a + samples[2].a + samples[3].a + samples[4].a) * 0.2;

	// To accomplish shadow fading, subtract vertex alpha from texture alpha
	shadowCoverage = saturate( shadowCoverage - i.shadowColor.a );

	// Blend between white and the constant color...
	// return lerp( 1.0-shadowCoverage, 1.0, g_ShadowColor );

	// this is equivalent, and saves an instruction
	HALF4 result = shadowCoverage*g_ShadowColor - shadowCoverage;
	result = 1.0 + result;

	float alpha = 1.0f;

	float fogFactor = CalcPixelFogFactor( PIXELFOGTYPE, g_FogParams, g_EyePos.z, i.worldPos_projPosZ.z, i.worldPos_projPosZ.w );

	// Apply fog here to compensate for our srcColor*dstColor alpha blend into already fogged pixels
	result.rgb = 1.0f - ( ( 1.0f - result.rgb ) * pow( ( 1.0f - fogFactor ), 4.0f ) );

	// Call FinalOutput without fog!
	return FinalOutput( float4( result.rgb, alpha ), fogFactor, PIXEL_FOG_TYPE_NONE, TONEMAP_SCALE_NONE, c );
}
