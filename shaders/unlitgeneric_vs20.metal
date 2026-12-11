// Port of unlitgeneric_vs20.fxc. Rules: PORTING.md.
// HLSL: materialsystem/stdshaders/unlitgeneric_vs20.fxc.
// STATIC: "VERTEXCOLOR"			"0..1"
// DYNAMIC: "COMPRESSED_VERTS"		"0..1"
// DYNAMIC: "DOWATERFOG"			"0..1"
// DYNAMIC: "SKINNING"				"0..1"

// Valve's build passes /DSHADER_MODEL_VS_2_0=1 for a vs20 program; kept as the other files have it.
#ifndef SHADER_MODEL_VS_2_0
#define SHADER_MODEL_VS_2_0 1
#endif
#include "common_vs_fxc.metal"

constant int g_FogType			= DOWATERFOG;
constant bool g_bSkinning		= SKINNING ? true : false;

#define cBaseTextureTransform		(c.vc + SHADER_SPECIFIC_CONST_0)	// float4 [2]
#define cMaskTextureTransform		(c.vc + SHADER_SPECIFIC_CONST_2)	// float4 [2]
#define cDetailTextureTransform		(c.vc + SHADER_SPECIFIC_CONST_4)	// float4 [2]
#define g_vVertexColor				(c.vc[SHADER_SPECIFIC_CONST_6])

// HLSL VS_INPUT, read from SourceVertex:
//	float4 vPos			: POSITION;		v.position
//	float4 vBoneWeights	: BLENDWEIGHT;	v.blendWeight
//	float4 vBoneIndices	: BLENDINDICES;	v.blendIndices
//	float4 vNormal		: NORMAL;		v.normal
// #if VERTEXCOLOR
//	float4 vColor		: COLOR0;		v.color
// #endif
//	float4 vTexCoord0	: TEXCOORD0;	v.texcoord[0]

// HLSL float2 fields are the .xy of a float4 here (rule 6).
struct VS_OUTPUT
{
	float4 projPos				[[position]];			// HLSL: vProjPos : POSITION
	float4 vTexCoord0			[[user(TEXCOORD0)]];	// float2
	float4 vTexCoord1			[[user(TEXCOORD1)]];	// float2
	float4 vTexCoord2			[[user(TEXCOORD2)]];	// float2
	float4 vTexCoord3			[[user(TEXCOORD3)]];	// float2

	float4 vColor				[[user(COLOR0)]];
	float4 fogFactorW			[[user(COLOR1)]];

	// float fog : FOG left out (PORTING.md rule 6)

	float4 worldPos_projPosZ	[[user(TEXCOORD7)]];	// Necessary for pixel fog
};


static VS_OUTPUT vertexMain( SourceVertex v, constant SourceConstants &c )
{
	VS_OUTPUT o = {};

	float3 worldPos;
	float3 worldNormal;

	//------------------------------------------------------------------------------
	// Vertex blending
	//------------------------------------------------------------------------------
	SkinPosition( g_bSkinning, v.position, v.blendWeight, v.blendIndices, worldPos, c );

	float4 vProjPos = mul4x4( float4( worldPos, 1 ), cViewProj );
	o.projPos = vProjPos;
	// HLSL: "vProjPos = dot( float4( worldPos, 1 ), cViewProjZ );" fills all four components.
	vProjPos = float4( dot( float4( worldPos, 1 ), cViewProjZ ) );
	o.worldPos_projPosZ = float4( worldPos.xyz, vProjPos.z );

	//------------------------------------------------------------------------------
	// Fog
	//------------------------------------------------------------------------------
	// HLSL: "o.fogFactorW = CalcFog( worldPos, vProjPos, g_FogType );": the float4 vProjPos goes in as
	// a float3 (.xyz) and the float result fills all four components.
	o.fogFactorW = float4( CalcFog( worldPos, vProjPos.xyz, g_FogType, c ) );
	// o.fog = o.fogFactorW: FOG left out (PORTING.md rule 6)

	//------------------------------------------------------------------------------
	// Texture coord transforms
	//------------------------------------------------------------------------------
	// HLSL: "o.vTexCoord0 = mul( v.vTexCoord0, (float2x4)cBaseTextureTransform );". The matrix's two
	// rows are the two registers, so fxc cuts the float4 texture coordinate to its .xy (a row vector
	// times a 2x4 matrix) and the float4 result to the float2 output. The game's compiled shader does
	// exactly this (mul, then mad with c48 and c49).
	o.vTexCoord0.xy = ( v.texcoord[0].x * cBaseTextureTransform[0] + v.texcoord[0].y * cBaseTextureTransform[1] ).xy;
	o.vTexCoord3.xy = ( v.texcoord[0].x * cDetailTextureTransform[0] + v.texcoord[0].y * cDetailTextureTransform[1] ).xy;

	o.vColor = cModulationColor;

#if VERTEXCOLOR
	// 0 or 1 for g_vVertexColor.x, eliminating a bool
	o.vColor = lerp( o.vColor, o.vColor * v.color, g_vVertexColor.x );
#endif

	// COLOR0 and COLOR1 reach the pixel shader through OpenGL's clamped vertex colors (PORTING.md rule 7).
	o.vColor = saturate( o.vColor );
	o.fogFactorW = saturate( o.fogFactorW );

	return o;
}
