// Port of Eyes_vs20.fxc. Rules: PORTING.md.
//=============================================================================
// $SHADER_SPECIFIC_CONST_0	 = eyeball origin
// $SHADER_SPECIFIC_CONST_1	 = eyeball up * 0.5
// $SHADER_SPECIFIC_CONST_2	 = iris projection U
// $SHADER_SPECIFIC_CONST_3	 = iris projection V
// $SHADER_SPECIFIC_CONST_4	 = glint projection U
// $SHADER_SPECIFIC_CONST_5	 = glint projection V
//=============================================================================

//	STATIC: "INTRO"						"0..1"
//  STATIC: "HALFLAMBERT"				"0..1"
//  STATIC: "USE_STATIC_CONTROL_FLOW"	"0..1" [vs20]

//	DYNAMIC: "COMPRESSED_VERTS"			"0..1"
//	DYNAMIC: "SKINNING"					"0..1"
//	DYNAMIC: "DOWATERFOG"				"0..1"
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

constant int  g_bSkinning		= SKINNING ? true : false;		// HLSL: static const int
constant int  g_FogType			= DOWATERFOG;
constant bool g_bHalfLambert	= HALFLAMBERT ? true : false;

#define cEyeOrigin					(c.vc[SHADER_SPECIFIC_CONST_0].xyz)		// HLSL: const float3
#define cHalfEyeballUp				(c.vc[SHADER_SPECIFIC_CONST_1].xyz)		// HLSL: const float3
#define cIrisProjectionU			(c.vc[SHADER_SPECIFIC_CONST_2])
#define cIrisProjectionV			(c.vc[SHADER_SPECIFIC_CONST_3])
#define cGlintProjectionU			(c.vc[SHADER_SPECIFIC_CONST_4])
#define cGlintProjectionV			(c.vc[SHADER_SPECIFIC_CONST_5])
#if INTRO
#define const4						(c.vc[SHADER_SPECIFIC_CONST_6])
#define g_Time const4.w
#define modelOrigin const4.xyz
#endif

// SHADER_MODEL_VS_3_0 only: cMorphTargetTextureDim, cMorphSubrect and morphSampler left out.

// HLSL VS_INPUT, read from SourceVertex:
//	float4 vPos					: POSITION;			v.position		// Position
//	float4 vBoneWeights			: BLENDWEIGHT;		v.blendWeight	// Skin weights
//	float4 vBoneIndices			: BLENDINDICES;		v.blendIndices	// Skin indices
//	float4 vTexCoord0			: TEXCOORD0;		v.texcoord[0]	// Base (sclera) texture coordinates
//	float3 vPosFlex				: POSITION1;		v.positionFlex.xyz	// Delta positions for flexing
//	(SHADER_MODEL_VS_3_0 only: float vVertexID : POSITION2)

struct VS_OUTPUT
{
    float4 projPos				[[position]];			// Projection-space position
	// float fog : FOG left out (PORTING.md rule 6)
	float4 baseTC				[[user(TEXCOORD0)]];	// float2: Base texture coordinate
	float4 irisTC				[[user(TEXCOORD1)]];	// float2: Iris texture coordinates
	float4 glintTC				[[user(TEXCOORD2)]];	// float2: Glint texture coordinates
	float4 vColor				[[user(TEXCOORD3)]];	// float3: Vertex-lit color

	float4 worldPos_projPosZ	[[user(TEXCOORD7)]];	// Necessary for pixel fog

};

static VS_OUTPUT vertexMain( SourceVertex v, constant SourceConstants &c )
{
	VS_OUTPUT o = {};		// HLSL: "VS_OUTPUT o;" (PORTING.md rule 6: start zeroed)

	bool bDynamicLight = DYNAMIC_LIGHT ? true : false;
	bool bStaticLight = STATIC_LIGHT ? true : false;

	float4 vPosition = v.position;
	float3 dummy = v.position.xyz;		// dummy values that can't be optimized out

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

	// Transform the position and dummy normal (not doing the dummy normal causes invariance issues with the flashlight!)
	float3 worldNormal, worldPos;
	SkinPositionAndNormal(
		g_bSkinning,
		vPosition, dummy,
		v.blendWeight, v.blendIndices,
		worldPos, worldNormal, c );

#if INTRO
#error "INTRO not ported: WorldSpaceVertexProcess is in vortwarp_vs20_helper.h, which has no Metal port"
	WorldSpaceVertexProcess( g_Time, modelOrigin, worldPos, dummy, dummy, dummy );
#endif

	// Transform into projection space
	float4 vProjPos = mul4x4( float4( worldPos, 1 ), cViewProj );
	o.projPos = vProjPos;
	vProjPos.z = dot( float4( worldPos, 1 ), cViewProjZ );
	o.worldPos_projPosZ = float4( worldPos.xyz, vProjPos.z );

	// Set fixed-function fog factor
	// o.fog = CalcFog( worldPos, vProjPos.xyz, g_FogType, c ): FOG left out (PORTING.md rule 6)

	// Normal = (Pos - Eye origin) - just step on dummy normal created above
	worldNormal = worldPos - cEyeOrigin;

	// Normal -= 0.5f * (Normal dot Eye Up) * Eye Up
	float normalDotUp = -dot( worldNormal, cHalfEyeballUp) * 0.5f;
	worldNormal = normalize(normalDotUp * cHalfEyeballUp + worldNormal);

	// Vertex lighting
#if ( USE_STATIC_CONTROL_FLOW || defined ( SHADER_MODEL_VS_3_0 ) )
	o.vColor.xyz = DoLighting( worldPos, worldNormal, float3(0.0f, 0.0f, 0.0f), bStaticLight, bDynamicLight, g_bHalfLambert, c );
#else
	o.vColor.xyz = DoLightingUnrolled( worldPos, worldNormal, float3(0.0f, 0.0f, 0.0f), bStaticLight, bDynamicLight, g_bHalfLambert, NUM_LIGHTS, c );
#endif

	// Texture 0 is the base texture
	// Texture 1 is a planar projection used for the iris
	// Texture 2 is a planar projection used for the glint
	o.baseTC.xy = v.texcoord[0].xy;		// HLSL: a float4 assigned to a float2, truncated to its .xy
	o.irisTC.x  = dot( cIrisProjectionU,  float4(worldPos, 1) );
	o.irisTC.y  = dot( cIrisProjectionV,  float4(worldPos, 1) );
	o.glintTC.x = dot( cGlintProjectionU, float4(worldPos, 1) );
	o.glintTC.y = dot( cGlintProjectionV, float4(worldPos, 1) );

	// No COLOR0 or COLOR1 output, so nothing to clamp (PORTING.md rule 7).
	return o;
}
