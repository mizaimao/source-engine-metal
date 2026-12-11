// Port of unlittwotexture_vs20.fxc. Rules: PORTING.md.
// HLSL: materialsystem/stdshaders/unlittwotexture_vs20.fxc.
//	DYNAMIC: "COMPRESSED_VERTS"		"0..1"
//	DYNAMIC: "DOWATERFOG"			"0..1"
//	DYNAMIC: "SKINNING"				"0..1"

// Valve's build passes /DSHADER_MODEL_VS_2_0=1 for a vs20 program; the loader does not (yet).
#ifndef SHADER_MODEL_VS_2_0
#define SHADER_MODEL_VS_2_0 1
#endif
#include "common_vs_fxc.metal"

constant bool g_bSkinning		= SKINNING ? true : false;
constant int  g_FogType			= DOWATERFOG;

#define cBaseTexCoordTransform		(c.vc + SHADER_SPECIFIC_CONST_0)	// float4 [2]
#define cBaseTexCoordTransform2		(c.vc + SHADER_SPECIFIC_CONST_2)	// float4 [2]

// HLSL VS_INPUT, read from SourceVertex:
//	float4 vPos				: POSITION;		v.position
//	float4 vBoneWeights		: BLENDWEIGHT;	v.blendWeight
//	float4 vBoneIndices		: BLENDINDICES;	v.blendIndices
//	// make these float2's and stick the [n n 0 1] in the dot math.
//	float4 vTexCoord0		: TEXCOORD0;	v.texcoord[0]

// HLSL HALF2 fields are the .xy of a float4 here (rule 6).
struct VS_OUTPUT
{
	float4 projPos					[[position]];			// Projection-space position
	// float fog : FOG left out (PORTING.md rule 6)
	float4 baseTexCoord				[[user(TEXCOORD0)]];	// HALF2: Base texture coordinate
	float4 baseTexCoord2			[[user(TEXCOORD1)]];	// HALF2: Base texture coordinate
	float4 worldPos_projPosZ		[[user(TEXCOORD7)]];	// Necessary for water fog dest alpha

	float4 vColor					[[user(COLOR0)]];
	float4 fogFactorW				[[user(COLOR1)]];
};

static VS_OUTPUT vertexMain( SourceVertex v, constant SourceConstants &c )
{
	VS_OUTPUT o = {};

	float4 vPosition = v.position;

	// Perform skinning
	float3 worldNormal, worldPos;
	SkinPosition(
		g_bSkinning,
		vPosition,
		v.blendWeight, v.blendIndices,
		worldPos, c );

	// Transform into projection space
	float4 vProjPos = mul4x4( float4( worldPos, 1 ), cViewProj );
	o.projPos = vProjPos;
	vProjPos.z = dot( float4( worldPos, 1 ), cViewProjZ );
	// HLSL passes the float4 vProjPos as CalcFog's float3 (.xyz).
	o.fogFactorW.w = CalcFog( worldPos, vProjPos.xyz, g_FogType, c );
	// o.fog = o.fogFactorW.w: FOG left out (PORTING.md rule 6)

	// Needed for water fog alpha;
	// FIXME: we shouldn't have to compute this all thie time.
	o.worldPos_projPosZ = float4( worldPos.xyz, vProjPos.z );

	// Base texture coordinates
	o.baseTexCoord.x = dot( v.texcoord[0], cBaseTexCoordTransform[0] );
	o.baseTexCoord.y = dot( v.texcoord[0], cBaseTexCoordTransform[1] );

	// Base texture coordinates
	o.baseTexCoord2.x = dot( v.texcoord[0], cBaseTexCoordTransform2[0] );
	o.baseTexCoord2.y = dot( v.texcoord[0], cBaseTexCoordTransform2[1] );

	o.vColor = cModulationColor;

	// COLOR0 and COLOR1 reach the pixel shader through OpenGL's clamped vertex colors (PORTING.md rule 7).
	o.vColor = saturate( o.vColor );
	o.fogFactorW = saturate( o.fogFactorW );

	return o;
}
