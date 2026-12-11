// Port of depthwrite_vs20.fxc. Rules: PORTING.md.
// HLSL: materialsystem/stdshaders/depthwrite_vs20.fxc.
//	STATIC: "ONLY_PROJECT_POSITION"	"0..1" [XBOX]
//	STATIC: "ONLY_PROJECT_POSITION"	"0..0" [PC]
//  STATIC: "COLOR_DEPTH"			"0..1"

//	DYNAMIC: "COMPRESSED_VERTS"		"0..1"
//	DYNAMIC: "SKINNING"				"0..1"
//  DYNAMIC: "MORPHING"				"0..1"  [vs30]

// Valve's build passes /DSHADER_MODEL_VS_2_0=1 for a vs20 program; the loader does not (yet).
#ifndef SHADER_MODEL_VS_2_0
#define SHADER_MODEL_VS_2_0 1
#endif
#include "common_vs_fxc.metal"

constant bool g_bSkinning = SKINNING ? true : false;

// SHADER_MODEL_VS_3_0 only: cMorphTargetTextureDim (SHADER_SPECIFIC_CONST_6), cMorphSubrect
// (SHADER_SPECIFIC_CONST_7) and morphSampler left out.


// HLSL VS_INPUT, read from SourceVertex:
//	float4 vPos					: POSITION;		v.position
//	float2 vTexCoord			: TEXCOORD0;	v.texcoord[0].xy
//	float4 vBoneWeights			: BLENDWEIGHT;	v.blendWeight
//	float4 vBoneIndices			: BLENDINDICES;	v.blendIndices
//	float3 vPosFlex				: POSITION1;	v.positionFlex.xyz	(Position delta stream)
//	(SHADER_MODEL_VS_3_0 only: float vVertexID : POSITION2)

struct VS_OUTPUT
{
    float4 projPos				[[position]];			// HLSL: float4 vProjPos : POSITION

#if (ONLY_PROJECT_POSITION == 0) //360 sometimes runs without the pixel shader component, but has to patch this output if it does.
	float4 texCoord				[[user(TEXCOORD0)]];	// float2
#endif

#if COLOR_DEPTH
	float4 vWorldPos_projPosZ	[[user(TEXCOORD1)]];
#endif

};

static VS_OUTPUT vertexMain( SourceVertex v, constant SourceConstants &c )
{
	VS_OUTPUT o = {};
	float3 vWorldPos;
	float4 vPosition = v.position;

#if !defined( SHADER_MODEL_VS_3_0 ) || !MORPHING
	{
		// HLSL passes vPosition.xyz as the inout argument.
		float3 vPositionXYZ = vPosition.xyz;
		ApplyMorph( v.positionFlex.xyz, vPositionXYZ, c );
		vPosition.xyz = vPositionXYZ;
	}
#else
#error "vs30 morph-texture ApplyMorph (MORPHING) not ported: vs30 only"
#endif

	SkinPosition( g_bSkinning, vPosition, v.blendWeight, v.blendIndices, vWorldPos, c );

	float4 vProjPos = mul4x4( float4( vWorldPos, 1.0f ), cViewProj );

	o.projPos    = vProjPos;

#if (ONLY_PROJECT_POSITION == 0)
	o.texCoord.xy   = v.texcoord[0].xy;
#endif

#if ( COLOR_DEPTH && !ONLY_PROJECT_POSITION )
	o.vWorldPos_projPosZ.z = vProjPos.z;
	o.vWorldPos_projPosZ.w = vProjPos.w;
#endif

	return o;
}
