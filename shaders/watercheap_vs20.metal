// Port of WaterCheap_vs20.fxc. Rules: PORTING.md.
// STATIC: "BLEND"		"0..1"

// Valve's build passes /DSHADER_MODEL_VS_2_0=1 for a vs20 program; the loader does not (yet).
#ifndef SHADER_MODEL_VS_2_0
#define SHADER_MODEL_VS_2_0 1
#endif

#include "common_vs_fxc.metal"

// HLSL VS_INPUT, read from SourceVertex:
//	float4 vPos							: POSITION;		v.position
//	float4 vNormal						: NORMAL;		v.normal
//	float2 vNormalMapCoord				: TEXCOORD0;	v.texcoord[0].xy
//	float3 vTangentS					: TANGENT;		v.tangent.xyz
//	float3 vTangentT					: BINORMAL;		v.binormal.xyz

// HLSL float2 and float3 fields are the .xy and .xyz of a float4 here (rule 6).
//
// tangentSpaceTranspose is an HLSL float3x3 at TEXCOORD2 to TEXCOORD4, one column per register,
// packed as lightmappedgeneric_vs20.metal explains: TEXCOORD2 = ( row0.x, row1.x, row2.x ) and
// so on. watercheap_ps20b.metal reads it the same way.
struct VS_OUTPUT
{
    float4 projPos					[[position]];
	// float fog : FOG left out (PORTING.md rule 6)
	float4 normalMapTexCoord		[[user(TEXCOORD0)]];	// float2
	float4 worldVertToEyeVector		[[user(TEXCOORD1)]];	// float3
	float4 tangentSpaceTranspose0	[[user(TEXCOORD2)]];	// float3x3 column 0 (.xyz)
	float4 tangentSpaceTranspose1	[[user(TEXCOORD3)]];	// column 1
	float4 tangentSpaceTranspose2	[[user(TEXCOORD4)]];	// column 2
	float4 vRefract_W_ProjZ			[[user(TEXCOORD5)]];
	float4 vExtraBumpTexCoord		[[user(TEXCOORD6)]];
	float4 fogFactorW				[[user(COLOR1)]];
};

#define cNormalMapTransform	(c.vc + SHADER_SPECIFIC_CONST_0)	// float4 [2]
#define TexOffsets			(c.vc[SHADER_SPECIFIC_CONST_3])

static VS_OUTPUT vertexMain( SourceVertex v, constant SourceConstants &c )
{
	VS_OUTPUT o = {};

	float3 vObjNormal;
	DecompressVertex_Normal( v.normal, vObjNormal );

	float4 projPos;
	float3 worldPos;

	projPos = mul4x4( v.position, cModelViewProj );
	o.projPos = projPos;

#if BLEND
	// Map projected position to the reflection texture
	o.vRefract_W_ProjZ.x = projPos.x;
	o.vRefract_W_ProjZ.y = -projPos.y; // invert Y
	// HLSL: "o.vRefract_W_ProjZ.xy = (o.vRefract_W_ProjZ + projPos.w) * 0.5f;", a float4 assigned
	// to .xy, which keeps its .xy.
	o.vRefract_W_ProjZ.xy = ((o.vRefract_W_ProjZ + projPos.w) * 0.5f).xy;
	o.vRefract_W_ProjZ.z = projPos.w;
#endif

	o.vRefract_W_ProjZ.w = projPos.z;

	worldPos = mul4x3( v.position, cModel[0] );

	float3 worldTangentS = mul3x3( v.tangent.xyz, cModel[0] );
	float3 worldTangentT = mul3x3( v.binormal.xyz, cModel[0] );
	float3 worldNormal = mul3x3( vObjNormal, cModel[0] );
	// The HLSL writes the rows of o.tangentSpaceTranspose; they are collected here and stored as
	// columns (see VS_OUTPUT).
	float3 tangentSpaceTranspose[3];
	tangentSpaceTranspose[0] = worldTangentS;
	tangentSpaceTranspose[1] = worldTangentT;
	tangentSpaceTranspose[2] = worldNormal;
	o.tangentSpaceTranspose0 = float4( tangentSpaceTranspose[0].x, tangentSpaceTranspose[1].x, tangentSpaceTranspose[2].x, 0.0f );
	o.tangentSpaceTranspose1 = float4( tangentSpaceTranspose[0].y, tangentSpaceTranspose[1].y, tangentSpaceTranspose[2].y, 0.0f );
	o.tangentSpaceTranspose2 = float4( tangentSpaceTranspose[0].z, tangentSpaceTranspose[1].z, tangentSpaceTranspose[2].z, 0.0f );

	float3 worldVertToEyeVector = VSHADER_VECT_SCALE * (cEyePos - worldPos);
	o.worldVertToEyeVector.xyz = worldVertToEyeVector;

	// FIXME: need to add a normalMapTransform to all of the water shaders.
	//o.normalMapTexCoord.x = dot( v.vNormalMapCoord, cNormalMapTransform[0] ) + cNormalMapTransform[0].w;
	//o.normalMapTexCoord.y = dot( v.vNormalMapCoord, cNormalMapTransform[1] ) + cNormalMapTransform[1].w;
	o.normalMapTexCoord.xy = v.texcoord[0].xy;

	float f45x=v.texcoord[0].x+v.texcoord[0].y;
	float f45y=v.texcoord[0].y-v.texcoord[0].x;
	o.vExtraBumpTexCoord.x=f45x*0.1+TexOffsets.x;
	o.vExtraBumpTexCoord.y=f45y*0.1+TexOffsets.y;
	o.vExtraBumpTexCoord.z=v.texcoord[0].y*0.45+TexOffsets.z;
	o.vExtraBumpTexCoord.w=v.texcoord[0].x*0.45+TexOffsets.w;

	// HLSL assigns the float CalcFog returns to the float4 fogFactorW, which replicates it.
	o.fogFactorW = float4( CalcFog( worldPos, projPos.xyz, FOGTYPE_RANGE, c ) );
	// o.fog = o.fogFactorW: FOG left out (PORTING.md rule 6)

	// COLOR1 reaches the pixel shader through OpenGL's clamped vertex colors (PORTING.md rule 7).
	o.fogFactorW = saturate( o.fogFactorW );

	return o;
}
