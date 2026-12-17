// Port of eye_refract_vs20.fxc. Rules: PORTING.md.
// The vertex program of EyeRefract (Draw_Eyes_Refract_Internal in eye_refract_helper.cpp), for
// the normal pass and the flashlight pass, paired with eye_refract_ps20b.

// STATIC: "INTRO"				"0..1"
// STATIC: "HALFLAMBERT"		"0..1"
// STATIC: "FLASHLIGHT"			"0..1"
// STATIC: "LIGHTWARPTEXTURE"	"0..1"

// DYNAMIC: "COMPRESSED_VERTS"	"0..1"
// DYNAMIC: "SKINNING"			"0..1"
// DYNAMIC: "DOWATERFOG"		"0..1"
// DYNAMIC: "DYNAMIC_LIGHT"		"0..1"
// DYNAMIC: "STATIC_LIGHT"		"0..1"
// DYNAMIC: "NUM_LIGHTS"		"0..4"
// DYNAMIC: "MORPHING"			"0..1" [vs30]

// Valve's build passes /DSHADER_MODEL_VS_2_0=1 for a vs20 program; the loader does not (yet).
#ifndef SHADER_MODEL_VS_2_0
#define SHADER_MODEL_VS_2_0 1
#endif

// HLSL: #include "vortwarp_vs20_helper.h", which includes common_vs_fxc.h and adds Sine,
// QuadraticBezier, CubicBezier and WorldSpaceVertexProcess. Only the INTRO code calls them, and
// that header has no Metal port (see the #error under INTRO in vertexMain).
#include "common_vs_fxc.metal"

constant bool g_bSkinning		= SKINNING ? true : false;
constant int  g_iFogType		= DOWATERFOG;
constant bool g_bHalfLambert	= HALFLAMBERT ? true : false;

#define g_cEyeOrigin			(c.vc[SHADER_SPECIFIC_CONST_0].xyz)		// HLSL: const float3
#define g_vIrisProjectionU		(c.vc[SHADER_SPECIFIC_CONST_2])
#define g_vIrisProjectionV		(c.vc[SHADER_SPECIFIC_CONST_3])
#define g_vFlashlightPosition	(c.vc[SHADER_SPECIFIC_CONST_4])

#if INTRO
// Valve's C++ sets the intro constant at SHADER_SPECIFIC_CONST_6, which this reads at _5; kept.
#define g_vConst4				(c.vc[SHADER_SPECIFIC_CONST_5])
#define g_vModelOrigin g_vConst4.xyz
#define g_flTime       g_vConst4.w
#endif

#define g_vFlashlightMatrixRow1	(c.vc[SHADER_SPECIFIC_CONST_6])
#define g_vFlashlightMatrixRow2	(c.vc[SHADER_SPECIFIC_CONST_7])
#define g_vFlashlightMatrixRow3	(c.vc[SHADER_SPECIFIC_CONST_8])
#define g_vFlashlightMatrixRow4	(c.vc[SHADER_SPECIFIC_CONST_9])

// SHADER_MODEL_VS_3_0 only: cMorphTargetTextureDim, cMorphSubrect and morphSampler left out.

// HLSL VS_INPUT, read from SourceVertex:
//	float4 vPos					: POSITION;		v.position			// Position
//	float4 vBoneWeights			: BLENDWEIGHT;	v.blendWeight		// Skin weights
//	float4 vBoneIndices			: BLENDINDICES;	v.blendIndices		// Skin indices
//	float4 vTexCoord0			: TEXCOORD0;	v.texcoord[0]		// Base (sclera) texture coordinates
//	float3 vPosFlex				: POSITION1;	v.positionFlex.xyz	// Position deltas
//	(SHADER_MODEL_VS_3_0 only: float vVertexID : POSITION2)

// HLSL float3 fields are the .xyz of a float4 here (rule 6).
struct VS_OUTPUT
{
	float4 projPos							[[position]];			// Projection-space position
	// float fog : FOG left out (PORTING.md rule 6)
	float4 vAmbientOcclUv_fallbackCorneaUv	[[user(TEXCOORD0)]];	// Base texture coordinate
	float4 cVertexLight						[[user(TEXCOORD1)]];	// Vertex-lit color (Note: w is used for flashlight pass)
	float4 vTangentViewVector				[[user(TEXCOORD2)]];	// Tangent view vector (Note: w is used for flashlight pass)
	float4 vWorldPosition_ProjPosZ			[[user(TEXCOORD3)]];
	float4 vWorldNormal						[[user(TEXCOORD4)]];	// float3: World-space normal
	float4 vWorldTangent					[[user(TEXCOORD5)]];	// float3: World-space tangent
	float4 vLightFalloffCosine01			[[user(TEXCOORD6)]];	// Light falloff and cosine terms for first two local lights
	float4 vLightFalloffCosine23			[[user(TEXCOORD7)]];	// Light falloff and cosine terms for next two local lights

	float4 vWorldBinormal					[[user(COLOR0)]];		// float3: World-space normal
};

static VS_OUTPUT vertexMain( SourceVertex v, constant SourceConstants &c )
{
	VS_OUTPUT o = {};		// HLSL: "VS_OUTPUT o;", every field written below (PORTING.md rule 6: start zeroed)

	bool bDynamicLight = DYNAMIC_LIGHT ? true : false;
	bool bStaticLight = STATIC_LIGHT ? true : false;
	int nNumLights = NUM_LIGHTS;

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

	// Transform the position
	float3 vWorldPosition;
	SkinPosition( g_bSkinning, vPosition, v.blendWeight, v.blendIndices, vWorldPosition, c );

	// Note: I'm relying on the iris projection vector math not changing or this will break
	float3 vEyeSocketUpVector = normalize( -g_vIrisProjectionV.xyz );
	float3 vEyeSocketLeftVector = normalize( -g_vIrisProjectionU.xyz );

#if INTRO
#error "INTRO not ported: WorldSpaceVertexProcess is in vortwarp_vs20_helper.h, which has no Metal port"
	float3 dummy = float3( 0.0f, 0.0f, 0.0f );
	WorldSpaceVertexProcess( g_flTime, g_vModelOrigin, vWorldPosition, dummy, dummy, dummy );
#endif

	o.vWorldPosition_ProjPosZ.xyz = vWorldPosition.xyz;

	// Transform into projection space
	//vWorldPosition -= ( vWorldPosition - g_cEyeOrigin ) * 0.9; //Debug to visualize eye origin
	float4 vProjPos = mul4x4( float4( vWorldPosition, 1.0f ), cViewProj );
	o.projPos = vProjPos;
	vProjPos.z = dot( float4( vWorldPosition, 1.0f ), cViewProjZ );


	o.vWorldPosition_ProjPosZ.w = vProjPos.z;

	// Set fixed-function fog factor
	// o.fog = CalcFog( vWorldPosition, vProjPos.xyz, g_iFogType, c ): FOG left out (PORTING.md rule 6)

	// Normal = (Pos - Eye origin)
	float3 vWorldNormal = normalize( vWorldPosition.xyz - g_cEyeOrigin.xyz );
	o.vWorldNormal.xyz = vWorldNormal.xyz;

	// Tangent & binormal (the HLSL's commented-out variant left out)
	float3 vWorldTangent = normalize( cross( vEyeSocketUpVector.xyz, vWorldNormal.xyz ) );
	o.vWorldTangent.xyz = vWorldTangent.xyz;

	float3 vWorldBinormal = normalize( cross( vWorldNormal.xyz, vWorldTangent.xyz ) );
	o.vWorldBinormal.xyz = vWorldBinormal.xyz * 0.5f + 0.5f;

	float3 vWorldViewVector = normalize (vWorldPosition.xyz - cEyePos.xyz);
	o.vTangentViewVector.xyz = Vec3WorldToTangentNormalized (vWorldViewVector.xyz, vWorldNormal.xyz, vWorldTangent.xyz, vWorldBinormal.xyz);

	// AV - I think this will effectively make the eyeball less rounded left to right to help vertext lighting quality
	// AV - Note: This probably won't look good if put on an exposed eyeball
	//float vNormalDotSideVec = -dot( vWorldNormal, g_vEyeballUp ) * 0.5f;
	float vNormalDotSideVec = -dot( vWorldNormal, vEyeSocketLeftVector) * 0.5f;
	float3 vBentWorldNormal = normalize(vNormalDotSideVec * vEyeSocketLeftVector + vWorldNormal);

	// Compute vertex lighting
	o.cVertexLight.a = 0.0f; //Only used for flashlight pass
	o.cVertexLight.rgb = DoLightingUnrolled( vWorldPosition, vBentWorldNormal, float3(0.0f, 0.0f, 0.0f), bStaticLight, bDynamicLight, g_bHalfLambert, nNumLights, c );

	// Only interpolate ambient light for TF NPR lighting
	bool bDoDiffuseWarp = LIGHTWARPTEXTURE ? true : false;
	if ( bDoDiffuseWarp )
	{
		if( bDynamicLight )
		{
			o.cVertexLight.rgb = AmbientLight( vBentWorldNormal.xyz, c );
		}
		else
		{
			o.cVertexLight.rgb = float3( 0.0f, 0.0f, 0.0f );
		}
	}

// NOTE: it appears that o.vLightFalloffCosine01 and o.vLightFalloffCosine23 are filled in even if
// we don't have enough lights, meaning we pass garbage to the pixel shader which then throws it away

	// Light falloff for first two local lights
	o.vLightFalloffCosine01.x = VertexAttenInternal( vWorldPosition.xyz, 0, c );
	o.vLightFalloffCosine01.y = VertexAttenInternal( vWorldPosition.xyz, 1, c );
	o.vLightFalloffCosine01.z = CosineTermInternal( vWorldPosition.xyz, vWorldNormal.xyz, 0, g_bHalfLambert, c );
	o.vLightFalloffCosine01.w = CosineTermInternal( vWorldPosition.xyz, vWorldNormal.xyz, 1, g_bHalfLambert, c );

	// Light falloff for next two local lights
	o.vLightFalloffCosine23.x = VertexAttenInternal( vWorldPosition.xyz, 2, c );
	o.vLightFalloffCosine23.y = VertexAttenInternal( vWorldPosition.xyz, 3, c );
	o.vLightFalloffCosine23.z = CosineTermInternal( vWorldPosition.xyz, vWorldNormal.xyz, 2, g_bHalfLambert, c );
	o.vLightFalloffCosine23.w = CosineTermInternal( vWorldPosition.xyz, vWorldNormal.xyz, 3, g_bHalfLambert, c );

	// Texture coordinates set by artists for ambient occlusion
	o.vAmbientOcclUv_fallbackCorneaUv.xy = v.texcoord[0].xy;

	// Cornea uv for ps.2.0 fallback
	float2 vCorneaUv; // Note: Cornea texture is a cropped version of the iris texture
	vCorneaUv.x = dot( g_vIrisProjectionU, float4( vWorldPosition, 1.0f ) );
	vCorneaUv.y = dot( g_vIrisProjectionV, float4( vWorldPosition, 1.0f ) );
	float2 vSphereUv = ( vCorneaUv.xy * 0.5f ) + 0.25f;
	o.vAmbientOcclUv_fallbackCorneaUv.wz = vCorneaUv.xy; // Note: wz unpacks faster than zw in ps.2.0!

	// Step on the vertex light interpolator for the flashlight tex coords
	bool bFlashlight = ( FLASHLIGHT != 0 ) ? true : false;
	o.vTangentViewVector.w = 0.0f;
	if ( bFlashlight )
	{
		o.cVertexLight.x = dot( g_vFlashlightMatrixRow1.xyzw, float4( vWorldPosition, 1.0f ) );
		o.cVertexLight.y = dot( g_vFlashlightMatrixRow2.xyzw, float4( vWorldPosition, 1.0f ) );
		o.cVertexLight.z = dot( g_vFlashlightMatrixRow3.xyzw, float4( vWorldPosition, 1.0f ) );
		o.cVertexLight.w = dot( g_vFlashlightMatrixRow4.xyzw, float4( vWorldPosition, 1.0f ) );

		o.vTangentViewVector.w = saturate( dot( vBentWorldNormal.xyz, normalize ( g_vFlashlightPosition.xyz - vWorldPosition.xyz ) ) ); // Flashlight N.L with modified normal

		// Half lambert version
		//o.cVertexLight.z = dot( vBentWorldNormal.xyz, normalize ( g_vFlashlightPosition.xyz - vWorldPosition.xyz ) ); // Flashlight N.L with modified normal
		//o.cVertexLight.z = ( o.cVertexLight.z * 0.5f ) + 0.5f;
		//o.cVertexLight.z *= o.cVertexLight.z;
	}

	// COLOR0 reaches the pixel shader through OpenGL's clamped vertex colors (PORTING.md rule 7).
	o.vWorldBinormal = saturate( o.vWorldBinormal );

	return o;
}
