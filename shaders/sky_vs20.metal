// Port of sky_vs20.fxc. Rules: PORTING.md.
// HLSL: materialsystem/stdshaders/sky_vs20.fxc.
// (no STATIC or DYNAMIC combos)

// Valve's build passes /DSHADER_MODEL_VS_2_0=1 for a vs20 program; the loader does not (yet).
#ifndef SHADER_MODEL_VS_2_0
#define SHADER_MODEL_VS_2_0 1
#endif
#include "common_vs_fxc.metal"

#define g_vTextureSizeInfo			(c.vc[SHADER_SPECIFIC_CONST_0])
#define g_mBaseTexCoordTransform	(c.vc + SHADER_SPECIFIC_CONST_1)	// float4 [2]
												//SHADER_SPECIFIC_CONST_2

#define TEXEL_XINCR (g_vTextureSizeInfo.x)
#define TEXEL_YINCR (g_vTextureSizeInfo.y)
#define U_TO_PIXEL_COORD_SCALE (g_vTextureSizeInfo.z)
#define V_TO_PIXEL_COORD_SCALE (g_vTextureSizeInfo.w)

// The HLSL's VS_INPUT, filled from SourceVertex at the top of vertexMain.
struct VS_INPUT
{
	float4 vPos;			// POSITION
	float2 vTexCoord0;		// TEXCOORD0
};

// HLSL float2 fields are the .xy of a float4 here (rule 6).
struct VS_OUTPUT
{
	float4 projPos [[position]];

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

static VS_OUTPUT vertexMain( SourceVertex sourceVertex, constant SourceConstants &c )
{
	const VS_INPUT v = { sourceVertex.position, sourceVertex.texcoord[0].xy };

	VS_OUTPUT o = {};

	o.projPos = mul4x4( v.vPos, cModelViewProj );

	float4 vTexCoordInput = float4( v.vTexCoord0.x, v.vTexCoord0.y, 0.0f, 1.0f );
	float2 vTexCoord;
	vTexCoord.x = dot( vTexCoordInput.xyzw, g_mBaseTexCoordTransform[0] );
	vTexCoord.y = dot( vTexCoordInput.xyzw, g_mBaseTexCoordTransform[1] );

//#if defined( _X360 )
//	o.baseTexCoord.xy = vTexCoord.xy;
//#else
	// Compute quantities needed for pixel shader texture lerping
	o.baseTexCoord00.x = vTexCoord.x - TEXEL_XINCR;
	o.baseTexCoord00.y = vTexCoord.y - TEXEL_YINCR;
	o.baseTexCoord10.x = vTexCoord.x + TEXEL_XINCR;
	o.baseTexCoord10.y = vTexCoord.y - TEXEL_YINCR;

	o.baseTexCoord01.x = vTexCoord.x - TEXEL_XINCR;
	o.baseTexCoord01.y = vTexCoord.y + TEXEL_YINCR;
	o.baseTexCoord11.x = vTexCoord.x + TEXEL_XINCR;
	o.baseTexCoord11.y = vTexCoord.y + TEXEL_YINCR;

	o.baseTexCoord_In_Pixels.xy = o.baseTexCoord00.xy;
	o.baseTexCoord_In_Pixels.x *= U_TO_PIXEL_COORD_SCALE;
	o.baseTexCoord_In_Pixels.y *= V_TO_PIXEL_COORD_SCALE;
//#endif

	return o;
}
