// Port of cable_vs20.fxc. Rules: PORTING.md.
// DYNAMIC: "DOWATERFOG"	"0..1"

// Valve's build passes /DSHADER_MODEL_VS_2_0=1 for a vs20 program; the loader does not (yet).
#ifndef SHADER_MODEL_VS_2_0
#define SHADER_MODEL_VS_2_0 1
#endif
#include "common_vs_fxc.metal"

constant int g_FogType	= DOWATERFOG;

// HLSL VS_INPUT:
//	float4 vPos		: POSITION;					v.position
//	float2 vTexCoord0	: TEXCOORD0;			v.texcoord[0].xy
//	float2 vTexCoord1	: TEXCOORD1;			v.texcoord[1].xy
//	float4 directionalLightColor : COLOR0;		v.color
//	float3 vTangentS	: TANGENT;				v.tangent.xyz
//	float3 vTangentT	: BINORMAL;				v.binormal.xyz

struct VS_OUTPUT {
    float4 projPos [[position]];						// vProjPos : POSITION (the renderer needs this name)
    float4 vTexCoord0 [[user(TEXCOORD0)]];				// float2
    float4 vTexCoord1 [[user(TEXCOORD1)]];				// float2

    float4 worldPos_projPosZ [[user(TEXCOORD7)]];		// Necessary for pixel fog

    float4 directionalLightColor [[user(COLOR0)]];

    float4 fogFactorW [[user(COLOR1)]];

    // float fog : FOG left out (PORTING.md rule 6)
};


static VS_OUTPUT vertexMain(SourceVertex v, constant SourceConstants &c) {
	VS_OUTPUT o = {};

	float3 worldPos;
	worldPos = mul4x3( v.position, cModel[0] );
	float4 vProjPos = mul4x4( float4( worldPos, 1 ), cViewProj );
	o.projPos = vProjPos;
	vProjPos.z = dot( float4( worldPos, 1 ), cViewProjZ );

	o.worldPos_projPosZ = float4( worldPos.xyz, vProjPos.z );

	o.fogFactorW = float4( CalcFog( worldPos, vProjPos.xyz, g_FogType, c ) );
	// o.fog = o.fogFactorW; (FOG left out)

	//------------------------------------------------------------------------------
	// Setup the tangent space
	//------------------------------------------------------------------------------

	// Get S crossed with T (call it R)
	float3 r = cross( v.tangent.xyz, v.binormal.xyz );

	// Normalize S (into s)
	float3 s = normalize( v.tangent.xyz );

	// Normalize R (into r)
	r = normalize( r );

	// Regenerate T (into t)
	float3 t = cross( r, v.tangent.xyz );

	// s and t are not used further, as in the HLSL.
	(void)s;
	(void)t;

	//------------------------------------------------------------------------------
	// Copy texcoords for the normal map and base texture
	//------------------------------------------------------------------------------
	o.vTexCoord0.xy = v.texcoord[0].xy;
	o.vTexCoord1.xy = v.texcoord[1].xy;

	// Pass the dirlight color through
	o.directionalLightColor = v.color;

	// PORTING.md rule 7: OpenGL clamps COLOR0 and COLOR1.
	o.directionalLightColor = saturate( o.directionalLightColor );
	o.fogFactorW = saturate( o.fogFactorW );
	return o;
}
