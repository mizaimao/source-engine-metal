// Port of lightmappedgeneric_flashlight_vs20.fxc. Rules: PORTING.md.
// HLSL: materialsystem/stdshaders/lightmappedgeneric_flashlight_vs20.fxc.
// The vertex program of the flashlight pass on map surfaces (DrawFlashlight_dx90 in
// BaseVSShader.cpp), paired with flashlight_ps20b.

//	STATIC: "NORMALMAP"				"0..1"
//  STATIC: "WORLDVERTEXTRANSITION" "0..1"
//  STATIC: "SEAMLESS"				"0..1"
//  STATIC: "DETAIL"				"0..1"
//	DYNAMIC: "DOWATERFOG"			"0..1"

// Valve's build passes /DSHADER_MODEL_VS_2_0=1 for a vs20 program; the loader does not (yet).
#ifndef SHADER_MODEL_VS_2_0
#define SHADER_MODEL_VS_2_0 1
#endif
#include "common_vs_fxc.metal"

#define g_FlashlightPos							(c.vc[SHADER_SPECIFIC_CONST_0].xyz)	// HLSL: const float3
#define g_FlashlightWorldToTexture				(c.vc + SHADER_SPECIFIC_CONST_1)		// float4x4, through SHADER_SPECIFIC_CONST_4
#define g_FlashlightAttenuationFactors			(c.vc[SHADER_SPECIFIC_CONST_5])

#if SEAMLESS
#define SeamlessScale							(c.vc[SHADER_SPECIFIC_CONST_6])
#define SEAMLESS_SCALE (SeamlessScale.x)
#endif
#define cBaseTexCoordTransform					(c.vc + SHADER_SPECIFIC_CONST_6)		// float4 [2]
#define cNormalMapOrDetailTexCoordTransform		(c.vc + SHADER_SPECIFIC_CONST_8)		// float4 [2]

constant int g_FogType					= DOWATERFOG;

// The HLSL's VS_INPUT, filled from SourceVertex at the top of vertexMain.
struct VS_INPUT
{
	float3 vPos;							// POSITION //This HAS to match lightmappedgeneric_vs20.fxc's position input. Otherwise depth fighting errors occur on the 360
	float4 vNormal;							// NORMAL
	float2 vBaseTexCoord;					// TEXCOORD0
#if WORLDVERTEXTRANSITION
	float2 vLightmapTexCoord;				// TEXCOORD1
	float4 vColor;							// COLOR0
#endif
#if NORMALMAP
	float3 vTangentS;						// TANGENT
	float3 vTangentT;						// BINORMAL
#endif
};

// HLSL float2 and float3 fields are the .xy and .xyz of a float4 here (rule 6). The FOG output is
// left out (rule 6). No field is COLOR0 or COLOR1, so nothing is clamped (rule 7).
struct VS_OUTPUT
{
	float4 projPos					[[position]];
	// float fog : FOG left out (PORTING.md rule 6)

	float4 spotTexCoord				[[user(TEXCOORD0)]];

#if SEAMLESS
	float4 SeamlessTexCoord			[[user(TEXCOORD1)]];	// float3
#else
	float4 baseTexCoord				[[user(TEXCOORD1)]];	// float2
#endif

#if NORMALMAP
	float4 tangentPosToLightVector	[[user(TEXCOORD2)]];	// float3
	float4 normalMapTexCoord		[[user(TEXCOORD3)]];	// float2
#else
	float4 worldPosToLightVector	[[user(TEXCOORD2)]];	// float3
	float4 normal					[[user(TEXCOORD3)]];	// float3
#endif

	float4 detailCoords				[[user(TEXCOORD4)]];	// float2
	float4 worldPos_worldTransition	[[user(TEXCOORD5)]];
	float4 vProjPos					[[user(TEXCOORD6)]];	// float3
	float4 fogFactorW				[[user(TEXCOORD7)]];
};

static inline float RemapValClamped( float val, float A, float B, float C, float D)
{
	float cVal = (val - A) / (B - A);
	cVal = saturate( cVal );

	return C + (D - C) * cVal;
}


static VS_OUTPUT vertexMain( SourceVertex sourceVertex, constant SourceConstants &c )
{
	VS_INPUT v;
	v.vPos = sourceVertex.position.xyz;
	v.vNormal = sourceVertex.normal;
	v.vBaseTexCoord = sourceVertex.texcoord[0].xy;
#if WORLDVERTEXTRANSITION
	v.vLightmapTexCoord = sourceVertex.texcoord[1].xy;
	v.vColor = sourceVertex.color;
#endif
#if NORMALMAP
	v.vTangentS = sourceVertex.tangent.xyz;
	v.vTangentT = sourceVertex.binormal.xyz;
#endif

	VS_OUTPUT o = {};

	float3 vObjNormal;
	DecompressVertex_Normal( v.vNormal, vObjNormal );

	float4 projPos;
	float3 worldPos;
	float3 worldNormal;
	float3 eyeVector;

	//Projection math HAS to match lightmappedgeneric_vs20.fxc's math exactly. Otherwise depth fighting errors occur on the 360
	projPos = mul4x4( float4( v.vPos, 1 ), cModelViewProj );
	o.projPos = projPos;
	o.vProjPos.xyz = projPos.xyw;

	worldPos = mul4x3( float4( v.vPos, 1 ), cModel[0] );
	worldNormal = mul3x3( vObjNormal, cModel[0] );

	o.worldPos_worldTransition = float4( worldPos.xyz, 1.0f );

	// HLSL: CalcFog's float result assigned to the float4 (replicated), and projPos passed to its
	// float3 parameter (truncated to .xyz).
	o.fogFactorW = float4( CalcFog( worldPos, projPos.xyz, g_FogType, c ) );
	// o.fog = o.fogFactorW.w: FOG left out (PORTING.md rule 6)

#if NORMALMAP
	// HLSL: mul( float3, float4x3 ), which truncates the matrix to its float3x3.
	float3 worldTangentS = mul3x3( v.vTangentS, cModel[0] );
	float3 worldTangentT = mul3x3( v.vTangentT, cModel[0] );
#endif
#if SEAMLESS
	float3 vNormal=normalize( worldNormal );
	o.fogFactorW.xyz = vNormal * vNormal;           // sums to 1.
	o.SeamlessTexCoord.xyz = SEAMLESS_SCALE*worldPos;

	// Generate new tangent and binormal with seamless projection
	#if NORMALMAP
		// Brute-force for prototype - This must match the projection in the pixel shader!
		//float3 vVecX = { 1.0f, 0.0f, 0.0f };
		//float3 vVecY = { 0.0f, 1.0f, 0.0f };
		//float3 vVecZ = { 0.0f, 0.0f, 1.0f };
		//worldTangentS.xyz = normalize( ( o.fogFactorW.x * vVecZ.xyz ) + ( o.fogFactorW.y * vVecX.xyz ) + ( o.fogFactorW.z * vVecX.xyz ) );
  		//worldTangentT.xyz = normalize( ( o.fogFactorW.x * vVecY.xyz ) + ( o.fogFactorW.y * vVecZ.xyz ) + ( o.fogFactorW.z * vVecY.xyz ) );

		// Optimized version - This must match the projection in the pixel shader!
		worldTangentS.xyz = normalize( float3( o.fogFactorW.y + o.fogFactorW.z, 0.0f, o.fogFactorW.x ) );
		worldTangentT.xyz = normalize( float3( 0.0f, o.fogFactorW.x + o.fogFactorW.z, o.fogFactorW.y ) );
	#endif
#else
#if (SEAMLESS == 0 )
	// HLSL: dot( float2, float4 ), which truncates the register to its .xy.
	o.baseTexCoord.x = dot( v.vBaseTexCoord, cBaseTexCoordTransform[0].xy ) + cBaseTexCoordTransform[0].w;
	o.baseTexCoord.y = dot( v.vBaseTexCoord, cBaseTexCoordTransform[1].xy ) + cBaseTexCoordTransform[1].w;
#endif
#endif

	float4 spotTexCoord = mul4x4( float4( worldPos, 1.0f ), g_FlashlightWorldToTexture );
	o.spotTexCoord = spotTexCoord.xyzw;

	float3 worldPosToLightVector = g_FlashlightPos - worldPos;
#if NORMALMAP

#if (DETAIL == 0)
	o.normalMapTexCoord.x = dot( v.vBaseTexCoord, cNormalMapOrDetailTexCoordTransform[0].xy ) + cNormalMapOrDetailTexCoordTransform[0].w;
	o.normalMapTexCoord.y = dot( v.vBaseTexCoord, cNormalMapOrDetailTexCoordTransform[1].xy ) + cNormalMapOrDetailTexCoordTransform[1].w;
#else

#if SEAMLESS
	o.normalMapTexCoord.xy = v.vBaseTexCoord;
#else
	o.normalMapTexCoord.xy = o.baseTexCoord.xy;
#endif

#endif

	o.tangentPosToLightVector.x = dot( worldPosToLightVector, worldTangentS );
	o.tangentPosToLightVector.y = dot( worldPosToLightVector, worldTangentT );
	o.tangentPosToLightVector.z = dot( worldPosToLightVector, worldNormal );
#else
	o.worldPosToLightVector.xyz = worldPosToLightVector;
	o.normal.xyz = worldNormal;
#endif

#if DETAIL
	o.detailCoords.x = dot( v.vBaseTexCoord, cNormalMapOrDetailTexCoordTransform[0].xy ) + cNormalMapOrDetailTexCoordTransform[0].w;
	o.detailCoords.y = dot( v.vBaseTexCoord, cNormalMapOrDetailTexCoordTransform[1].xy ) + cNormalMapOrDetailTexCoordTransform[1].w;
#else
	o.detailCoords.xy = float2(0,0);
#endif

	//float3 delta = worldPosToLightVector;
	//float distSquared = dot( delta, delta );
	//float dist = sqrt( distSquared );
	//float farZ = g_FlashlightAttenuationFactors.w;
	//float endFalloffFactor = RemapValClamped( dist, farZ, 0.6f * farZ, 0.0f, 1.0f );
	//o.projPos_atten.w = endFalloffFactor * dot( g_FlashlightAttenuationFactors, float3( 1.0f, 1.0f/dist, 1.0f/distSquared ) );
	//o.projPos_atten.w = saturate( o.projPos_atten.w );

#if WORLDVERTEXTRANSITION
	o.worldPos_worldTransition.w = v.vColor.w;
#endif

	return o;
}
