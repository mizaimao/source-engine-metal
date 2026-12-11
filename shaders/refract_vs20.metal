// Port of Refract_vs20.fxc for the refract_vs20 label. Rules: PORTING.md.
// HLSL: materialsystem/stdshaders/Refract_vs20.fxc.

//  STATIC: "MODEL"					"0..1"
//  STATIC: "COLORMODULATE"         "0..1"

//	DYNAMIC: "COMPRESSED_VERTS"		"0..1"
//	DYNAMIC: "SKINNING"				"0..1"

// Valve's build passes /DSHADER_MODEL_VS_2_0=1 for a vs20 program; kept as the other files have it.
#ifndef SHADER_MODEL_VS_2_0
#define SHADER_MODEL_VS_2_0 1
#endif
#include "common_vs_fxc.metal"

constant bool g_bSkinning		= SKINNING ? true : false;
constant bool g_bModel			= MODEL ? true : false;

#define cBumpTexCoordTransform	(c.vc + SHADER_SPECIFIC_CONST_1)	// float4 [4], c49 to c52

#define g_flTime				(c.vc[SHADER_SPECIFIC_CONST_5].x)	// HLSL: const float

// HLSL VS_INPUT, read from SourceVertex:
//	float4 vPos							: POSITION;		v.position
//	float4 vBoneWeights					: BLENDWEIGHT;	v.blendWeight
//	float4 vBoneIndices					: BLENDINDICES;	v.blendIndices
//	float4 vNormal						: NORMAL;		v.normal
//	float4 vBaseTexCoord				: TEXCOORD0;	v.texcoord[0]
// #if !MODEL
//	float3 vTangentS					: TANGENT;		v.tangent.xyz
//	float3 vTangentT					: BINORMAL0;	v.binormal.xyz
// #else
//	float4 vUserData					: TANGENT;		v.tangent
// #endif
// #if COLORMODULATE
//	float4 vColor                       : COLOR0;		v.color
// #endif

// HLSL float3 fields are the .xyz of a float4 here (rule 6).
struct VS_OUTPUT
{
    float4 projPos					[[position]];			// HLSL: vProjPos_POSITION : POSITION
	// float vFog : FOG left out (PORTING.md rule 6)
	float4 vBumpTexCoord			[[user(TEXCOORD0)]];
	float4 vTangentEyeVect			[[user(TEXCOORD1)]];	// float3
	float4 vWorldNormal				[[user(TEXCOORD2)]];	// float3
	float4 vWorldTangent			[[user(TEXCOORD3)]];	// float3
	float4 vWorldBinormal			[[user(TEXCOORD4)]];	// float3
	float4 vRefractXYW				[[user(TEXCOORD5)]];	// float3
	float4 vWorldViewVector			[[user(TEXCOORD6)]];	// float3
#if COLORMODULATE
	float4 vColor                   [[user(COLOR0)]];
#endif
	float4 fogFactorW				[[user(COLOR1)]];

	float4 worldPos_projPosZ		[[user(TEXCOORD7)]];	// Necessary for pixel fog
};

static VS_OUTPUT vertexMain( SourceVertex v, constant SourceConstants &c )
{
	VS_OUTPUT o = {};

#if COLORMODULATE
	o.vColor = v.color;
#endif

	float3 worldNormal, worldPos, worldTangentS, worldTangentT;

	float3 vObjNormal;
#if MODEL
	float4 vObjTangent;
	DecompressVertex_NormalTangent( v.normal, v.tangent, vObjNormal, vObjTangent );

	SkinPositionNormalAndTangentSpace(
			g_bSkinning,
			v.position, vObjNormal, vObjTangent,
			v.blendWeight, v.blendIndices,
			worldPos, worldNormal, worldTangentS, worldTangentT, c );
#else
	DecompressVertex_Normal( v.normal, vObjNormal );

	worldPos = mul4x3( v.position, cModel[0] );
	worldTangentS = mul3x3( v.tangent.xyz, cModel[0] );		// HLSL: mul( v.vTangentS, ( const float3x3 )cModel[0] )
	worldTangentT = mul3x3( v.binormal.xyz, cModel[0] );	// HLSL: mul( v.vTangentT, ( const float3x3 )cModel[0] )
	worldNormal = mul3x3( vObjNormal, cModel[0] );			// HLSL: mul( vObjNormal, ( float3x3 )cModel[0] )
#endif

	// World normal
	o.vWorldNormal.xyz = normalize( worldNormal.xyz );

	// Projected position
	float4 vProjPos = mul4x4( float4( worldPos, 1 ), cViewProj );
	o.projPos = vProjPos;
	vProjPos.z = dot( float4( worldPos, 1 ), cViewProjZ );
	o.worldPos_projPosZ = float4( worldPos.xyz, vProjPos.z );
	//o.projNormal.xyz = mul( worldNormal, cViewProj );

	// Map projected position to the refraction texture
	float2 vRefractPos;
	vRefractPos.x = vProjPos.x;
	vRefractPos.y = -vProjPos.y; // invert Y
	vRefractPos = (vRefractPos + vProjPos.w) * 0.5f;

	// Refraction transform
	o.vRefractXYW.xyz = float3(vRefractPos.x, vRefractPos.y, vProjPos.w);

	// Compute fog based on the position
	float3 vWorldPos = mul4x3( v.position, cModel[0] );
	// HLSL: "o.fogFactorW = CalcFog( vWorldPos, vProjPos, FOGTYPE_RANGE );": the float4 vProjPos goes in
	// as a float3 (.xyz) and the float result fills all four components.
	o.fogFactorW = float4( CalcFog( vWorldPos, vProjPos.xyz, FOGTYPE_RANGE, c ) );
	// o.vFog = o.fogFactorW: FOG left out (PORTING.md rule 6)

	// Eye vector
	float3 vWorldEyeVect = normalize( cEyePos - vWorldPos );
	o.vWorldViewVector.xyz = -vWorldEyeVect.xyz;

	// Transform to the tangent space
	o.vTangentEyeVect.x = dot( vWorldEyeVect, worldTangentS );
	o.vTangentEyeVect.y = dot( vWorldEyeVect, worldTangentT );
	o.vTangentEyeVect.z = dot( vWorldEyeVect, worldNormal );

	// Tranform bump coordinates
	o.vBumpTexCoord.x = dot( v.texcoord[0], cBumpTexCoordTransform[0] );
	o.vBumpTexCoord.y = dot( v.texcoord[0], cBumpTexCoordTransform[1] );

	// Tranform bump coordinates (note wz, not zw)
	o.vBumpTexCoord.w = dot( v.texcoord[0], cBumpTexCoordTransform[2] );
	o.vBumpTexCoord.z = dot( v.texcoord[0], cBumpTexCoordTransform[3] );


	// Tangent space transform
	o.vWorldNormal.xyz = normalize( worldNormal.xyz );
	o.vWorldTangent.xyz = worldTangentS.xyz;
	o.vWorldBinormal.xyz = worldTangentT.xyz;

	// COLOR0 and COLOR1 reach the pixel shader through OpenGL's clamped vertex colors (PORTING.md rule 7).
#if COLORMODULATE
	o.vColor = saturate( o.vColor );
#endif
	o.fogFactorW = saturate( o.fogFactorW );

	return o;
}
