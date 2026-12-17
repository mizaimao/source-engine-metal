// Port of Engine_Post_ps2x.fxc for the ps20b label. Rules: PORTING.md.
// HLSL: materialsystem/stdshaders/Engine_Post_ps2x.fxc.
// The vertex program is screenspaceeffect_vs20 (Engine_Post_dx9.cpp).
// STATIC: "CONVERT_TO_SRGB"				"0..1"	[ps20b][= g_pHardwareConfig->NeedsShaderSRGBConversion()] [PC]
// STATIC: "CONVERT_TO_SRGB"				"0..0"	[= 0] [XBOX]
// STATIC: "LINEAR_INPUT"					"0..1"  [ps20b]
// STATIC: "LINEAR_OUTPUT"					"0..1"  [ps20b]

// DYNAMIC: "AA_ENABLE"						"0..1"
// rem DYNAMIC: "AA_DEBUG_MODE"				"0..3"
#define AA_DEBUG_MODE						0
// DYNAMIC: "AA_QUALITY_MODE"				"0..0"  [ps20]
// DYNAMIC: "AA_QUALITY_MODE"				"0..1"  [ps20b]
// DYNAMIC: "AA_QUALITY_MODE"				"0..1"  [ps30]
// DYNAMIC: "AA_REDUCE_ONE_PIXEL_LINE_BLUR"	"0..0"	[ps20]
// DYNAMIC: "AA_REDUCE_ONE_PIXEL_LINE_BLUR"	"0..1"	[ps20b]
// DYNAMIC: "AA_REDUCE_ONE_PIXEL_LINE_BLUR"	"0..1"	[ps30]
// DYNAMIC: "COL_CORRECT_NUM_LOOKUPS"		"0..4"

// CONVERT_TO_SRGB 1 stops at the #error in common_ps_fxc.metal (no gamma table sampler).

// Valve's build passes /DSHADER_MODEL_PS_2_B=1 for a ps20b program; the loader does not (yet).
#ifndef SHADER_MODEL_PS_2_B
#define SHADER_MODEL_PS_2_B 1
#endif

#define HDRTYPE HDR_TYPE_NONE
#include "common_ps_fxc.metal"


#if !(defined(SHADER_MODEL_PS_2_B) || defined(SHADER_MODEL_PS_3_0))
// Only allow debug modes and high-quality mode if in ps2b or higher (not enough instruction slots in ps20)
#undef  AA_DEBUG_MODE
#define AA_DEBUG_MODE					0
#endif


/*
 * Engine_Post combines bloom (the final simple addition) with software anti-aliasing
 * and colour-correction. Combining them has these benefits:
 *  (a) saves fillrate+bandwidth (big on PC)
 *  (b) saves calls to UpdateScreenEffectTexture (big on 360)
 *  (c) reduces quantization errors caused by multiple passes
 *  (d) improves AA quality (it works better on sRGB values than linear)
 *
 * (Valve's description of the software AA filter, 5-tap and 9-tap, is in the .fxc.)
 */

// sampler	BaseTextureSampler				: register( s0 );
// sampler	FBTextureSampler				: register( s1 );
// sampler	ColorCorrectionVolumeTexture0	: register( s2 );
// sampler	ColorCorrectionVolumeTexture1	: register( s3 );
// sampler	ColorCorrectionVolumeTexture2	: register( s4 );
// sampler	ColorCorrectionVolumeTexture3	: register( s5 );
// s2 to s5 are read with tex3D: the color-correction volume textures (TEXTURE_COLOR_CORRECTION_VOLUME_n).
struct PS_SAMPLERS
{
	SOURCE_SAMPLER_2D(BaseTextureSampler, 0);
	SOURCE_SAMPLER_2D(FBTextureSampler, 1);
	SOURCE_SAMPLER_3D(ColorCorrectionVolumeTexture0, 2);
	SOURCE_SAMPLER_3D(ColorCorrectionVolumeTexture1, 3);
	SOURCE_SAMPLER_3D(ColorCorrectionVolumeTexture2, 4);
	SOURCE_SAMPLER_3D(ColorCorrectionVolumeTexture3, 5);
};

#define psTapOffs_Packed				(c.pc[0])	// psTapOffs_packed contains 1-pixel offsets: ( +dX, 0, +dY, -dX )
#define tweakables						(c.pc[1])	// (x - AA strength/unused) (y - reduction of 1-pixel-line blur)
													// (z - edge threshold multipler) (w - tap offset multiplier)
#define uvTransform						(c.pc[2])	// Transform BaseTexture UVs for use with the FBTexture

#define ColorCorrectionDefaultWeight	(c.pc[3].x)	// HLSL: float, register( c3 )
#define ColorCorrectionVolumeWeights	(c.pc[4])
#define BloomFactor						(c.pc[5].x)	// HLSL: float, register( c5 )

// The HLSL's functions read the global samplers; here they are passed in, before c.
// Preserve the stored scene and bloom values used by the regular composite.
static float3 SceneRGB( float3 v )
{
	return float3( SrgbLinearToGamma(v.r), SrgbLinearToGamma(v.g), SrgbLinearToGamma(v.b) );
}

static float4 GetBloomColor( float2 bloomUV, Sampler2D BaseTextureSampler )
{
	#if ( LINEAR_INPUT == 1 )
	{
		// In this case, which is only used on OpenGL, we want sRGB data from this tex2D.
		// Hence, we have to undo the sRGB conversion that we are forced to apply by OpenGL
		#if AA_ENABLE == 1
			return float4( SceneRGB( tex2D( BaseTextureSampler, bloomUV ).rgb ), 1 );
		#else
			return LinearToGamma( tex2D( BaseTextureSampler, bloomUV ) );
		#endif
	}
	#else
	{
		return tex2D( BaseTextureSampler, bloomUV );
	}
	#endif
}

static float4 PerformColorCorrection( float4 outColor, float2 fbTexCoord,
									  Sampler3D ColorCorrectionVolumeTexture0, Sampler3D ColorCorrectionVolumeTexture1,
									  Sampler3D ColorCorrectionVolumeTexture2, Sampler3D ColorCorrectionVolumeTexture3,
									  constant SourceConstants &c )
{
	#if ( COL_CORRECT_NUM_LOOKUPS > 0 )
	{
		// NOTE: This code requires the color correction texture to be 32 units to be correct.
		// This code will cause (0,0,0) to be read from 0.5f/32
		// and (1,1,1) to be read from 31.5f/32
		float4 offsetOutColor = outColor*(31.0f/32.0f) + (0.5f/32.0f);

		// HLSL adds the float4 tex3D results to a float3, which keeps their .rgb.
		outColor.rgb  = outColor.rgb * ColorCorrectionDefaultWeight;
		outColor.rgb += tex3D( ColorCorrectionVolumeTexture0, offsetOutColor.rgb ).rgb * ColorCorrectionVolumeWeights.x;
		#if ( COL_CORRECT_NUM_LOOKUPS > 1 )
		{
			outColor.rgb += tex3D( ColorCorrectionVolumeTexture1, offsetOutColor.rgb ).rgb * ColorCorrectionVolumeWeights.y;
			#if ( COL_CORRECT_NUM_LOOKUPS > 2 )
			{
				outColor.rgb += tex3D( ColorCorrectionVolumeTexture2, offsetOutColor.rgb ).rgb * ColorCorrectionVolumeWeights.z;
				#if ( COL_CORRECT_NUM_LOOKUPS > 3 )
				{
					outColor.rgb += tex3D( ColorCorrectionVolumeTexture3, offsetOutColor.rgb ).rgb * ColorCorrectionVolumeWeights.w;
				}
				#endif
			}
			#endif
		}
		#endif
	}
	#endif

	return outColor;
}

// AA sees the same gamma-space image at every tap, including on sRGB inputs.
// Use the scene's base level. FXAA takes fractional steps along the edge.
static float3 SceneTap( Sampler2D scene, float2 uv )
{
	constexpr sampler linearEdge( coord::normalized, address::clamp_to_edge, filter::linear );
	float3 color = scene.t.sample( linearEdge, uv, level(0.0f) ).rgb;
#if LINEAR_INPUT == 1
	return SceneRGB( color );
#else
	return color;
#endif
}

static float3 FilterFXAA( Sampler2D scene, float2 uv, float2 pixel, float3 center )
{
	const float3 weights( 0.299f, 0.587f, 0.114f );
	const float2 crossStep( pixel.x, -pixel.y );
	float nw = dot( SceneTap( scene, uv - pixel ), weights );
	float ne = dot( SceneTap( scene, uv + crossStep ), weights );
	float sw = dot( SceneTap( scene, uv - crossStep ), weights );
	float se = dot( SceneTap( scene, uv + pixel ), weights );
	float mid = dot( center, weights );
	float lo = min( mid, min( min( nw, ne ), min( sw, se ) ) );
	float hi = max( mid, max( max( nw, ne ), max( sw, se ) ) );
	if ( hi - lo < max( 0.03125f, hi * 0.125f ) )
		return center;

	float2 axis( (sw + se) - (nw + ne), (nw + sw) - (ne + se) );
	float noise = max( (nw + ne + sw + se) / 32.0f, 1.0f / 128.0f );
	float2 span = clamp( axis / (min( abs(axis.x), abs(axis.y) ) + noise), -8.0f, 8.0f ) * pixel;
	float3 inner = (SceneTap( scene, uv - span / 6.0f ) + SceneTap( scene, uv + span / 6.0f )) * 0.5f;
	float3 outer = (SceneTap( scene, uv - span * 0.5f ) + SceneTap( scene, uv + span * 0.5f )) * 0.25f + inner * 0.5f;
	float luma = dot( outer, weights );
	return luma < lo || luma > hi ? inner : outer;
}

// HLSL "out" parameters are references here. The HLSL names the (0,-1) neighbour sample "c",
// which would hide the constants argument c; it is c_ here (its delta keeps the name dC).
static float3 PerformAA( float3 baseColor, float2 fbTexCoord, thread float3 &unlike, thread float &unlikeSum, thread float &lerpFactor,
						 Sampler2D FBTextureSampler, constant SourceConstants &c )
{
	float3  a,  b,  c_,  d,  e,  f,  g,  h;
	float3 dA, dB, dC, dD, dE, dF, dG, dH;
	float4 deltas, deltas2;
	float4 weights, weights2;
	float4 lumS;
	float  maxLumS;

	// Valve's dot-product path needs its Euclidean threshold (0.11).
	// The old code mixed this metric with the Manhattan threshold (0.5),
	// higher than the 0.433 response even for a black-to-white edge.
#define FAST_DELTAS 0
#if AA_QUALITY_MODE == 0
	const float COLOUR_DELTA_BASE			= (FAST_DELTAS == 0) ? 0.11f : 0.5f;
	const float COLOUR_DELTA_CONTRAST		= 100;
	// Scaling down colour deltas (DELTA_SCALE) reduces the over-blurring of 45-degree edges
	// by the 5-tap filter. Conversely, increasing it smooths stairsteps more strongly.
	const float DELTA_SCALE					= 0.75f;
#else // AA_QUALITY_MODE == 0
	const float COLOUR_DELTA_BASE			= (FAST_DELTAS == 0) ? 0.24f : 0.65f;
	const float COLOUR_DELTA_CONTRAST		= 100;
	const float DELTA_SCALE					= 1.0f;
#endif // AA_QUALITY_MODE == 0
	const float MAX_LERP_FACTOR				= 0.66f;
	const float SQRT3						= 1.73205080757f;
	float		onePixelLineBlurReduction	= tweakables.y;


	// psTapOffs_packed contains 1-pixel offsets: ( +dX, 0, +dY, -dX )
	float4 texelDelta = psTapOffs_Packed*tweakables.w;

	// Allowed ps20 swizzles:
	//   .xyzw on (+dX,0,+dY,-dX) gives: (+dX,  0) & (-dX,  0)  (former with 'add', latter with 'sub')
	//   .yzxw on (+dX,0,+dY,-dX) gives: (  0,+dY) & (  0,-dY)
	//   .wzyx on (+dX,0,+dY,-dX) gives: (-dX,+dY) & (+dX,-dY)
	//   .zxyw on (not used)
	// NOTE: These don't give us (+dX,+dY) and (-dX,-dY), we need to copy +dY: ( +dX, 0, +dY, -dX ) -> ( +dX, +dY, +dY, -dX )
	// NOTE: tex2D() can't swizzle the source register in ps2x, so we have no
	//       choice but to add each float2 offset to fbTexCoord one at a time :o/
 	a  = SceneTap( FBTextureSampler, fbTexCoord + texelDelta.yz );	// ( 0,+1)
	b  = SceneTap( FBTextureSampler, fbTexCoord + texelDelta.xy );	// (+1, 0)
	c_ = SceneTap( FBTextureSampler, fbTexCoord - texelDelta.yz );	// ( 0,-1)
	d  = SceneTap( FBTextureSampler, fbTexCoord - texelDelta.xy );	// (-1, 0)
#if AA_QUALITY_MODE == 1
	// 9-tap method (do diagonal neighbours too)
	e = SceneTap( FBTextureSampler, fbTexCoord + texelDelta.wz );	// (-1,+1)
	f = SceneTap( FBTextureSampler, fbTexCoord - texelDelta.wz );	// (+1,-1)
	texelDelta.y = texelDelta.z; // Can't quite get all 8 sample offsets from a single float4 with the allowed swizzles! :o/
	g = SceneTap( FBTextureSampler, fbTexCoord + texelDelta.xy );	// (+1,+1)
	h = SceneTap( FBTextureSampler, fbTexCoord - texelDelta.xy );	// (-1,-1)
#endif // AA_QUALITY_MODE == 1

	// Compute the like<-->unlike weights
	dA = a  - baseColor;
	dB = b  - baseColor;
	dC = c_ - baseColor;
	dD = d  - baseColor;
#if AA_QUALITY_MODE == 1
	dE = e - baseColor;
	dF = f - baseColor;
	dG = g - baseColor;
	dH = h - baseColor;
#endif // AA_QUALITY_MODE == 1
	#if ( FAST_DELTAS == 0 )
	{
		// Colour-space Euclidean distance
		deltas = float4( dot(dA, dA), dot(dB, dB), dot(dC, dC), dot(dD, dD) );
		deltas = DELTA_SCALE*DELTA_SCALE*(deltas / 3);
		deltas = sqrt(deltas);
	}
	#else
	{
		// Colour-space Manhattan distance
		// OPT: to avoid the 'abs', try dividing colours by maxLumS then dotprodding w/ baseColor
		deltas.x = dot( abs( dA ), float3( 1 ) );
		deltas.y = dot( abs( dB ), float3( 1 ) );
		deltas.z = dot( abs( dC ), float3( 1 ) );
		deltas.w = dot( abs( dD ), float3( 1 ) );
		deltas  *= DELTA_SCALE;
	}
	#endif

	weights = deltas;
#if AA_QUALITY_MODE == 1
	#if ( FAST_DELTAS == 0 )
	{
		deltas2 = float4( dot(dE, dE), dot(dF, dF), dot(dG, dG), dot(dH, dH) );
		deltas2 = DELTA_SCALE*DELTA_SCALE*(deltas2 / 3);
		deltas2 = sqrt(deltas2);
	}
	#else
	{
		deltas2.x = dot( abs( dE ), float3( 1 ) );
		deltas2.y = dot( abs( dF ), float3( 1 ) );
		deltas2.z = dot( abs( dG ), float3( 1 ) );
		deltas2.w = dot( abs( dH ), float3( 1 ) );
		deltas2  *= DELTA_SCALE;
	}
	#endif

	weights2 = deltas2;
#endif // AA_QUALITY_MODE == 1

	// Adjust weights relative to maximum sample luminance (local, relative contrast: 0.1 Vs 0.2 is the same as 0.5 Vs 1.0)
	lumS	= float4( dot(a, a), dot(b, b), dot(c_, c_), dot(d, d) );
	lumS.xy	= max( lumS.xy, lumS.wz );
	lumS.x	= max( lumS.x,  lumS.y  );
	maxLumS	= max( lumS.x, dot( baseColor, baseColor ) );
#if AA_QUALITY_MODE == 1
	lumS	= float4( dot(e, e), dot(f, f), dot(g, g), dot(h, h) );
	lumS.xy	= max( lumS.xy, lumS.wz );
	lumS.x	= max( lumS.x,  lumS.y  );
	maxLumS	= max( lumS.x,  maxLumS );
#endif // AA_QUALITY_MODE == 1
	float lumScale	= rsqrt( max( maxLumS, 1e-12f ) );
	weights		   *= lumScale;
#if AA_QUALITY_MODE == 1
	weights2	   *= lumScale;
#endif // AA_QUALITY_MODE == 1

	// Contrast-adjust weights such that only large contrast differences are taken into account
	// (pushes weights to 0.0 for 'like' neighbours and to 1.0 for 'unlike' neighbours)
	float colourDeltaBase = tweakables.z*COLOUR_DELTA_BASE;
	weights		= saturate(colourDeltaBase + COLOUR_DELTA_CONTRAST*(weights - colourDeltaBase));
#if AA_QUALITY_MODE == 1
	weights2	= saturate(colourDeltaBase + COLOUR_DELTA_CONTRAST*(weights2 - colourDeltaBase));
#endif // AA_QUALITY_MODE == 1

	// Determine the average 'unlike' colour
	unlikeSum	= dot(weights, float4( 1 ));
	unlike		= weights.x*a  + weights.y*b  + weights.z*c_ + weights.w*d;
#if AA_QUALITY_MODE == 1
	unlikeSum  += dot(weights2, float4( 1 ));
	unlike	   += weights2.x*e + weights2.y*f + weights2.z*g + weights2.w*h;
#endif // AA_QUALITY_MODE == 1
	// A zero lerp weight cannot cancel a NaN in Metal's fast arithmetic.
	unlike		= unlike / max( unlikeSum, 1e-6f );


#if AA_REDUCE_ONE_PIXEL_LINE_BLUR
	// Reduce lerpFactor for 1-pixel-thick lines - otherwise you lose texture detail, and it looks
	// really weird where geometry (e.g. cables) alternates between being 1 and 2 pixels thick.
	// [ The "*2" below is because the values here were tuned to reduce blurring one 1-pixel lines
	//   by about half (which is a good compromise between the bad cases at either end). So you
	//   want the controlling convar to default to 0.5 ]
	const float ONE_PIXEL_LINE_BIAS_BASE		= 0.4f;
	const float ONE_PIXEL_LINE_BIAS_CONTRAST	= 16.0f;
	float2 unlikeCentroid = float2( 0 );
	unlikeCentroid.x += dot( 1-weights,  float4(  0, +1,  0, -1 ) ); // This 2x4 matrix is the transpose of
	unlikeCentroid.y += dot( 1-weights,  float4( +1,  0, -1,  0 ) ); // the neighbour sample texel offsets
#if AA_QUALITY_MODE == 0
	unlikeCentroid /= max( 4.0f - unlikeSum, 1e-6f );
#else // AA_QUALITY_MODE == 0
	unlikeCentroid.x += dot( 1-weights2, float4( -1, +1, +1, -1 ) );
	unlikeCentroid.y += dot( 1-weights2, float4( +1, -1, +1, -1 ) );
	unlikeCentroid /= max( 8.0f - unlikeSum, 1e-6f );
#endif // AA_QUALITY_MODE == 0
	float onePixelLineBias = 1 - saturate( length(unlikeCentroid) ); // OPTIMIZE: try using distSquared, remove this sqrt
	onePixelLineBias = onePixelLineBlurReduction*saturate(ONE_PIXEL_LINE_BIAS_BASE + ONE_PIXEL_LINE_BIAS_CONTRAST*(onePixelLineBias - ONE_PIXEL_LINE_BIAS_BASE));
#if AA_QUALITY_MODE == 0
	unlikeSum -= 2*onePixelLineBias*0.4f*saturate( 3 - unlikeSum ); // The 'min' thing avoids this affecting lone/pair pixels
#else // AA_QUALITY_MODE == 0
	unlikeSum -= 2*onePixelLineBias*1.9f*saturate( 7 - unlikeSum );
#endif // AA_QUALITY_MODE == 0
#endif // AA_REDUCE_ONE_PIXEL_LINE_BLUR


	// Compute the lerp factor we use to blend between 'baseColor' and 'unlike'.
	// We want to lerp 'stairstep' pixels (which have 2 unlike neighbours)
	// 33% towards the 'unlike' colour, such that these hard, 1-pixel transitions
	// (0% -> 100%) become soft, 3-pixel transitions (0% -> 33% -> 66% -> 100%).
	float strengthMultiplier = tweakables.x;
	#if ( AA_QUALITY_MODE == 0 )
	{
		lerpFactor = saturate( strengthMultiplier*DELTA_SCALE*( (unlikeSum - 1) / 3 ) );
		// Uncomment the following to blend slightly across vertical/horizontal edges (better for 45-degree edges, worse for 90-degree edges)
		//lerpFactor = saturate( strengthMultiplier*DELTA_SCALE*( unlikeSum / 6 ) );
	}
	#else // AA_QUALITY_MODE != 0
	{
		lerpFactor = saturate( strengthMultiplier*DELTA_SCALE*( (unlikeSum - 3) / 3 ) );
	}
	#endif

	// Clamp the blend factor so that lone dot pixels aren't blurred into oblivion
	lerpFactor = min( lerpFactor, MAX_LERP_FACTOR );
	baseColor = lerp( baseColor, unlike, lerpFactor );
#undef FAST_DELTAS

	return baseColor;
}

static float4 GenerateAADebugColor( float4 outColor, float3 unlike, float unlikeSum, float lerpFactor, constant SourceConstants &c )
{
	#if ( AA_DEBUG_MODE == 1 )
	{
		// Debug: Visualize the number of 'unlike' samples
		outColor.rgb = 0;
		if ( AA_QUALITY_MODE == 0 )
		{
			if (unlikeSum >= 0.95f) outColor.rgb = float3(1,0,0);
			if (unlikeSum >= 1.95f) outColor.rgb = float3(0,1,0);
			if (unlikeSum >= 2.95f) outColor.rgb = float3(0,0,1);
		}
		else
		{
			if (unlikeSum >= 2.95f) outColor.rgb = float3(1,0,0);
			if (unlikeSum >= 3.95f) outColor.rgb = float3(0,1,0);
			if (unlikeSum >= 4.95f) outColor.rgb = float3(0,0,1);
		}
		// Don't sRGB-write
	}
	#elif ( AA_DEBUG_MODE == 2 )
	{
		// Debug: Visualize the strength of lerpFactor
		outColor.rgb = 0;
		outColor.g   = lerpFactor;
		// Don't sRGB-write
	}
	#elif ( AA_DEBUG_MODE == 3 )
	{
		// Debug: Visualize the 'unlike' colour that we blend towards
		outColor.rgb = lerp( float3( 0 ), unlike, saturate(5*lerpFactor) );
		// Do sRGB-write (if it's enabled)
		outColor = FinalOutput( outColor, 0, PIXEL_FOG_TYPE_NONE, TONEMAP_SCALE_NONE, c );
	}
	#endif

	return outColor;
}

static float2 PerformUVTransform( float2 bloomUVs, constant SourceConstants &c )
{
	// NOTE: 'wz' is used since 'zw' is not a valid swizzle for ps20 shaders
	return bloomUVs*uvTransform.wz + uvTransform.xy;
}

struct PS_INPUT
{
	float4 fragCoord		[[position]];
	float4 baseTexCoord		[[user(TEXCOORD0)]];	// float2

	// _X360 only: ZeroTexCoord (TEXCOORD1) and bloomTexCoord (TEXCOORD2) left out.
};

static float4 pixelMain( PS_INPUT i, PS_SAMPLERS s, constant SourceConstants &c )
{
	// The HLSL's global samplers (see PS_SAMPLERS).
	Sampler2D BaseTextureSampler = SAMPLER_2D( s, BaseTextureSampler );
	Sampler2D FBTextureSampler = SAMPLER_2D( s, FBTextureSampler );
	Sampler3D ColorCorrectionVolumeTexture0 = SAMPLER_3D( s, ColorCorrectionVolumeTexture0 );
	Sampler3D ColorCorrectionVolumeTexture1 = SAMPLER_3D( s, ColorCorrectionVolumeTexture1 );
	Sampler3D ColorCorrectionVolumeTexture2 = SAMPLER_3D( s, ColorCorrectionVolumeTexture2 );
	Sampler3D ColorCorrectionVolumeTexture3 = SAMPLER_3D( s, ColorCorrectionVolumeTexture3 );

	float2 fbTexCoord = PerformUVTransform( i.baseTexCoord.xy, c );
	float3 baseColor  = tex2D( FBTextureSampler, fbTexCoord ).rgb;

	#if ( LINEAR_INPUT == 1 )
	{
		// In this case, which is only used on OpenGL, we want sRGB data from this tex2D.
		// Hence, we have to undo the sRGB conversion that we are forced to apply by OpenGL
		#if AA_ENABLE == 1
			baseColor = SceneRGB( baseColor );
		#else
			baseColor = LinearToGamma( baseColor );
		#endif
	}
	#endif

	float4 outColor = float4( baseColor, 1 );

	#if ( AA_ENABLE == 1 )
	{
		float  unlikeSum, lerpFactor;
		float3 unlike;

		if ( tweakables.x < 0.0f )
			outColor.rgb = FilterFXAA( FBTextureSampler, fbTexCoord, psTapOffs_Packed.xz, baseColor );
		else
			outColor.rgb = PerformAA( outColor.rgb, fbTexCoord, unlike, unlikeSum, lerpFactor, FBTextureSampler, c );

		#if ( AA_DEBUG_MODE > 0 )
		{
			return GenerateAADebugColor( outColor, unlike, unlikeSum, lerpFactor, c );
		}
		#endif
	}
	#endif

	float4 bloomColor = BloomFactor * GetBloomColor( i.baseTexCoord.xy, BaseTextureSampler );
	outColor.rgb += bloomColor.rgb;
	outColor = PerformColorCorrection( outColor, fbTexCoord, ColorCorrectionVolumeTexture0, ColorCorrectionVolumeTexture1,
									   ColorCorrectionVolumeTexture2, ColorCorrectionVolumeTexture3, c );
	outColor = FinalOutput( outColor, 0, PIXEL_FOG_TYPE_NONE, TONEMAP_SCALE_NONE, c );

	// Go to linear since we're forced to do an sRGB write on OpenGL in ps2b
	#if ( LINEAR_OUTPUT == 1 )
	{
		#if AA_ENABLE == 1
			outColor.rgb = float3( SrgbGammaToLinear( outColor.r ), SrgbGammaToLinear( outColor.g ), SrgbGammaToLinear( outColor.b ) );
		#else
			outColor = GammaToLinear( outColor );
		#endif
	}
	#endif

	return outColor;
}
