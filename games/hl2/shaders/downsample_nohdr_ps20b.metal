// Port of Downsample_nohdr_ps2x.fxc for the ps20b label. Rules: PORTING.md.
// STATIC: "SRGB_ADAPTER"		"0..1"  [ps20b] [PC]
// STATIC: "CONVERT_TO_SRGB"	"0..1"	[ps20b] [= g_pHardwareConfig->NeedsShaderSRGBConversion()] [PC]
// STATIC: "CONVERT_TO_SRGB"	"0..0"	[= 0] [XBOX]
// STATIC: "CSTRIKE"			"0..1"

// Valve's build passes /DSHADER_MODEL_PS_2_B=1 for a ps20b program; the loader does not (yet).
#ifndef SHADER_MODEL_PS_2_B
#define SHADER_MODEL_PS_2_B 1
#endif

#define HDRTYPE HDR_TYPE_NONE
#include "common_ps_fxc.metal"

// Half-Life 2's own version of the public file, so that the glow looks as in Valve's Windows build,
// which blurs and scales the stored sRGB values. On the Mac the texture unit and the render target
// convert between sRGB and linear, and Valve's adapter for that undoes it only roughly
// (a plain 2.2 curve for the sRGB curve). With mat_bloom_scalefactor_scalar 0.5 that made a plain grey view 18 of 255 brighter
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
#define params (c.pc[0])

struct PS_INPUT {
    float4 fragCoord [[position]];
    float4 coordTap0 [[user(TEXCOORD0)]];				// float2
    float4 coordTap1 [[user(TEXCOORD1)]];				// float2
    float4 coordTap2 [[user(TEXCOORD2)]];				// float2
    float4 coordTap3 [[user(TEXCOORD3)]];				// float2
};
struct PS_SAMPLERS {
    SOURCE_SAMPLER_2D(TexSampler, 0);
};

// HLSL's Shape() and main() read the global TexSampler (and params); here the sampler is passed
// in, and c for params.
#if ( CSTRIKE == 0 )
	//---------------------------------------//
	// Everything but Counter-Strike: Source //
	//---------------------------------------//
	static float4 Shape( float2 uv, Sampler2D TexSampler, constant SourceConstants &c )
	{
		float4 pixel = tex2D( TexSampler, uv );

		#if ( SRGB_ADAPTER == 1 )
		{
			pixel.rgb = StoredFromLinear( pixel.rgb );
		}
		#endif

		float lum = dot( pixel.xyz, params.xyz );
		pixel.xyz = pow( pixel.xyz, float3( params.w ) ) * lum;

		return pixel;
	}

	static float4 pixelMain(PS_INPUT i, PS_SAMPLERS s, constant SourceConstants &c)
	{
		float4 s0, s1, s2, s3;

		// Sample 4 taps
		s0 = Shape( i.coordTap0.xy, SAMPLER_2D(s, TexSampler), c );
		s1 = Shape( i.coordTap1.xy, SAMPLER_2D(s, TexSampler), c );
		s2 = Shape( i.coordTap2.xy, SAMPLER_2D(s, TexSampler), c );
		s3 = Shape( i.coordTap3.xy, SAMPLER_2D(s, TexSampler), c );

		float4 avgColor = ( s0 + s1 + s2 + s3 ) * 0.25f;
		#if ( SRGB_ADAPTER == 1 )
		{
			avgColor.rgb = LinearFromStored( avgColor.rgb ); // after the average, which Windows takes of stored values
		}
		#endif
		return FinalOutput( avgColor, 0, PIXEL_FOG_TYPE_NONE, TONEMAP_SCALE_NONE, c );
	}
#else
	//------------------------//
	// Counter-Strike: Source //
	//------------------------//
	static float3 Shape( float3 s )
	{
		float lum = ( 0.3f * s.x ) + ( 0.59f * s.y ) + ( 0.11f * s.z );
		return lum * s;
	}

	// GammaToLinear() of the float4 sample is the float4 overload; HLSL then truncates the float4
	// to Shape's float3 parameter, written out here as .xyz.
	static float4 pixelMain(PS_INPUT i, PS_SAMPLERS s, constant SourceConstants &c)
	{
		float3 s0, s1, s2, s3;

		// Sample 4 taps
		s0 = Shape( GammaToLinear( tex2D( SAMPLER_2D(s, TexSampler), i.coordTap0.xy ) ).xyz );
		s1 = Shape( GammaToLinear( tex2D( SAMPLER_2D(s, TexSampler), i.coordTap1.xy ) ).xyz );
		s2 = Shape( GammaToLinear( tex2D( SAMPLER_2D(s, TexSampler), i.coordTap2.xy ) ).xyz );
		s3 = Shape( GammaToLinear( tex2D( SAMPLER_2D(s, TexSampler), i.coordTap3.xy ) ).xyz );

		float3 avgColor = ( s0 + s1 + s2 + s3 ) * 0.25f;
		return float4( avgColor, 1.0f );
	}
#endif
