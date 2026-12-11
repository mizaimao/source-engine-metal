// Port of teeth_vs20.fxc. Rules: PORTING.md.

//	STATIC: "INTRO"						"0..1"
//  STATIC: "USE_STATIC_CONTROL_FLOW"	"0..1" [vs20]

//	DYNAMIC: "COMPRESSED_VERTS"			"0..1"
//	DYNAMIC: "DOWATERFOG"				"0..1"
//	DYNAMIC: "SKINNING"					"0..1"
//	DYNAMIC: "DYNAMIC_LIGHT"			"0..1"
//	DYNAMIC: "STATIC_LIGHT"				"0..1"
//  DYNAMIC: "MORPHING"					"0..1" [vs30]
//  DYNAMIC: "NUM_LIGHTS"				"0..2" [vs20]

// If using static control flow on Direct3D, we should use the NUM_LIGHTS=0 combo
//  SKIP: $USE_STATIC_CONTROL_FLOW && ( $NUM_LIGHTS > 0 ) [vs20]

// Valve's build passes /DSHADER_MODEL_VS_2_0=1 for a vs20 program; the loader does not (yet).
#ifndef SHADER_MODEL_VS_2_0
#define SHADER_MODEL_VS_2_0 1
#endif

// HLSL: #include "vortwarp_vs20_helper.h", which includes common_vs_fxc.h and adds Sine,
// QuadraticBezier, CubicBezier and WorldSpaceVertexProcess. Only the INTRO code calls them, and
// that header has no Metal port yet (see the #error under INTRO in vertexMain).
#include "common_vs_fxc.metal"

constant int g_FogType			= DOWATERFOG;
constant bool g_bSkinning		= SKINNING ? true : false;

#define cTeethLighting			(c.vc[SHADER_SPECIFIC_CONST_0])
#if INTRO
#define const4					(c.vc[SHADER_SPECIFIC_CONST_1])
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
	float4 baseTexCoord		[[user(TEXCOORD0)]];	// float2
	float4 vertAtten		[[user(TEXCOORD1)]];	// float3

	float4 worldPos_projPosZ		[[user(TEXCOORD7)]];		// Necessary for pixel fog
};

static VS_OUTPUT vertexMain( SourceVertex v, constant SourceConstants &c )
{
	VS_OUTPUT o = {};

	bool bDynamicLight = DYNAMIC_LIGHT ? true : false;
	bool bStaticLight = STATIC_LIGHT ? true : false;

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
	float4 vProjPos = mul4x4( float4( worldPos, 1 ), cViewProj );
	o.projPos = vProjPos;
	vProjPos.z = dot( float4( worldPos, 1 ), cViewProjZ );

	o.worldPos_projPosZ = float4( worldPos.xyz, vProjPos.z );
	// Set fixed-function fog factor
	// o.fog = CalcFog( worldPos, vProjPos.xyz, g_FogType, c ): FOG left out (PORTING.md rule 6)

	// Compute lighting
#if ( USE_STATIC_CONTROL_FLOW ) || defined ( SHADER_MODEL_VS_3_0 )
	float3 linearColor = DoLighting( worldPos, worldNormal, float3(0.0f, 0.0f, 0.0f), bStaticLight, bDynamicLight, false, c );
#else
	float3 linearColor = DoLightingUnrolled( worldPos, worldNormal, float3(0.0f, 0.0f, 0.0f), bStaticLight, bDynamicLight, false, NUM_LIGHTS, c );
#endif

	// Forward vector
	float3 vForward = cTeethLighting.xyz;
	float fIllumFactor = cTeethLighting.w;

	// Darken by forward dot normal and illumination factor
	linearColor *= fIllumFactor * saturate( dot( worldNormal, vForward ) );

	o.vertAtten.xyz = linearColor;
	o.baseTexCoord.xy = v.texcoord[0].xy;

	// No COLOR0 or COLOR1 output, so nothing to clamp (PORTING.md rule 7).
	return o;
}
