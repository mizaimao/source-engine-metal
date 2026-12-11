// Port of sprite_vs20.fxc. Rules: PORTING.md.
//  STATIC: "VERTEXCOLOR"			"0..1"
//  STATIC: "SRGB"			"0..1"
//	DYNAMIC: "DOWATERFOG"				"0..1"

// Valve's build passes /DSHADER_MODEL_VS_2_0=1 for a vs20 program; the loader does not (yet).
#ifndef SHADER_MODEL_VS_2_0
#define SHADER_MODEL_VS_2_0 1
#endif
#include "common_vs_fxc.metal"

constant int g_FogType			= DOWATERFOG;
constant bool g_bVertexColor     = VERTEXCOLOR ? true : false;

// HLSL VS_INPUT:
//	float4 vPos				: POSITION;		v.position
//	float4 vColor			: COLOR0;		v.color
//	float4 vTexCoord0		: TEXCOORD0;	v.texcoord[0]

struct VS_OUTPUT {
    float4 projPos [[position]];						// Projection-space position
    // float fog : FOG left out (PORTING.md rule 6)
    float4 baseTexCoord [[user(TEXCOORD0)]];			// HALF2 Base texture coordinate
    float4 color [[user(TEXCOORD2)]];					// Vertex color (from lighting or unlit)

    float4 worldPos_projPosZ [[user(TEXCOORD7)]];		// Necessary for pixel fog
};


static VS_OUTPUT vertexMain(SourceVertex v, constant SourceConstants &c) {
	VS_OUTPUT o = {};

	float3 worldPos;
	worldPos = mul4x3( v.position, cModel[0] );

	// Transform into projection space
	float4 projPos = mul4x4( float4( worldPos, 1 ), cViewProj );
	o.projPos = projPos;
	projPos.z = dot( float4( worldPos, 1 ), cViewProjZ );

	o.worldPos_projPosZ = float4( worldPos.xyz, projPos.z );

	// o.fog = CalcFog( worldPos, projPos, g_FogType ); (FOG left out, so g_FogType is unused)
	if ( g_bVertexColor )
	{
		// Assume that this is unlitgeneric if you are using vertex color.
#if SRGB
		o.color.rgba = GammaToLinear( v.color.rgba );
#else
		o.color.rgba = v.color.rgba;
#endif
	}

	// Base texture coordinates
	o.baseTexCoord.xy = v.texcoord[0].xy;

	return o;
}
