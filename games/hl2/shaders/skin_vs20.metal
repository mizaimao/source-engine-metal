// Port of skin_vs20.fxc. Rules: PORTING.md.
//======= Copyright (c) 1996-2007, Valve Corporation, All rights reserved. ======

//  STATIC: "DECAL"						"0..1" [vs30]
//  STATIC: "USE_STATIC_CONTROL_FLOW"	"0..1" [vs20]

//  DYNAMIC: "COMPRESSED_VERTS"			"0..1"
//	DYNAMIC: "DOWATERFOG"				"0..1"
//	DYNAMIC: "SKINNING"					"0..1"
//  DYNAMIC: "LIGHTING_PREVIEW"			"0..1" [PC]
//  DYNAMIC: "LIGHTING_PREVIEW"			"0..0" [XBOX]
//  DYNAMIC: "MORPHING"					"0..1" [vs30]
//  DYNAMIC: "NUM_LIGHTS"				"0..2" [vs20]

// If using static control flow on Direct3D, we should use the NUM_LIGHTS=0 combo
//  SKIP: $USE_STATIC_CONTROL_FLOW && ( $NUM_LIGHTS > 0 ) [vs20]

// Valve's build passes /DSHADER_MODEL_VS_2_0=1 for a vs20 program; the loader does not (yet).
#ifndef SHADER_MODEL_VS_2_0
#define SHADER_MODEL_VS_2_0 1
#endif

#include "common_vs_fxc.metal"

constant bool g_bSkinning		= SKINNING ? true : false;
constant int g_FogType			= DOWATERFOG;

#define cBaseTexCoordTransform		(c.vc + SHADER_SPECIFIC_CONST_0)	// float4 [2]: 0 & 1
#define cDetailTexCoordTransform	(c.vc + SHADER_SPECIFIC_CONST_4)	// float4 [2]: 4 & 5

// SHADER_MODEL_VS_3_0 only: cMorphTargetTextureDim, cMorphSubrect and morphSampler left out.


//-----------------------------------------------------------------------------
// Input vertex format
//-----------------------------------------------------------------------------
// HLSL VS_INPUT, read from SourceVertex:
//	float4 vPos				: POSITION;		v.position
//	float4 vBoneWeights		: BLENDWEIGHT;	v.blendWeight
//	float4 vBoneIndices		: BLENDINDICES;	v.blendIndices
//	float4 vNormal			: NORMAL;		v.normal
//	float4 vColor			: COLOR0;		v.color
//	float3 vSpecular		: COLOR1;		v.specular.xyz
//	float4 vTexCoord0		: TEXCOORD0;	v.texcoord[0]
//	float4 vTexCoord1		: TEXCOORD1;	v.texcoord[1]
//	float4 vTexCoord2		: TEXCOORD2;	v.texcoord[2]
//	float4 vTexCoord3		: TEXCOORD3;	v.texcoord[3]
//	float3 vTangentS		: TANGENT;		v.tangent.xyz
//	float3 vTangentT		: BINORMAL;		v.binormal.xyz
//	float4 vUserData		: TANGENT;		v.tangent
//	float4 vPosFlex			: POSITION1;	v.positionFlex
//	float4 vNormalFlex		: NORMAL1;		v.normalFlex
//	(SHADER_MODEL_VS_3_0 only: float vVertexID : POSITION2)

// tangentSpaceTranspose is an HLSL float3x3 at TEXCOORD3 to TEXCOORD5. Each of the three registers
// holds one column, as lightmappedgeneric_vs20.metal explains: TEXCOORD3 = ( row0.x, row1.x,
// row2.x ) and so on. skin_ps20b reads it the same way.
struct VS_OUTPUT
{
	// Stuff that isn't seen by the pixel shader
	float4 projPos					[[position]];
	// float fog : FOG left out (PORTING.md rule 6)

	// Stuff that is seen by the pixel shader
	float4 baseTexCoord				[[user(TEXCOORD0)]];			// includes detail tex coord
	float4 lightAtten				[[user(TEXCOORD1)]];			// float3
	float4 worldVertToEyeVector		[[user(TEXCOORD2)]];			// float3
	float4 tangentSpaceTranspose0	[[user(TEXCOORD3)]];			// float3x3 column 0 (.xyz)
	float4 tangentSpaceTranspose1	[[user(TEXCOORD4)]];			// column 1
	float4 tangentSpaceTranspose2	[[user(TEXCOORD5)]];			// column 2
	float4 worldPos_atten3			[[user(TEXCOORD6)]];
	float4 projPos_fWrinkleWeight	[[user(TEXCOORD7)]];
};

//-----------------------------------------------------------------------------
// Main shader entry point
//-----------------------------------------------------------------------------
static VS_OUTPUT vertexMain( SourceVertex v, constant SourceConstants &c )
{
	VS_OUTPUT o = {};

	float4 vPosition = v.position;
	float3 vNormal;
	float4 vTangent;
	DecompressVertex_NormalTangent( v.normal, v.tangent, vNormal, vTangent );

#if !defined( SHADER_MODEL_VS_3_0 ) || !MORPHING
	{
		// HLSL passes vPosition.xyz, vTangent.xyz and o.projPos_fWrinkleWeight.w as the inout and
		// out arguments, and the float4 vNormalFlex where a float3 is taken.
		float3 vPositionXYZ = vPosition.xyz;
		float3 vTangentXYZ = vTangent.xyz;
		float fWrinkleWeight = o.projPos_fWrinkleWeight.w;
		ApplyMorph( v.positionFlex, v.normalFlex.xyz,
			vPositionXYZ, vNormal, vTangentXYZ, fWrinkleWeight, c );
		vPosition.xyz = vPositionXYZ;
		vTangent.xyz = vTangentXYZ;
		o.projPos_fWrinkleWeight.w = fWrinkleWeight;
	}
#else
#error "vs30 morph-texture ApplyMorph (MORPHING) not ported: vs30 only"
#endif

	// Perform skinning
	float3 worldNormal, worldPos, worldTangentS, worldTangentT;
	SkinPositionNormalAndTangentSpace( g_bSkinning, vPosition, vNormal, vTangent,
		v.blendWeight, v.blendIndices, worldPos,
		worldNormal, worldTangentS, worldTangentT, c );

	// Always normalize since flex path is controlled by runtime
	// constant not a shader combo and will always generate the normalization
	worldNormal   = normalize( worldNormal );
	worldTangentS = normalize( worldTangentS );
	worldTangentT = normalize( worldTangentT );

#if defined( SHADER_MODEL_VS_3_0 ) && MORPHING && DECAL
	// Avoid z precision errors
	worldPos += worldNormal * 0.05f * v.texcoord[2].z;
#endif

	// Transform into projection space
	float4 vProjPos = mul4x4( float4( worldPos, 1 ), cViewProj );
	o.projPos = vProjPos;
	vProjPos.z = dot( float4( worldPos, 1  ), cViewProjZ );

	o.projPos_fWrinkleWeight.xyz = vProjPos.xyz;

	// o.fog = CalcFog( worldPos, vProjPos.xyz, g_FogType ): FOG left out (PORTING.md rule 6)

	// Needed for water fog alpha and diffuse lighting
	// FIXME: we shouldn't have to compute this all the time.
	o.worldPos_atten3.xyz = worldPos;

	// Needed for specular
	o.worldVertToEyeVector.xyz = VSHADER_VECT_SCALE * (cEyePos - worldPos);

	// Compute bumped lighting
	// FIXME: We shouldn't have to compute this for unlit materials
#if defined ( SHADER_MODEL_VS_2_0 ) && ( !USE_STATIC_CONTROL_FLOW )
	o.lightAtten.xyz = float3(0,0,0);
	o.worldPos_atten3.w = 0.0f;
	#if ( NUM_LIGHTS > 0 )
		o.lightAtten.x = GetVertexAttenForLight( worldPos, 0, false, c );
	#endif
	#if ( NUM_LIGHTS > 1 )
		o.lightAtten.y = GetVertexAttenForLight( worldPos, 1, false, c );
	#endif
	#if ( NUM_LIGHTS > 2 )
		o.lightAtten.z = GetVertexAttenForLight( worldPos, 2, false, c );
	#endif
	#if ( NUM_LIGHTS > 3 )
		o.worldPos_atten3.w = GetVertexAttenForLight( worldPos, 3, false, c );
	#endif
#else
	o.lightAtten.x = GetVertexAttenForLight( worldPos, 0, true, c );
	o.lightAtten.y = GetVertexAttenForLight( worldPos, 1, true, c );
	o.lightAtten.z = GetVertexAttenForLight( worldPos, 2, true, c );
	o.worldPos_atten3.w = GetVertexAttenForLight( worldPos, 3, true, c );
#endif

	// Base texture coordinate transform
	o.baseTexCoord.x = dot( v.texcoord[0], cBaseTexCoordTransform[0] );
	o.baseTexCoord.y = dot( v.texcoord[0], cBaseTexCoordTransform[1] );
	o.baseTexCoord.z = dot( v.texcoord[0], cDetailTexCoordTransform[0] );
	o.baseTexCoord.w = dot( v.texcoord[0], cDetailTexCoordTransform[1] );

	// Tangent space transform
	// The HLSL writes the rows of o.tangentSpaceTranspose:
	//	[0] = float3( worldTangentS.x, worldTangentT.x, worldNormal.x );
	//	[1] = float3( worldTangentS.y, worldTangentT.y, worldNormal.y );
	//	[2] = float3( worldTangentS.z, worldTangentT.z, worldNormal.z );
	// Stored one column per register (see VS_OUTPUT), the columns are the three vectors.
	o.tangentSpaceTranspose0 = float4( worldTangentS.x, worldTangentS.y, worldTangentS.z, 0.0f );
	o.tangentSpaceTranspose1 = float4( worldTangentT.x, worldTangentT.y, worldTangentT.z, 0.0f );
	o.tangentSpaceTranspose2 = float4( worldNormal.x, worldNormal.y, worldNormal.z, 0.0f );

	return o;
}
