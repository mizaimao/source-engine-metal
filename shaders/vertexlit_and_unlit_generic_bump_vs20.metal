// Port of vertexlit_and_unlit_generic_bump_vs20.fxc. Rules: PORTING.md.
//======= Copyright (c) 1996-2009, Valve Corporation, All rights reserved. ======
//  STATIC: "HALFLAMBERT"				"0..1"
//  STATIC: "USE_WITH_2B"				"0..1"
//  STATIC: "DECAL"						"0..1" [vs30]
//  STATIC: "FLASHLIGHT"				"0..1" [XBOX]
//  STATIC: "USE_STATIC_CONTROL_FLOW"	"0..1" [vs20]

//  DYNAMIC: "COMPRESSED_VERTS"			"0..1"
//	DYNAMIC: "DOWATERFOG"				"0..1"
//	DYNAMIC: "SKINNING"					"0..1"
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
#define g_FlashlightWorldToTexture	(c.vc + SHADER_SPECIFIC_CONST_6)	// float4x4: 6, 7, 8, 9 (read only on _X360)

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
//	float3 vPosFlex			: POSITION1;	v.positionFlex.xyz
//	float3 vNormalFlex		: NORMAL1;		v.normalFlex.xyz
//	(SHADER_MODEL_VS_3_0 only: float vVertexID : POSITION2)


//-----------------------------------------------------------------------------
// Output vertex format
//-----------------------------------------------------------------------------
struct VS_OUTPUT
{
	// Stuff that isn't seen by the pixel shader
	float4 projPos												[[position]];
	// float fog : FOG left out (PORTING.md rule 6)

	// Stuff that is seen by the pixel shader

	float4 baseTexCoord2_tangentSpaceVertToEyeVectorXY			[[user(TEXCOORD0)]];
	float4 lightAtten											[[user(TEXCOORD1)]];	// float3
	float4 worldVertToEyeVectorXYZ_tangentSpaceVertToEyeVectorZ	[[user(TEXCOORD2)]];
	float4 vWorldNormal											[[user(TEXCOORD3)]];	// float3: World-space normal
	float4 vWorldTangent										[[user(TEXCOORD4)]];
#if	USE_WITH_2B
	float4 vProjPos												[[user(TEXCOORD5)]];
#else
	float4 vWorldBinormal										[[user(TEXCOORD5)]];	// float3
#endif
	float4 worldPos_projPosZ									[[user(TEXCOORD6)]];
	float4 detailTexCoord_atten3								[[user(TEXCOORD7)]];	// float3
	float4 fogFactorW											[[user(COLOR1)]];

	// _X360 only (FLASHLIGHT): flashlightSpacePos (TEXCOORD8) left out.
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
		// HLSL passes vPosition.xyz and vTangent.xyz as the inout arguments.
		float3 vPositionXYZ = vPosition.xyz;
		float3 vTangentXYZ = vTangent.xyz;
		ApplyMorph( v.positionFlex.xyz, v.normalFlex.xyz, vPositionXYZ, vNormal, vTangentXYZ, c );
		vPosition.xyz = vPositionXYZ;
		vTangent.xyz = vTangentXYZ;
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

	o.vWorldNormal.xyz = worldNormal.xyz;
	o.vWorldTangent = float4( worldTangentS.xyz, vTangent.w );	 // Propagate binormal sign in world tangent.w

	// Transform into projection space
	float4 vProjPos = mul4x4( float4( worldPos, 1 ), cViewProj );
	o.projPos = vProjPos;
	vProjPos.z = dot( float4( worldPos, 1 ), cViewProjZ );

#if USE_WITH_2B
	o.vProjPos = vProjPos;
#else
	o.vWorldBinormal.xyz = worldTangentT.xyz;
#endif

	// HLSL assigns the scalar fog to the float4, which replicates it.
	o.fogFactorW = float4( CalcFog( worldPos, vProjPos.xyz, g_FogType, c ) );
	// o.fog = o.fogFactorW: FOG left out (PORTING.md rule 6)

 	// Needed for water fog alpha and diffuse lighting
	// FIXME: we shouldn't have to compute this all the time.
	o.worldPos_projPosZ = float4( worldPos, vProjPos.z );

	// Needed for cubemapping + parallax mapping
	// FIXME: We shouldn't have to compute this all the time.
	//o.worldVertToEyeVectorXYZ_tangentSpaceVertToEyeVectorZ.xyz = VSHADER_VECT_SCALE * (cEyePos - worldPos);
	o.worldVertToEyeVectorXYZ_tangentSpaceVertToEyeVectorZ.xyz = normalize( cEyePos.xyz - worldPos.xyz );

#if defined( SHADER_MODEL_VS_2_0 ) && ( !USE_STATIC_CONTROL_FLOW )
	o.lightAtten.xyz = float3(0,0,0);
	o.detailTexCoord_atten3.z = 0.0f;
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
		o.detailTexCoord_atten3.z = GetVertexAttenForLight( worldPos, 3, false, c );
	#endif
#else
	// Scalar light attenuation
	o.lightAtten.x = GetVertexAttenForLight( worldPos, 0, true, c );
	o.lightAtten.y = GetVertexAttenForLight( worldPos, 1, true, c );
	o.lightAtten.z = GetVertexAttenForLight( worldPos, 2, true, c );
	o.detailTexCoord_atten3.z = GetVertexAttenForLight( worldPos, 3, true, c );
#endif

	// Base texture coordinate transform
	o.baseTexCoord2_tangentSpaceVertToEyeVectorXY.x = dot( v.texcoord[0], cBaseTexCoordTransform[0] );
	o.baseTexCoord2_tangentSpaceVertToEyeVectorXY.y = dot( v.texcoord[0], cBaseTexCoordTransform[1] );

	// Detail texture coordinate transform
	o.detailTexCoord_atten3.x = dot( v.texcoord[0], cDetailTexCoordTransform[0] );
	o.detailTexCoord_atten3.y = dot( v.texcoord[0], cDetailTexCoordTransform[1] );

	// _X360 only (FLASHLIGHT): o.flashlightSpacePos = mul( float4( worldPos, 1.0f ), g_FlashlightWorldToTexture ) left out.

	// COLOR1 reaches the pixel shader through OpenGL's clamped vertex colors (PORTING.md rule 7).
	o.fogFactorW = saturate( o.fogFactorW );

	return o;
}
