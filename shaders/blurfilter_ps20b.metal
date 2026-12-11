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
		cSample.rgb = max( cSample.rgb, float3(  0.00001f, 0.00001f, 0.00001f ) ); // rsqrt doesn't like inputs of zero

		float3 ooSQRT;                  //
		ooSQRT.r = rsqrt( cSample.r );  //
		ooSQRT.g = rsqrt( cSample.g );  // Approximate linear-to-sRGB conversion
		ooSQRT.b = rsqrt( cSample.b );  //
		cSample.rgb *= ooSQRT.rgb;      //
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
		color.xyz *= color.xyz; // Approximate sRGB-to-linear conversion
	}
	#endif

	return color;
	//return FinalOutput( color, 0, PIXEL_FOG_TYPE_NONE, TONEMAP_SCALE_NONE );
}
