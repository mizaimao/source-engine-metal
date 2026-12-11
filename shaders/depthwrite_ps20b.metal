// Port of depthwrite_ps2x.fxc for the ps20b label. Rules: PORTING.md.
// HLSL: materialsystem/stdshaders/depthwrite_ps2x.fxc.
//  STATIC: "COLOR_DEPTH"					"0..1"

//	DYNAMIC: "ALPHACLIP"					"0..1"

// The HLSL includes no header (not even common_ps_fxc.h) and reads no SHADER_MODEL_* macro;
// source_common.metal is included only for SourceConstants, the sampler types and tex2D.
#include "source_common.metal"

#define g_AlphaThreshold	(c.pc[0].x)			// HLSL: const float g_AlphaThreshold : register( c0 );

#define g_vNearFarPlanes	(c.pc[1].xy)		// HLSL: const float2 g_vNearFarPlanes : register( c1 );
	#define g_flNearPlane			g_vNearFarPlanes.x
	#define g_flFarPlane			g_vNearFarPlanes.y

struct PS_INPUT
{
	float4 fragCoord			[[position]];

#if ALPHACLIP
	float4 texCoord0			[[user(TEXCOORD0)]];	// float2
#endif

#if COLOR_DEPTH
	float4 vWorldPos_projPosZ	[[user(TEXCOORD1)]];
#endif
};

struct PS_SAMPLERS
{
	SOURCE_SAMPLER_2D( BaseTextureSampler, 0 );		// HLSL: sampler BaseTextureSampler : register( s0 );
};

static float4 pixelMain( PS_INPUT i, PS_SAMPLERS s, constant SourceConstants &c )
{
	float4 color = float4( 1, 0, 0, 1 );	// opaque alpha....the color doesn't matter for this shader

#if ALPHACLIP
	color = tex2D( SAMPLER_2D( s, BaseTextureSampler ), i.texCoord0.xy );

	if ( color.a - g_AlphaThreshold < 0 )	// HLSL: clip( color.a - g_AlphaThreshold );
		discard_fragment();

#endif

#if ( COLOR_DEPTH == 1 )

	return float4( i.vWorldPos_projPosZ.w / g_flFarPlane, 0.0, 0.0, 1.0 );

#else

	return color;

#endif
}
