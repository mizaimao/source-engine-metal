// Port of motion_blur_ps2x.fxc for the ps20b label. Rules: PORTING.md.
// HLSL: materialsystem/stdshaders/motion_blur_ps2x.fxc.
// STATIC: "CONVERT_TO_SRGB"	"0..1"	[ps20b][= g_pHardwareConfig->NeedsShaderSRGBConversion()] [PC]
// STATIC: "CONVERT_TO_SRGB"	"0..0"	[= 0] [XBOX]

// DYNAMIC: "QUALITY"			"0..3"

// CONVERT_TO_SRGB 1 stops at the #error in common_ps_fxc.metal (no gamma table sampler).

#ifdef HDRTYPE
 #undef HDRTYPE
#endif
#define HDRTYPE HDR_TYPE_NONE

// Valve's build passes /DSHADER_MODEL_PS_2_B=1 for a ps20b program; the loader does not (yet).
#ifndef SHADER_MODEL_PS_2_B
#define SHADER_MODEL_PS_2_B 1
#endif

// Includes =======================================================================================
#include "common_ps_fxc.metal"

// Texture Samplers ===============================================================================
// sampler g_tTexSampler : register( s0 );

// Shaders Constants and Globals ==================================================================
#define g_flMaxMotionBlur			(c.pc[0].x)		// HLSL: float g_flMaxMotionBlur : register( c0 )
#define g_vConst5					(c.pc[1])
#define g_vGlobalBlurVector			g_vConst5.xy
#define g_flFallingMotionIntensity	g_vConst5.z
#define g_flRollBlurIntensity		g_vConst5.w

// Interpolated values ============================================================================
struct PS_INPUT
{
	float4 fragCoord	[[position]];
	float4 vUv0			[[user(TEXCOORD0)]];	// float2
};
struct PS_SAMPLERS
{
	SOURCE_SAMPLER_2D(g_tTexSampler, 0);
};

// Main ===========================================================================================
static float4 pixelMain( PS_INPUT i, PS_SAMPLERS s, constant SourceConstants &c )
{
	// Calculate blur vector
	float2 vFallingMotionBlurVector = ( ( i.vUv0.xy * 2.0f ) - 1.0f );
	float2 vRollBlurVector = cross( float3( vFallingMotionBlurVector.xy, 0.0f ), float3( 0.0f, 0.0f, 1.0f ) ).xy;
	float2 vGlobalBlurVector = g_vGlobalBlurVector;
	vGlobalBlurVector.y = -vGlobalBlurVector.y;
	//vGlobalBlurVector.xy = float2( 1.0f, 0.0f ); // For debugging

	float flFallingMotionBlurIntensity = -abs( g_flFallingMotionIntensity ); // Keep samples on screen by keeping vector pointing in
	//flFallingMotionBlurIntensity = step( 10, abs(g_flFallingMotionIntensity) ); // For finding the sweet spot in debug mode
	vFallingMotionBlurVector.xy *= dot( vFallingMotionBlurVector.xy, vFallingMotionBlurVector.xy ); // Dampen the effect in the middle of the screen
	vFallingMotionBlurVector.xy *= flFallingMotionBlurIntensity;

	float flRollBlurIntensity = g_flRollBlurIntensity;
	vRollBlurVector.xy *= flRollBlurIntensity;

	float2 vFinalBlurVector = vGlobalBlurVector.xy + vFallingMotionBlurVector.xy + vRollBlurVector.xy;

	// Clamp length of blur vector to unit length
	//vFinalBlurVector.xy = max( -1.0f, min( 1.0f, vFinalBlurVector.xy ) );
	if ( length( vFinalBlurVector.xy ) > g_flMaxMotionBlur )
	{
		vFinalBlurVector.xy = normalize( vFinalBlurVector.xy ) * g_flMaxMotionBlur;
	}

	// Set number of samples
	#if QUALITY == 0
		const int kNumSamples = 1;
	#endif
	#if QUALITY == 1
		const int kNumSamples = 7;
	#endif
	#if QUALITY == 2
		const int kNumSamples = 11;
	#endif
	#if QUALITY == 3
		const int kNumSamples = 15;
	#endif

	float4 cColor = float4( 0.0f, 0.0f, 0.0f, 0.0f );
	float2 vUvOffset = vFinalBlurVector.xy / ( kNumSamples - 1 );
	for ( int x=0; x<kNumSamples; x++ )
	{
		// Calculate uv
		// Not in the HLSL: the "x == 0" case. fxc unrolls this loop and drops "vUvOffset.xy * x" for
		// x = 0, so Valve's bytecode reads the first sample at i.vUv0 itself ("texld rN, t0, s0" in
		// every QUALITY of motion_blur_ps20b.vcs). It matters for QUALITY 0, which the game draws every
		// frame without blur: kNumSamples - 1 is 0 there, vUvOffset is 0 / 0, and NaN * 0 stays NaN
		// under Metal's safe math, so the literal expression would sample at NaN.
		float2 vUvTmp = ( x == 0 ) ? i.vUv0.xy : i.vUv0.xy + ( vUvOffset.xy * x );

		// Sample pixel
		//cColor += kernel[x] * tex2D( g_tTexSampler, vUvTmp ); // Use kernal from above
		cColor += ( 1.0f / kNumSamples ) * tex2D( SAMPLER_2D(s, g_tTexSampler), vUvTmp ); // Evenly weight all samples
	}

	// The HLSL's commented-out NTSC/PAL gamut experiment (QUALITY 30 and 3 blocks) is not ported.

	//return float4( cColor.rgb, 1.0f );
	return FinalOutput( float4( cColor.rgb, 1.0f ), 0, PIXEL_FOG_TYPE_NONE, TONEMAP_SCALE_NONE, c );

	// The HLSL's commented-out histogram test code after this return is not ported.
}
