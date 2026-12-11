// Port of vertexlit_and_unlit_generic_vs20.fxc. Rules: PORTING.md.

//  STATIC: "VERTEXCOLOR"				"0..1"
//	STATIC: "CUBEMAP"					"0..1"
//  STATIC: "HALFLAMBERT"				"0..1"
//  STATIC: "FLASHLIGHT"				"0..1"
//  STATIC: "SEAMLESS_BASE"         	"0..1"
//  STATIC: "SEAMLESS_DETAIL"       	"0..1"
//  STATIC: "SEPARATE_DETAIL_UVS"   	"0..1"
//  STATIC: "DECAL"						"0..1" [vs30]
//  STATIC: "USE_STATIC_CONTROL_FLOW"	"0..1" [vs20]
//  STATIC: "DONT_GAMMA_CONVERT_VERTEX_COLOR" "0..1"
//  DYNAMIC: "COMPRESSED_VERTS"			"0..1"
//	DYNAMIC: "DYNAMIC_LIGHT"			"0..1"
//	DYNAMIC: "STATIC_LIGHT"				"0..1"
//	DYNAMIC: "DOWATERFOG"				"0..1"
//	DYNAMIC: "SKINNING"					"0..1"
//  DYNAMIC: "LIGHTING_PREVIEW"			"0..1"	[PC]
//  DYNAMIC: "LIGHTING_PREVIEW"			"0..0"	[XBOX]
//  DYNAMIC: "MORPHING"					"0..1"  [vs30]
//  DYNAMIC: "NUM_LIGHTS"				"0..2"	[vs20]

// Valve's build passes /DSHADER_MODEL_VS_2_0=1 for a vs20 program; the loader does not (yet).
#ifndef SHADER_MODEL_VS_2_0
#define SHADER_MODEL_VS_2_0 1
#endif

// If using static control flow on Direct3D, we should use the NUM_LIGHTS=0 combo
// SKIP: $USE_STATIC_CONTROL_FLOW && ( $NUM_LIGHTS > 0 ) [vs20]
// SKIP: ($SEPARATE_DETAIL_UVS) && ($SEAMLESS_DETAIL)
// SKIP: ($DONT_GAMMA_CONVERT_VERTEX_COLOR && ( ! $VERTEXCOLOR ) )
#include "common_vs_fxc.metal"

constant bool g_bSkinning		= SKINNING ? true : false;
constant int  g_FogType			= DOWATERFOG;
constant bool g_bVertexColor	= VERTEXCOLOR ? true : false;
constant bool g_bCubemap		= CUBEMAP ? true : false;
constant bool g_bFlashlight		= FLASHLIGHT ? true : false;
constant bool g_bHalfLambert	= HALFLAMBERT ? true : false;
#if (defined( SHADER_MODEL_VS_3_0 ) && MORPHING && DECAL)
constant bool g_bDecalOffset	= true;
#else
constant bool g_bDecalOffset	= false;
#endif

#define cBaseTexCoordTransform		(c.vc + SHADER_SPECIFIC_CONST_0)	// float4 [2]
#if SEAMLESS_DETAIL || SEAMLESS_BASE
#define cSeamlessScale				(c.vc[SHADER_SPECIFIC_CONST_2])		// HLSL: const float
#define SEAMLESS_SCALE cSeamlessScale.x
#endif

#define cDetailTexCoordTransform	(c.vc + SHADER_SPECIFIC_CONST_4)	// float4 [2]

// _X360 only: g_FlashlightWorldToTexture (SHADER_SPECIFIC_CONST_6) left out.

// SHADER_MODEL_VS_3_0 only: cMorphTargetTextureDim, cMorphSubrect and morphSampler left out.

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
//	float3 vPosFlex			: POSITION1;	v.positionFlex.xyz
//	float3 vNormalFlex		: NORMAL1;		v.normalFlex.xyz
//	(SHADER_MODEL_VS_3_0 only: float vVertexID : POSITION2)


struct VS_OUTPUT
{
    float4 projPos					[[position]];			// Projection-space position
	// float fog : FOG left out (PORTING.md rule 6)

#if SEAMLESS_BASE
	float4 SeamlessTexCoord			[[user(TEXCOORD0)]];	// HALF3: Base texture x/y/z (indexed by swizzle)
#else
	float4 baseTexCoord				[[user(TEXCOORD0)]];	// HALF2: Base texture coordinate
#endif
#if SEAMLESS_DETAIL
	float4 SeamlessDetailTexCoord	[[user(TEXCOORD1)]];	// HALF3: Detail texture coordinate
#else
	float4 detailTexCoord			[[user(TEXCOORD1)]];	// HALF2: Detail texture coordinate
#endif
	float4 color					[[user(TEXCOORD2)]];	// Vertex color (from lighting or unlit)

#if CUBEMAP || _X360
	float4 worldVertToEyeVector		[[user(TEXCOORD3)]];	// float3: Necessary for cubemaps
#endif

	float4 worldSpaceNormal			[[user(TEXCOORD4)]];	// float3: Necessary for cubemaps and flashlight

#if defined ( _X360 ) && FLASHLIGHT
	float4 flashlightSpacePos		[[user(TEXCOORD5)]];
#endif

	float4 vProjPos					[[user(TEXCOORD6)]];
	float4 worldPos_ProjPosZ		[[user(TEXCOORD7)]];
	float4 fogFactorW				[[user(COLOR1)]];
#if SEAMLESS_DETAIL || SEAMLESS_BASE
	float4 SeamlessWeights			[[user(COLOR0)]];		// float3: x y z projection weights
#endif

};

static VS_OUTPUT vertexMain( SourceVertex v, constant SourceConstants &c )
{
	VS_OUTPUT o = {};

	bool bDynamicLight = DYNAMIC_LIGHT ? true : false;
	bool bStaticLight = STATIC_LIGHT ? true : false;
	bool bDoLighting = !g_bVertexColor && (bDynamicLight || bStaticLight);

	float4 vPosition = v.position;
	float3 vNormal = float3( 0.0f );
	if ( bDoLighting || FLASHLIGHT || SEAMLESS_BASE || SEAMLESS_DETAIL || LIGHTING_PREVIEW || g_bDecalOffset || CUBEMAP )
	{
		// The vertex only contains valid normals if they are actually needed (fetching them when absent makes D3D complain)
		DecompressVertex_Normal( v.normal, vNormal );
	}

#if SEAMLESS_BASE || SEAMLESS_DETAIL
	// compute blend weights in rgb
	float3 NNormal=normalize( vNormal );
	o.SeamlessWeights.xyz = NNormal * NNormal;				// sums to 1.
#endif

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

	if ( !g_bVertexColor )
	{
		worldNormal = normalize( worldNormal );
	}

#if defined( SHADER_MODEL_VS_3_0 ) && MORPHING && DECAL
	// Avoid z precision errors
	worldPos += worldNormal * 0.05f * v.texcoord[2].z;
#endif

	o.worldSpaceNormal.xyz = worldNormal;

	// Transform into projection space
	float4 vProjPos = mul4x4( float4( worldPos, 1 ), cViewProj );
	o.projPos = vProjPos;
	vProjPos.z = dot( float4( worldPos, 1 ), cViewProjZ );

	o.vProjPos = vProjPos;
	o.fogFactorW.w = CalcFog( worldPos, vProjPos.xyz, g_FogType, c );
	// o.fog = o.fogFactorW.w: FOG left out (PORTING.md rule 6)
	o.worldPos_ProjPosZ.xyz = worldPos.xyz;
	o.worldPos_ProjPosZ.w = vProjPos.z;

	// Needed for cubemaps
#if CUBEMAP
	o.worldVertToEyeVector.xyz = VSHADER_VECT_SCALE * (cEyePos - worldPos);
#endif

#if !defined (_X360) && FLASHLIGHT
	o.color = float4( 0.0f, 0.0f, 0.0f, 0.0f );
#else
	if ( g_bVertexColor )
	{
		// Assume that this is unlitgeneric if you are using vertex color.
		o.color.rgb = ( DONT_GAMMA_CONVERT_VERTEX_COLOR ) ? v.color.rgb : GammaToLinear( v.color.rgb );
		o.color.a = v.color.a;
	}
	else
	{
		#if ( ( USE_STATIC_CONTROL_FLOW ) ||  defined ( SHADER_MODEL_VS_3_0 ) )
		{
			o.color.xyz = DoLighting( worldPos, worldNormal, v.specular.xyz, bStaticLight, bDynamicLight, g_bHalfLambert, c );
		}
		#else
		{
			o.color.xyz = DoLightingUnrolled( worldPos, worldNormal, v.specular.xyz, bStaticLight, bDynamicLight, g_bHalfLambert, NUM_LIGHTS, c );
		}
		#endif
	}
#endif


#if SEAMLESS_BASE
	o.SeamlessTexCoord.xyz = SEAMLESS_SCALE * v.position.xyz;
#else
	// Base texture coordinates
	o.baseTexCoord.x = dot( v.texcoord[0], cBaseTexCoordTransform[0] );
	o.baseTexCoord.y = dot( v.texcoord[0], cBaseTexCoordTransform[1] );
#endif

#if SEAMLESS_DETAIL
	// FIXME: detail texcoord as a 2d xform doesn't make much sense here, so I just do enough so
	// that scale works. More smartness could allow 3d xform.
	o.SeamlessDetailTexCoord.xyz = (SEAMLESS_SCALE*cDetailTexCoordTransform[0].x) * v.position.xyz;
#else
	// Detail texture coordinates
	// FIXME: This shouldn't have to be computed all the time.
	o.detailTexCoord.x = dot( v.texcoord[0], cDetailTexCoordTransform[0] );
	o.detailTexCoord.y = dot( v.texcoord[0], cDetailTexCoordTransform[1] );
#endif

#if SEPARATE_DETAIL_UVS
	o.detailTexCoord.xy = v.texcoord[1].xy;
#endif

#if LIGHTING_PREVIEW
	// HLSL: "float dot=0.5+0.5*worldNormal*float3(0.7071,0.7071,0);", a float3 assigned to a
	// float, which HLSL truncates to its .x.
	float dot=(0.5+0.5*worldNormal*float3(0.7071,0.7071,0)).x;
	o.color.xyz=float3(dot,dot,dot);
#endif

	// _X360 only: o.flashlightSpacePos left out.

	// COLOR0 and COLOR1 reach the pixel shader through OpenGL's clamped vertex colors (PORTING.md rule 7).
	o.fogFactorW = saturate( o.fogFactorW );
#if SEAMLESS_DETAIL || SEAMLESS_BASE
	o.SeamlessWeights = saturate( o.SeamlessWeights );
#endif

	return o;
}
