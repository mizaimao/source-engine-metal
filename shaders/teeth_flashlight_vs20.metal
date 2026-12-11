// Port of teeth_flashlight_vs20.fxc. Rules: PORTING.md.
// The vertex program of the teeth's flashlight pass (DrawFlashlight in teeth.cpp), paired with
// teeth_flashlight_ps20b.

//	STATIC: "INTRO"					"0..1"

//	DYNAMIC: "COMPRESSED_VERTS"		"0..1"
//	DYNAMIC: "DOWATERFOG"			"0..1"
//	DYNAMIC: "SKINNING"				"0..1"
//  DYNAMIC: "MORPHING"				"0..1" [vs30]

// Valve's build passes /DSHADER_MODEL_VS_2_0=1 for a vs20 program; the loader does not (yet).
#ifndef SHADER_MODEL_VS_2_0
#define SHADER_MODEL_VS_2_0 1
#endif

// HLSL: #include "vortwarp_vs20_helper.h", which includes common_vs_fxc.h and adds Sine,
// QuadraticBezier, CubicBezier and WorldSpaceVertexProcess. Only the INTRO code calls them, and
// that header has no Metal port (see the #error under INTRO in vertexMain).
#include "common_vs_fxc.metal"

constant int g_FogType			= DOWATERFOG;
constant bool g_bSkinning		= SKINNING ? true : false;

#define cFlashlightPosition		(c.vc[SHADER_SPECIFIC_CONST_0])
#define cSpotlightProj1			(c.vc[SHADER_SPECIFIC_CONST_1])
#define cSpotlightProj2			(c.vc[SHADER_SPECIFIC_CONST_2])
#define cSpotlightProj3			(c.vc[SHADER_SPECIFIC_CONST_3])
#define cSpotlightProj4			(c.vc[SHADER_SPECIFIC_CONST_4])
#define cFlashlighAtten			(c.vc[SHADER_SPECIFIC_CONST_5]) // const, linear, quadratic & farZ

#define cTeethLighting			(c.vc[SHADER_SPECIFIC_CONST_8])
#if INTRO
#define const4					(c.vc[SHADER_SPECIFIC_CONST_9])
#define g_Time const4.w
#define modelOrigin const4.xyz
#endif

// SHADER_MODEL_VS_3_0 only: cMorphTargetTextureDim, cMorphSubrect and morphSampler left out.

// HLSL VS_INPUT, read from SourceVertex:
//	// This is all of the stuff that we ever use.
//	float4 vPos				: POSITION;		v.position
//	float4 vBoneWeights		: BLENDWEIGHT;	v.blendWeight
//	float4 vBoneIndices		: BLENDINDICES;	v.blendIndices
//	float4 vNormal			: NORMAL;		v.normal
//	float2 vTexCoord0		: TEXCOORD0;	v.texcoord[0].xy
//
//	// Position and normal/tangent deltas
//	float3 vPosFlex			: POSITION1;	v.positionFlex.xyz
//	float3 vNormalFlex		: NORMAL1;		v.normalFlex.xyz
//	(SHADER_MODEL_VS_3_0 only: float vVertexID : POSITION2)

struct VS_OUTPUT
{
    float4 projPos			[[position]];
	// float fog : FOG left out (PORTING.md rule 6)
	float4 baseTexCoord		[[user(TEXCOORD0)]];		// float2, Base texture coordinates
	float4 spotTexCoord		[[user(TEXCOORD1)]];		// Spotlight texture coordinates
	float4 vertAtten		[[user(TEXCOORD2)]];		// float3, Distance/spot attenuation
	float4 vProjPos			[[user(TEXCOORD3)]];		// Projective space position
	float4 worldPos			[[user(TEXCOORD4)]];		// float3, Necessary for pixel fog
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

	// Normalize the flexed normal
	vNormal.xyz = normalize( vNormal.xyz );

	// Transform the position
	float3 worldPos, worldNormal;
	SkinPositionAndNormal( g_bSkinning, vPosition, vNormal, v.blendWeight, v.blendIndices, worldPos, worldNormal, c );

#if INTRO
#error "INTRO not ported: WorldSpaceVertexProcess is in vortwarp_vs20_helper.h, which has no Metal port"
	float3 dummy = float3( 0.0f, 0.0f, 0.0f );
	WorldSpaceVertexProcess( g_Time, modelOrigin, worldPos, worldNormal, dummy, dummy );
#endif

	// Transform into projection space
	o.projPos = mul4x4( float4( worldPos, 1 ), cViewProj );
	o.worldPos.xyz = worldPos.xyz;
	o.vProjPos = o.projPos;
	// Set fixed-function fog factor
	// o.fog = CalcFog( worldPos, o.projPos, g_FogType ): FOG left out (PORTING.md rule 6)

	// Spotlight texture coordinates
	o.spotTexCoord.x = dot( cSpotlightProj1, float4(worldPos, 1) );
	o.spotTexCoord.y = dot( cSpotlightProj2, float4(worldPos, 1) );
	o.spotTexCoord.z = dot( cSpotlightProj3, float4(worldPos, 1) );
	o.spotTexCoord.w = dot( cSpotlightProj4, float4(worldPos, 1) );

	// Compute vector to light
	float3 vWorldPosToLightVector = cFlashlightPosition.xyz - worldPos;

	float3 vDistAtten = float3(1, 1, 1);
	vDistAtten.z = dot( vWorldPosToLightVector, vWorldPosToLightVector );
	vDistAtten.y = rsqrt( vDistAtten.z );

	float flDist = vDistAtten.z * vDistAtten.y;	// Distance to light
	vDistAtten.z = 1.0f / vDistAtten.z;			// 1 / distsquared

	float fFarZ = cFlashlighAtten.w;

	float NdotL = saturate( dot( worldNormal, normalize( vWorldPosToLightVector ) ) );

	float endFalloffFactor = RemapValClamped_01( flDist, fFarZ, 0.6f * fFarZ );
	o.vertAtten.xyz = float3( endFalloffFactor * dot( vDistAtten, cFlashlighAtten.xyz ) );

	// Final attenuation from flashlight only...
	float linearAtten = NdotL * dot( vDistAtten, cFlashlighAtten.xyz ) * endFalloffFactor;

	// Forward vector
	float3 vForward = cTeethLighting.xyz;
	float fIllumFactor = cTeethLighting.w;

	// Modulate flashlight by mouth darkening
	o.vertAtten.xyz = float3( linearAtten * fIllumFactor * saturate( dot( worldNormal, vForward ) ) );

	o.baseTexCoord.xy = v.texcoord[0].xy;

	// No COLOR0 or COLOR1 output, so nothing to clamp (PORTING.md rule 7).
	return o;
}
