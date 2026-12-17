// Port of teeth_bump_vs20.fxc. Rules: PORTING.md.
// The vertex program of the teeth's normal pass with a $bumpmap (DrawUsingVertexShader in
// teeth.cpp), paired with teeth_bump_ps20b. The flashlight pass uses teeth_flashlight_vs20 and
// teeth_flashlight_ps20b, with or without a bump map.

//	STATIC: "INTRO"						"0..1"
//  STATIC: "USE_STATIC_CONTROL_FLOW"	"0..1" [vs20]

//	DYNAMIC: "COMPRESSED_VERTS"			"0..1"
//	DYNAMIC: "DOWATERFOG"				"0..1"
//	DYNAMIC: "SKINNING"					"0..1"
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
//	float4 vUserData		: TANGENT;		v.tangent			// Sign for cross product in w
//
//	// Position and normal/tangent deltas
//	float3 vPosFlex			: POSITION1;	v.positionFlex.xyz
//	float3 vNormalFlex		: NORMAL1;		v.normalFlex.xyz
//	(SHADER_MODEL_VS_3_0 only: float vVertexID : POSITION2)

// tangentSpaceTranspose is an HLSL float3x3 at TEXCOORD2 to TEXCOORD4. Each of the three registers
// holds one column, as lightmappedgeneric_vs20.metal explains: TEXCOORD2 = ( row0.x, row1.x,
// row2.x ) and so on. teeth_bump_ps20b reads it the same way.
struct VS_OUTPUT
{
    float4 projPos							[[position]];
	// float fog : FOG left out (PORTING.md rule 6)
	float4 baseTexCoord						[[user(TEXCOORD0)]];	// float2
	float4 worldVertToEyeVector_Darkening	[[user(TEXCOORD1)]];
	float4 tangentSpaceTranspose0			[[user(TEXCOORD2)]];	// float3x3 column 0 (.xyz)
	float4 tangentSpaceTranspose1			[[user(TEXCOORD3)]];	// column 1
	float4 tangentSpaceTranspose2			[[user(TEXCOORD4)]];	// column 2
	float4 worldPos_projPosZ				[[user(TEXCOORD5)]];
	float4 lightAtten01						[[user(TEXCOORD6)]];	// float2
	float4 lightAtten23						[[user(TEXCOORD7)]];	// float2
};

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

#if INTRO
#error "INTRO not ported: WorldSpaceVertexProcess is in vortwarp_vs20_helper.h, which has no Metal port"
	WorldSpaceVertexProcess( g_Time, modelOrigin, worldPos, worldNormal, worldTangentS, worldTangentT );
#endif

	// Always normalize since flex path is controlled by runtime
	// constant not a shader combo and will always generate the normalization
	worldNormal   = normalize( worldNormal );
	worldTangentS = normalize( worldTangentS );
	worldTangentT = normalize( worldTangentT );

	// Transform into projection space
	float4 vProjPos = mul4x4( float4( worldPos, 1 ), cViewProj );
	o.projPos = vProjPos;
	vProjPos.z = dot( float4( worldPos, 1 ), cViewProjZ );

	o.worldPos_projPosZ = float4( worldPos, vProjPos.z );
	// Set fixed-function fog factor
	// o.fog = CalcFog( worldPos, vProjPos.xyz, g_FogType, c ): FOG left out (PORTING.md rule 6)

	// Needed for specular
	o.worldVertToEyeVector_Darkening.xyz = cEyePos - worldPos;

	// Special darkening of lights for mouth open/close
	o.worldVertToEyeVector_Darkening.w = cTeethLighting.w * saturate( dot( worldNormal, cTeethLighting.xyz ) );

	// Scalar light attenuation (mouth darkening applied in pixel shader)
#if defined( SHADER_MODEL_VS_2_0 ) && ( !USE_STATIC_CONTROL_FLOW )
	o.lightAtten01.xy = float2(0,0);
	o.lightAtten23.xy = float2(0,0);
	#if ( NUM_LIGHTS > 0 )
		o.lightAtten01.x = GetVertexAttenForLight( worldPos, 0, false, c );
	#endif
	#if ( NUM_LIGHTS > 1 )
		o.lightAtten01.y = GetVertexAttenForLight( worldPos, 1, false, c );
	#endif
	#if ( NUM_LIGHTS > 2 )
		o.lightAtten23.x = GetVertexAttenForLight( worldPos, 2, false, c );
	#endif
	#if ( NUM_LIGHTS > 3 )
		o.lightAtten23.y = GetVertexAttenForLight( worldPos, 3, false, c );
	#endif
#else
	o.lightAtten01.x = GetVertexAttenForLight( worldPos, 0, true, c );
	o.lightAtten01.y = GetVertexAttenForLight( worldPos, 1, true, c );
	o.lightAtten23.x = GetVertexAttenForLight( worldPos, 2, true, c );
	o.lightAtten23.y = GetVertexAttenForLight( worldPos, 3, true, c );
#endif

	o.baseTexCoord.xy = v.texcoord[0].xy;

	// Tangent space transform
	// The HLSL writes the rows of o.tangentSpaceTranspose:
	//	[0] = float3( worldTangentS.x, worldTangentT.x, worldNormal.x );
	//	[1] = float3( worldTangentS.y, worldTangentT.y, worldNormal.y );
	//	[2] = float3( worldTangentS.z, worldTangentT.z, worldNormal.z );
	// Stored one column per register (see VS_OUTPUT), the columns are the three vectors.
	o.tangentSpaceTranspose0 = float4( worldTangentS.x, worldTangentS.y, worldTangentS.z, 0.0f );
	o.tangentSpaceTranspose1 = float4( worldTangentT.x, worldTangentT.y, worldTangentT.z, 0.0f );
	o.tangentSpaceTranspose2 = float4( worldNormal.x, worldNormal.y, worldNormal.z, 0.0f );

	// No COLOR0 or COLOR1 output, so nothing to clamp (PORTING.md rule 7).
	return o;
}
