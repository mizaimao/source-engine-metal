// Port of shadow_vs20.fxc. Rules: PORTING.md.
//	DYNAMIC: "DOWATERFOG"				"0..1"

// Valve's build passes /DSHADER_MODEL_VS_2_0=1 for a vs20 program; the loader does not (yet).
#ifndef SHADER_MODEL_VS_2_0
#define SHADER_MODEL_VS_2_0 1
#endif
#include "common_vs_fxc.metal"

constant int g_FogType = DOWATERFOG;

#define cBaseTexCoordTransform	(c.vc + SHADER_SPECIFIC_CONST_0)	// float4 [2]
#define cTextureJitter			(c.vc + SHADER_SPECIFIC_CONST_2)	// float4 [2]

// HLSL VS_INPUT:
//	float4 vPos				: POSITION;		v.position
//	float4 vColor			: COLOR0;		v.color
//	float4 vTexCoord0		: TEXCOORD0;	v.texcoord[0]

struct VS_OUTPUT {
    float4 projPos [[position]];						// projPos : POSITION
    // float fog : FOG left out (PORTING.md rule 6)
    float4 texCoord0 [[user(TEXCOORD0)]];				// float2
    float4 texCoord1 [[user(TEXCOORD1)]];				// float2
    float4 texCoord2 [[user(TEXCOORD2)]];				// float2
    float4 texCoord3 [[user(TEXCOORD3)]];				// float2
    float4 texCoord4 [[user(TEXCOORD4)]];				// float2
    float4 worldPos_projPosZ [[user(TEXCOORD5)]];		// HALF4
    float4 shadowColor [[user(COLOR0)]];
    float4 fogFactorW [[user(COLOR1)]];
};

static VS_OUTPUT vertexMain(SourceVertex v, constant SourceConstants &c) {
	VS_OUTPUT o = {};

	float3 worldNormal, worldPos;
	float2 texCoord;
	worldPos = mul4x3( v.position, cModel[0] );
	float4 projPos = mul4x4( float4( worldPos, 1 ), cViewProj );
	o.projPos = projPos;
	projPos.z = dot( float4( worldPos, 1 ), cViewProjZ );

	// NOTE: CalcFog returns 1 for non-water fog, so it's ok to use fog
	// It returns the real fog for range fog, since we do vertex fog
	o.fogFactorW = float4( CalcFog( worldPos, projPos.xyz, g_FogType, c ) );
	// o.fog = o.fogFactorW; (FOG left out)
	o.shadowColor = v.color;
	o.worldPos_projPosZ = float4( worldPos, projPos.z );

	texCoord.x = dot( v.texcoord[0], cBaseTexCoordTransform[0] );
	texCoord.y = dot( v.texcoord[0], cBaseTexCoordTransform[1] );

	o.texCoord0.xy = texCoord;
	o.texCoord1.xy = texCoord + cTextureJitter[0].xy;
	o.texCoord2.xy = texCoord - cTextureJitter[0].xy;
	o.texCoord3.xy = texCoord + cTextureJitter[1].xy;
	o.texCoord4.xy = texCoord - cTextureJitter[1].xy;

	// PORTING.md rule 7: OpenGL clamps COLOR0 and COLOR1.
	o.shadowColor = saturate( o.shadowColor );
	o.fogFactorW = saturate( o.fogFactorW );
	return o;
}
