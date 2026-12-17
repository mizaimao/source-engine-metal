// Port of BlurFilter_ps2x.fxc for the ps20b label. Rules: PORTING.md.
// STATIC: "CONVERT_TO_SRGB"		"0..1"	[ps20b][= g_pHardwareConfig->NeedsShaderSRGBConversion()] [PC]
// STATIC: "CONVERT_TO_SRGB"		"0..0"	[= 0] [XBOX]
// STATIC: "APPROX_SRGB_ADAPTER"	"0..1" [ps20b] [PC]

// Valve's build passes /DSHADER_MODEL_PS_2_B=1 for a ps20b program; the loader does not (yet).
#ifndef SHADER_MODEL_PS_2_B
#define SHADER_MODEL_PS_2_B 1
#endif

#define HDRTYPE HDR_TYPE_NONE
#include "common_ps_fxc.metal"

// Half-Life 2's own version of the public file, so that the glow looks as in Valve's Windows build,
// which blurs and scales the stored sRGB values. On the Mac the texture unit and the render target
// convert between sRGB and linear, and Valve's adapter for that undoes it only roughly
// (a square root for the sRGB curve). With mat_bloom_scalefactor_scalar 0.5 that made a plain grey view 18 of 255 brighter
// in place of 24. These are the curves the hardware uses.
static inline float3 StoredFromLinear( float3 v )
{
	return select( 1.055f * pow( v, float3( 1.0f / 2.4f ) ) - 0.055f, v * 12.92f, v <= 0.0031308f );
}
static inline float3 LinearFromStored( float3 v )
{
	return select( pow( ( v + 0.055f ) / 1.055f, float3( 2.4f ) ), v / 12.92f, v <= 0.04045f );
}

// sampler TexSampler	: register( s0 );

struct PS_INPUT {
    float4 fragCoord [[position]];
    float4 coordTap0 [[user(TEXCOORD0)]];				// float2
    float4 coordTap1 [[user(TEXCOORD1)]];				// float2
    float4 coordTap2 [[user(TEXCOORD2)]];				// float2
    float4 coordTap3 [[user(TEXCOORD3)]];				// float2
    float4 coordTap1Neg [[user(TEXCOORD4)]];			// float2
    float4 coordTap2Neg [[user(TEXCOORD5)]];			// float2
    float4 coordTap3Neg [[user(TEXCOORD6)]];			// float2
};
struct PS_SAMPLERS {
    SOURCE_SAMPLER_2D(TexSampler, 0);
};

// float2 psTapOffs[3] : register( c0 ): one register per element (c0 to c2), use .xy.
#define psTapOffs		(c.pc + 0)
#define scale_factor	(c.pc[3].xyz)		// float3

static float4 SampleTexture( Sampler2D texSampler, float2 uv )
{
	float4 cSample = tex2D( texSampler, uv );

	#if ( APPROX_SRGB_ADAPTER )
	{
		cSample.rgb = StoredFromLinear( cSample.rgb );
	}
	#endif

	return cSample;
}

static float4 pixelMain(PS_INPUT i, PS_SAMPLERS s, constant SourceConstants &c) {
	float4 s0, s1, s2, s3, s4, s5, s6, color;

	// Sample taps with coordinates from VS
	s0 = SampleTexture( SAMPLER_2D(s, TexSampler), i.coordTap0.xy );
	s1 = SampleTexture( SAMPLER_2D(s, TexSampler), i.coordTap1.xy );
	s2 = SampleTexture( SAMPLER_2D(s, TexSampler), i.coordTap2.xy );
	s3 = SampleTexture( SAMPLER_2D(s, TexSampler), i.coordTap3.xy );
	s4 = SampleTexture( SAMPLER_2D(s, TexSampler), i.coordTap1Neg.xy );
	s5 = SampleTexture( SAMPLER_2D(s, TexSampler), i.coordTap2Neg.xy );
	s6 = SampleTexture( SAMPLER_2D(s, TexSampler), i.coordTap3Neg.xy );

	color = s0 * 0.2013f;
	color += ( s1 + s4 ) * 0.2185f;
	color += ( s2 + s5 ) * 0.0821f;
	color += ( s3 + s6 ) * 0.0461f;

	// Compute tex coords for other taps
	float2 coordTap4 = i.coordTap0.xy + psTapOffs[0].xy;
	float2 coordTap5 = i.coordTap0.xy + psTapOffs[1].xy;
	float2 coordTap6 = i.coordTap0.xy + psTapOffs[2].xy;
	float2 coordTap4Neg = i.coordTap0.xy - psTapOffs[0].xy;
	float2 coordTap5Neg = i.coordTap0.xy - psTapOffs[1].xy;
	float2 coordTap6Neg = i.coordTap0.xy - psTapOffs[2].xy;

	// Sample the taps
	s1 = SampleTexture( SAMPLER_2D(s, TexSampler), coordTap4 );
	s2 = SampleTexture( SAMPLER_2D(s, TexSampler), coordTap5 );
	s3 = SampleTexture( SAMPLER_2D(s, TexSampler), coordTap6 );
	s4 = SampleTexture( SAMPLER_2D(s, TexSampler), coordTap4Neg );
	s5 = SampleTexture( SAMPLER_2D(s, TexSampler), coordTap5Neg );
	s6 = SampleTexture( SAMPLER_2D(s, TexSampler), coordTap6Neg );

	color += ( s1 + s4 ) * 0.0262f;
	color += ( s2 + s5 ) * 0.0162f;
	color += ( s3 + s6 ) * 0.0102f;
	color.xyz*=scale_factor.xyz;

	#if ( APPROX_SRGB_ADAPTER )
	{
		color.xyz = LinearFromStored( color.xyz );
	}
	#endif

	return color;
	//return FinalOutput( color, 0, PIXEL_FOG_TYPE_NONE, TONEMAP_SCALE_NONE );
}
