// Port of windowimposter_vs20.fxc. Rules: PORTING.md.
// HLSL: materialsystem/stdshaders/windowimposter_vs20.fxc.
//	DYNAMIC: "DOWATERFOG"				"0..1"

//====== Copyright (c) 1996-2004, Valve Corporation, All rights reserved. =======
//
// Purpose:
//
//=============================================================================

// Valve's build passes /DSHADER_MODEL_VS_2_0=1 for a vs20 program; the loader does not (yet).
#ifndef SHADER_MODEL_VS_2_0
#define SHADER_MODEL_VS_2_0 1
#endif

#include "common_vs_fxc.metal"

constant int g_FogType = DOWATERFOG;		// HLSL: static const int

// The HLSL's VS_INPUT, filled from SourceVertex at the top of vertexMain.
struct VS_INPUT
{
	float3 vPos;			// POSITION
};

// HLSL float3 fields are the .xyz of a float4 here (rule 6).
struct VS_OUTPUT
{
	float4 projPos				[[position]];
	// float fog : FOG left out (PORTING.md rule 6)
	float4 eyeToVertVector		[[user(TEXCOORD0)]];	// float3
	float4 vertexColor			[[user(COLOR0)]];		// HLSL: COLOR

	float4 worldPos_projPosZ	[[user(TEXCOORD7)]];	// Necessary for pixel fog
};

static VS_OUTPUT vertexMain( SourceVertex sourceVertex, constant SourceConstants &c )
{
	const VS_INPUT v = { sourceVertex.position.xyz };

	VS_OUTPUT o = {};

	o.projPos = mul4x4( float4( v.vPos, 1 ), cModelViewProj );

	float3 worldPos = mul4x3( float4( v.vPos, 1 ), cModel[0] );
	o.worldPos_projPosZ = float4( worldPos.xyz, o.projPos.z );
	o.eyeToVertVector.xyz = worldPos - cEyePos;
	// o.fog = CalcFog( worldPos, o.projPos, g_FogType ): FOG left out (PORTING.md rule 6)
	o.vertexColor = cModulationColor;

	// COLOR0 reaches the pixel shader through OpenGL's clamped vertex colors (PORTING.md rule 7).
	o.vertexColor = saturate( o.vertexColor );

	return o;
}
