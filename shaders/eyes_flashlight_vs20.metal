// Port of eyes_flashlight_vs20.fxc. Rules: PORTING.md.
// The vertex program of the flashlight pass on eyes (DrawFlashlight in eyes_dx8_dx9_helper.cpp),
// paired with eyes_flashlight_ps20b.
// ------------------------------------------------------------------------------
// $cLight0Pos = world space light position
// $SHADER_SPECIFIC_CONST_1 = spotlight projection
// $SHADER_SPECIFIC_CONST_2 = spotlight projection
// $SHADER_SPECIFIC_CONST_3 = spotlight projection
// $SHADER_SPECIFIC_CONST_4 = spotlight projection
// $SHADER_SPECIFIC_CONST_5 = far z
// $SHADER_SPECIFIC_CONST_6 = eyeball origin
// $SHADER_SPECIFIC_CONST_7 = eyeball up * 0.5
// $SHADER_SPECIFIC_CONST_8 = iris projection U
// $SHADER_SPECIFIC_CONST_9 = iris projection V
// ------------------------------------------------------------------------------

//	DYNAMIC: "COMPRESSED_VERTS"		"0..1"
//	DYNAMIC: "SKINNING"				"0..1"
//	DYNAMIC: "DOWATERFOG"			"0..1"
//  DYNAMIC: "MORPHING"				"0..1" [vs30]

// Valve's build passes /DSHADER_MODEL_VS_2_0=1 for a vs20 program; the loader does not (yet).
#ifndef SHADER_MODEL_VS_2_0
#define SHADER_MODEL_VS_2_0 1
#endif
#include "common_vs_fxc.metal"

constant bool g_bSkinning	= SKINNING ? true : false;
constant int g_FogType		= DOWATERFOG;

#define cLightPosition		(c.vc[SHADER_SPECIFIC_CONST_0])
#define cSpotlightProj1		(c.vc[SHADER_SPECIFIC_CONST_1])
#define cSpotlightProj2		(c.vc[SHADER_SPECIFIC_CONST_2])
#define cSpotlightProj3		(c.vc[SHADER_SPECIFIC_CONST_3])
#define cSpotlightProj4		(c.vc[SHADER_SPECIFIC_CONST_4])
#define cFlashlighAtten		(c.vc[SHADER_SPECIFIC_CONST_5]) // const, linear, quadratic & farZ
#define cIrisProjectionU	(c.vc[SHADER_SPECIFIC_CONST_8])
#define cIrisProjectionV	(c.vc[SHADER_SPECIFIC_CONST_9])

// SHADER_MODEL_VS_3_0 only: cMorphTargetTextureDim, cMorphSubrect and morphSampler left out.

// HLSL VS_INPUT, read from SourceVertex:
//	float4 vPos					: POSITION;			v.position			// Position
//	float4 vBoneWeights			: BLENDWEIGHT;		v.blendWeight		// Skin weights
//	float4 vBoneIndices			: BLENDINDICES;		v.blendIndices		// Skin indices
//	float4 vNormal				: NORMAL;			v.normal
//	float4 vTexCoord0			: TEXCOORD0;		v.texcoord[0]		// Base (sclera) texture coordinates
//	float3 vPosFlex				: POSITION1;		v.positionFlex.xyz	// Position and normal/tangent deltas
//	float3 vNormalFlex			: NORMAL1;			v.normalFlex.xyz
//	(SHADER_MODEL_VS_3_0 only: float vVertexID : POSITION2)

// HLSL float2 and float3 fields are the .xy and .xyz of a float4 here (rule 6). No field is
// COLOR0 or COLOR1, so nothing is clamped (rule 7).
struct VS_OUTPUT
{
    float4 projPos				[[position]];			// Projection-space position
	// float fog : FOG left out (PORTING.md rule 6)
	float4 spotTexCoord			[[user(TEXCOORD0)]];	// Spotlight texture coordinates
	float4 baseTexCoord			[[user(TEXCOORD1)]];	// float2: Base texture coordinates
	float4 irisTexCoord			[[user(TEXCOORD3)]];	// float2: Iris texture coordinates
	float4 vertAtten			[[user(TEXCOORD4)]];	// float3: vertex attenuation
	float4 worldPos				[[user(TEXCOORD5)]];	// float3
	float4 projPosXYZ			[[user(TEXCOORD7)]];	// float3
};


static inline float RemapValClamped_01( float val, float A, float B )
{
	float cVal = (val - A) / (B - A);
	cVal = saturate( cVal );
	return cVal;
}

static VS_OUTPUT vertexMain( SourceVertex v, constant SourceConstants &c )
{
	VS_OUTPUT o = {};

	float4 vPosition = v.position;
	float3 vNormal;
	DecompressVertex_Normal( v.normal, vNormal );

#if !defined( SHADER_MODEL_VS_3_0 ) || !MORPHING
	{
		// HLSL passes vPosition.xyz as the inout argument.
		float3 vPositionXYZ = vPosition.xyz;
		ApplyMorph( v.positionFlex.xyz, v.normalFlex.xyz, vPositionXYZ, vNormal, c );
		vPosition.xyz = vPositionXYZ;
	}
#else
#error "vs30 morph-texture ApplyMorph (MORPHING) not ported: vs30 only"
#endif

	// Perform skinning
	float3 worldNormal, worldPos;
	SkinPositionAndNormal(
		g_bSkinning,
		vPosition, vNormal,
		v.blendWeight, v.blendIndices,
		worldPos, worldNormal, c );

	worldNormal = normalize( worldNormal );

	// Transform into projection space
	float4 projPos = mul4x4( float4( worldPos, 1 ), cViewProj );
	o.projPos    = projPos;
	o.projPosXYZ.xyz = projPos.xyz;
	o.worldPos.xyz   = worldPos.xyz;

	// Set fixed-function fog factor
	// o.fog = CalcFog( worldPos, o.projPos, g_FogType ): FOG left out (PORTING.md rule 6)

	// Base texture coordinates
	o.baseTexCoord.xy = v.texcoord[0].xy;		// HLSL: a float4 assigned to a float2, truncated to its .xy

	// Spotlight texture coordinates
	o.spotTexCoord.x = dot( cSpotlightProj1, float4(worldPos, 1) );
	o.spotTexCoord.y = dot( cSpotlightProj2, float4(worldPos, 1) );
	o.spotTexCoord.z = dot( cSpotlightProj3, float4(worldPos, 1) );
	o.spotTexCoord.w = dot( cSpotlightProj4, float4(worldPos, 1) );

	// Compute vector to light
	float3 vWorldPosToLightVector = cLightPosition.xyz - worldPos;

	float3 vDistAtten = float3(1, 1, 1);
	vDistAtten.z = dot( vWorldPosToLightVector, vWorldPosToLightVector );		// distsquared
	vDistAtten.y = rsqrt( vDistAtten.z );										// 1 / dist

	float flDist = vDistAtten.z * vDistAtten.y;									// dist
	vDistAtten.z = 1.0f / vDistAtten.z;											// 1 / distsquared

	float fFarZ = cFlashlighAtten.w;

	float endFalloffFactor = RemapValClamped_01( flDist, fFarZ, 0.6 * fFarZ );
	o.vertAtten.xyz = endFalloffFactor * dot( vDistAtten, cFlashlighAtten.xyz );

	o.vertAtten.xyz *= dot( normalize( vWorldPosToLightVector ), worldNormal );

	o.irisTexCoord.x  = dot( cIrisProjectionU,  float4(worldPos, 1) );
	o.irisTexCoord.y  = dot( cIrisProjectionV,  float4(worldPos, 1) );

	return o;
}
