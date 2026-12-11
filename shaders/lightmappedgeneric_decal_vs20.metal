// DYNAMIC: "DOWATERFOG"	"0..1"

// Port of lightmappedgeneric_decal_vs20.fxc. Rules: PORTING.md.
// HLSL: materialsystem/stdshaders/lightmappedgeneric_decal_vs20.fxc.
// Drawn with lightmappedgeneric_decal_ps20b, in the first pass of
// DecalBaseTimesLightmapAlphaBlendSelfIllum_dx9.cpp.

// Valve's build passes /DSHADER_MODEL_VS_2_0=1 for a vs20 program; kept as the other files have it.
#ifndef SHADER_MODEL_VS_2_0
#define SHADER_MODEL_VS_2_0 1
#endif
#include "common_vs_fxc.metal"

constant int g_FogType	= DOWATERFOG;

#define cShaderConst0	(c.vc[SHADER_SPECIFIC_CONST_0])
#define cShaderConst1	(c.vc[SHADER_SPECIFIC_CONST_1])

// The HLSL's VS_INPUT, filled from SourceVertex at the top of vertexMain.
struct VS_INPUT
{
	float4 vPos;			// POSITION
	float4 vTexCoord0;		// TEXCOORD0
	float4 vTexCoord1;		// TEXCOORD1
	float2 vTexCoord2;		// TEXCOORD2

	float4 vColor;			// COLOR0
};

// HLSL float2 fields are the .xy of a float4 here (rule 6). The FOG output is left out (rule 6).
struct VS_OUTPUT
{
	float4 projPos [[position]];					// HLSL: vProjPos : POSITION
	float4 vTexCoord0 [[user(TEXCOORD0)]];		// float2
	float4 vTexCoord1 [[user(TEXCOORD1)]];		// float2
	float4 vTexCoord2 [[user(TEXCOORD2)]];		// float2
	float4 vTexCoord3 [[user(TEXCOORD3)]];		// float2

	float4 worldPos_projPosZ [[user(TEXCOORD4)]];		// Necessary for pixel fog

	float4 vColor [[user(COLOR0)]];

	float4 fogFactorW [[user(COLOR1)]];
};


static VS_OUTPUT vertexMain( SourceVertex sourceVertex, constant SourceConstants &c )
{
	const VS_INPUT v = {
		sourceVertex.position, sourceVertex.texcoord[0], sourceVertex.texcoord[1],
		sourceVertex.texcoord[2].xy, sourceVertex.color
	};

	VS_OUTPUT o = {};

	float3 worldPos;
	worldPos = mul4x3( v.vPos, cModel[0] );
	float4 vProjPos = mul4x4( float4( worldPos, 1 ), cViewProj );
	o.projPos = vProjPos;		// HLSL: o.vProjPos
	vProjPos.z = dot( float4( worldPos, 1 ), cViewProjZ );

	o.worldPos_projPosZ = float4( worldPos.xyz, vProjPos.z );

	// HLSL passes the float4 vProjPos to a float3 parameter (truncated to .xyz) and assigns the
	// float result to a float4 (replicated).
	o.fogFactorW = float4( CalcFog( worldPos, vProjPos.xyz, g_FogType, c ) );
	// o.fog (FOG) left out: rule 6.


	// Compute the texture coordinates given the offset between
	// each bumped lightmap
	float2 offset;
	offset.x = v.vTexCoord2.x;
	offset.y = 0.0f;

	// HLSL dot( float4, float4 ): the whole of TEXCOORD0, whose missing components read 0 and 1.
	o.vTexCoord0.x = dot( v.vTexCoord0, cShaderConst0 );
	o.vTexCoord0.y = dot( v.vTexCoord0, cShaderConst1 );

	o.vTexCoord1.xy = offset + v.vTexCoord1.xy;
	o.vTexCoord2.xy = (offset * 2.0) + v.vTexCoord1.xy;
	o.vTexCoord3.xy = (offset * 3.0) + v.vTexCoord1.xy;

	o.vColor = v.vColor;

	// Rule 7: ToGL passes COLOR0 and COLOR1 through OpenGL's clamped vertex colors.
	o.vColor = saturate( o.vColor );
	o.fogFactorW = saturate( o.fogFactorW );

	return o;
}
