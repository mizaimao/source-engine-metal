// Port of lightmappedreflective_vs20.fxc. Rules: PORTING.md.
// The vertex program of LightmappedReflective (lightmappedreflective.cpp), paired with
// lightmappedreflective_ps20b.
// STATIC: "BASETEXTURE"				"0..1"

// Valve's build passes /DSHADER_MODEL_VS_2_0=1 for a vs20 program; the loader does not (yet).
#ifndef SHADER_MODEL_VS_2_0
#define SHADER_MODEL_VS_2_0 1
#endif

#include "common_vs_fxc.metal"

#define cBumpTexCoordTransform	(c.vc + SHADER_SPECIFIC_CONST_1)	// float4 [2]
#define cBaseTextureTransform	(c.vc + SHADER_SPECIFIC_CONST_3)	// float4 [2]

// HLSL VS_INPUT, read from SourceVertex:
//	float4 vPos							: POSITION;		v.position
//	float4 vNormal						: NORMAL;		v.normal
//	float4 vBaseTexCoord				: TEXCOORD0;	v.texcoord[0]
//	float2 vLightmapTexCoord			: TEXCOORD1;	v.texcoord[1].xy
//	float2 vLightmapTexCoordOffset		: TEXCOORD2;	v.texcoord[2].xy
//	float3 vTangentS					: TANGENT;		v.tangent.xyz
//	float3 vTangentT					: BINORMAL0;	v.binormal.xyz

// HLSL float and float3 fields are the .x and .xyz of a float4 here (rule 6).
struct VS_OUTPUT
{
	float4 projPos						[[position]];			// HLSL: vProjPos_POSITION
	// float vFog : FOG left out (PORTING.md rule 6)
	float4 vBumpTexCoordXY_vTexCoordXY	[[user(TEXCOORD0)]];
	float4 vTangentEyeVect				[[user(TEXCOORD1)]];	// float3
	float4 vReflectXY_vRefractYX		[[user(TEXCOORD2)]];
	float4 W							[[user(TEXCOORD3)]];	// float
	float4 vProjPos						[[user(TEXCOORD4)]];
	float4 screenCoord					[[user(TEXCOORD5)]];	// float
#if BASETEXTURE
	float4 lightmapTexCoord1And2		[[user(TEXCOORD6)]];	// HALF4
	float4 lightmapTexCoord3			[[user(TEXCOORD7)]];	// HALF4
#endif
	float4 fogFactorW					[[user(COLOR1)]];
};

static VS_OUTPUT vertexMain( SourceVertex v, constant SourceConstants &c )
{
	VS_OUTPUT o = {};

	float3 vObjNormal;
	DecompressVertex_Normal( v.normal, vObjNormal );

	// Projected position
	float4 vProjPos = mul4x4( v.position, cModelViewProj );
	o.vProjPos = o.projPos = vProjPos;

	// Project tangent basis
	// HLSL: "float2 vProjTangentS = mul( v.vTangentS, cViewProj );", a float3 times a float4x4: the
	// first three rows of the matrix, and the float4 result truncated to .xy. Neither value is used.
	float2 vProjTangentS = mul3x3( v.tangent.xyz, cViewProj ).xy;
	float2 vProjTangentT = mul3x3( v.binormal.xyz, cViewProj ).xy;

	// Map projected position to the reflection texture
	float2 vReflectPos;
	vReflectPos.x = -vProjPos.x;
	vReflectPos.y = -vProjPos.y; // invert Y
	vReflectPos = (vReflectPos + vProjPos.w) * 0.5f;

	// Map projected position to the refraction texture
	float2 vRefractPos;
	vRefractPos.x = vProjPos.x;
	vRefractPos.y = -vProjPos.y; // invert Y
	vRefractPos = (vRefractPos + vProjPos.w) * 0.5f;

	// Reflection transform
	o.vReflectXY_vRefractYX = float4( vReflectPos.x, vReflectPos.y, vRefractPos.y, vRefractPos.x );
	o.W.x = vProjPos.w;

	o.screenCoord.x = vProjPos.x;

	// Compute fog based on the position
	float3 vWorldPos = mul4x3( v.position, cModel[0] );
	// HLSL assigns the float CalcFog returns to the float4 fogFactorW, which replicates it.
	o.fogFactorW = float4( CalcFog( vWorldPos, vProjPos.xyz, FOGTYPE_RANGE, c ) );
	// o.vFog = o.fogFactorW: FOG left out (PORTING.md rule 6)

	// Eye vector
	float3 vWorldEyeVect = cEyePos - vWorldPos;
	o.W.yzw = vWorldEyeVect;	// for fog by distance, see FogDistance in common_ps_fxc.metal
	// Transform to the tangent space
	o.vTangentEyeVect.x = dot( vWorldEyeVect, v.tangent.xyz );
	o.vTangentEyeVect.y = dot( vWorldEyeVect, v.binormal.xyz );
	o.vTangentEyeVect.z = dot( vWorldEyeVect, vObjNormal );

	// Tranform bump coordinates
	o.vBumpTexCoordXY_vTexCoordXY.x = dot( v.texcoord[0], cBumpTexCoordTransform[0] );
	o.vBumpTexCoordXY_vTexCoordXY.y = dot( v.texcoord[0], cBumpTexCoordTransform[1] );

#if BASETEXTURE
	o.vBumpTexCoordXY_vTexCoordXY.z = dot( v.texcoord[0], cBaseTextureTransform[0] );
	o.vBumpTexCoordXY_vTexCoordXY.w = dot( v.texcoord[0], cBaseTextureTransform[1] );

	o.lightmapTexCoord1And2.xy = v.texcoord[1].xy + v.texcoord[2].xy;

	float2 lightmapTexCoord2 = o.lightmapTexCoord1And2.xy + v.texcoord[2].xy;
	float2 lightmapTexCoord3 = lightmapTexCoord2 + v.texcoord[2].xy;

	// reversed component order
	o.lightmapTexCoord1And2.w = lightmapTexCoord2.x;
	o.lightmapTexCoord1And2.z = lightmapTexCoord2.y;

	o.lightmapTexCoord3.xy = lightmapTexCoord3;
#else
	o.vBumpTexCoordXY_vTexCoordXY.z = 0.0f;
	o.vBumpTexCoordXY_vTexCoordXY.w = 0.0f;
#endif

	// COLOR1 reaches the pixel shader through OpenGL's clamped vertex colors (PORTING.md rule 7).
	o.fogFactorW = saturate( o.fogFactorW );

	return o;
}
