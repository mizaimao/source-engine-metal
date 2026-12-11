//	DYNAMIC: "DOWATERFOG"				"0..1"
//	STATIC: "ENVMAP_MASK"			"0..1"

// Port of ShatteredGlass_vs20.fxc (label shatteredglass_vs20). Rules: PORTING.md.
// HLSL: materialsystem/stdshaders/ShatteredGlass_vs20.fxc.

// Valve's build passes /DSHADER_MODEL_VS_2_0=1 for a vs20 program; the loader does not (yet).
#ifndef SHADER_MODEL_VS_2_0
#define SHADER_MODEL_VS_2_0 1
#endif
#include "common_vs_fxc.metal"

constant int g_FogType					= DOWATERFOG;
constant bool g_UseSeparateEnvmapMask	= ENVMAP_MASK;

#define cBaseTexCoordTransform			(c.vc + SHADER_SPECIFIC_CONST_0)	// float4 [2]
#define cDetailTexCoordTransform		(c.vc + SHADER_SPECIFIC_CONST_2)	// float4 [2]

// The HLSL's VS_INPUT, filled from SourceVertex at the top of vertexMain.
struct VS_INPUT
{
	float3 vPos;						// POSITION
	float4 vNormal;						// NORMAL
	float2 vBaseTexCoord;				// TEXCOORD0
	float2 vLightmapTexCoord;			// TEXCOORD1
	float2 vDetailTexCoord;				// TEXCOORD2
};

// HLSL float2 and float3 fields are the .xy and .xyz of a float4 here (rule 6). The FOG output is
// left out (rule 6).
struct VS_OUTPUT
{
	float4 projPos [[position]];
	float4 baseTexCoord [[user(TEXCOORD0)]];			// float2
	float4 detailTexCoord [[user(TEXCOORD1)]];			// float2
	float4 lightmapTexCoord [[user(TEXCOORD2)]];		// float2
	float4 envmapMaskTexCoord [[user(TEXCOORD3)]];		// float2
	float4 worldPos_projPosZ [[user(TEXCOORD4)]];
	float4 worldNormal [[user(TEXCOORD5)]];				// float3
	float4 vertexColor [[user(COLOR0)]];				// HLSL: COLOR
	float4 fogFactorW [[user(COLOR1)]];
};

static VS_OUTPUT vertexMain( SourceVertex sourceVertex, constant SourceConstants &c )
{
	const VS_INPUT v = {
		sourceVertex.position.xyz, sourceVertex.normal, sourceVertex.texcoord[0].xy,
		sourceVertex.texcoord[1].xy, sourceVertex.texcoord[2].xy
	};

	VS_OUTPUT o = {};

	float3 vObjNormal;
	DecompressVertex_Normal( v.vNormal, vObjNormal );

	float4 projPos;
	projPos = mul4x4( float4( v.vPos, 1 ), cModelViewProj );
	o.projPos = projPos;
	projPos.z = dot( float4( v.vPos, 1 ), cModelViewProjZ );

	o.worldPos_projPosZ.w = projPos.z;
	o.worldPos_projPosZ.xyz = mul4x3( float4( v.vPos, 1 ), cModel[0] );
	o.worldNormal.xyz = mul3x3( vObjNormal, cModel[0] );
	// HLSL dot( float2, float4 ): the float4 is truncated to .xy
	o.baseTexCoord.x = dot( v.vBaseTexCoord, cBaseTexCoordTransform[0].xy ) + cBaseTexCoordTransform[0].w;
	o.baseTexCoord.y = dot( v.vBaseTexCoord, cBaseTexCoordTransform[1].xy ) + cBaseTexCoordTransform[1].w;
	o.detailTexCoord.x = dot( v.vDetailTexCoord, cDetailTexCoordTransform[0].xy ) + cDetailTexCoordTransform[0].w;
	o.detailTexCoord.y = dot( v.vDetailTexCoord, cDetailTexCoordTransform[1].xy ) + cDetailTexCoordTransform[1].w;
	o.envmapMaskTexCoord.x = dot( v.vDetailTexCoord, cDetailTexCoordTransform[0].xy ) + cDetailTexCoordTransform[0].w;
	o.envmapMaskTexCoord.y = dot( v.vDetailTexCoord, cDetailTexCoordTransform[1].xy ) + cDetailTexCoordTransform[1].w;
	o.lightmapTexCoord.xy = v.vLightmapTexCoord;



	// HLSL passes the float4 projPos to a float3 parameter (truncated to .xyz) and assigns the
	// float result to a float4 (replicated).
	o.fogFactorW = float4( CalcFog( o.worldPos_projPosZ.xyz, projPos.xyz, g_FogType, c ) );
	// o.fog = o.fogFactorW: FOG left out (rule 6).
	o.vertexColor = cModulationColor;

	// COLOR0 and COLOR1 reach the pixel shader through OpenGL's clamped vertex colors (rule 7).
	o.vertexColor = saturate( o.vertexColor );
	o.fogFactorW = saturate( o.fogFactorW );

	return o;
}
