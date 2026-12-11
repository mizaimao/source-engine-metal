// Port of shadowmodel_vs20.fxc. Rules: PORTING.md.
// HLSL: materialsystem/stdshaders/shadowmodel_vs20.fxc.
//	DYNAMIC: "DOWATERFOG"			"0..1"
//	DYNAMIC: "SKINNING"				"0..1"

// shadowmodel_dx9.cpp (class ShadowModel_DX9) draws it with shadowmodel_ps20.

// Valve's build passes /DSHADER_MODEL_VS_2_0=1 for a vs20 program; the loader does not (yet).
#ifndef SHADER_MODEL_VS_2_0
#define SHADER_MODEL_VS_2_0 1
#endif
#include "common_vs_fxc.metal"

constant bool g_bSkinning		= SKINNING ? true : false;
constant int  g_FogType			= DOWATERFOG;

#define cShadowTextureMatrix	(c.vc + SHADER_SPECIFIC_CONST_0)	// float4 [3]
#define cTexOrigin				(c.vc[SHADER_SPECIFIC_CONST_3])		// float4
#define cTexScale				(c.vc[SHADER_SPECIFIC_CONST_4])		// float4

// { Shadow falloff offset, 1/Shadow distance, Shadow scale, 0 }
#define cShadowConstants		(c.vc[SHADER_SPECIFIC_CONST_5].xyz)	// float3
#define flShadowFalloffOffset	cShadowConstants.x
#define flOneOverShadowDist		cShadowConstants.y
#define flShadowScale			cShadowConstants.z


// HLSL VS_INPUT, read from SourceVertex:
//	float4 vPos				: POSITION;		v.position
//	float3 vNormal			: NORMAL;		v.normal.xyz
//	float4 vBoneWeights		: BLENDWEIGHT;	v.blendWeight
//	float4 vBoneIndices		: BLENDINDICES;	v.blendIndices

// HLSL float3 and float fields are the .xyz and .x of a float4 here (rule 6).
struct VS_OUTPUT
{
	float4 projPos			[[position]];			// Projection-space position
	float4 T0				[[user(TEXCOORD0)]];	// float3. PS wants this to be 4D but VS doesn't? (see original asm sources)
	float4 T1				[[user(TEXCOORD1)]];	// float3
	float4 T2				[[user(TEXCOORD2)]];	// float3
	float4 T3				[[user(TEXCOORD3)]];	// float
	float4 vColor			[[user(COLOR0)]];
	// float fog : FOG left out (PORTING.md rule 6)
};

static VS_OUTPUT vertexMain( SourceVertex v, constant SourceConstants &c )
{
	// HLSL: "VS_OUTPUT o;", not zeroed. Zeroed here as rule 6 asks, which matters for one value:
	// the HLSL never writes T0.w (T0 is a float3), and shadowmodel_ps20 reads it as its lerp
	// factor ("i.T0.a is uninitialized by the vs"). It reaches the pixel program as 0 here.
	VS_OUTPUT o = {};

	// Perform skinning
	float3 worldNormal, worldPos;
	SkinPositionAndNormal( g_bSkinning, v.position, v.normal.xyz, v.blendWeight, v.blendIndices, worldPos, worldNormal, c );

	// Transform into projection space
	o.projPos = mul4x4( float4( worldPos, 1 ), cViewProj );

	// Compute fog
	// o.fog = CalcFog( worldPos, o.projPos, g_FogType ): FOG left out (PORTING.md rule 6), and with it
	// the only reader of g_FogType.
	(void)g_FogType;

	// Transform position into texture space (from 0 to 1)
	// HLSL: dot products with the .xyz of each register, so the matrix's fourth column (the
	// translation that SetVertexShaderMatrix3x4 puts in .w) is not added; the original asm
	// (ShadowModel.vsh) used dp4 with the full position. Ported as the HLSL has it.
	float3 vTexturePos;
	vTexturePos.x = dot( worldPos.xyz, cShadowTextureMatrix[0].xyz );
	vTexturePos.y = dot( worldPos.xyz, cShadowTextureMatrix[1].xyz );
	vTexturePos.z = dot( worldPos.xyz, cShadowTextureMatrix[2].xyz );

	// Figure out the shadow fade amount
	float flShadowFade = ( vTexturePos.z - flShadowFalloffOffset ) * flOneOverShadowDist;

	// Offset it into the texture
	// HLSL: float3 * float4 + float4 assigned to the float3 T0, truncated to .xyz.
	o.T0.xyz = vTexturePos * cTexScale.xyz + cTexOrigin.xyz;

	// We're doing clipping by using texkill
	o.T1.xyz = vTexturePos.xyz;		// Also clips when shadow z < 0 !
	o.T2.xyz = float3( 1.0f, 1.0f, 1.0f ) - vTexturePos.xyz;
	o.T2.z = 1.0f - flShadowFade;	// Clips when shadow z > shadow distance

	// We're doing backface culling by using texkill also (wow yucky)
	// --------------------------------------------------------------
	// Transform z component of normal in texture space
	// If it's negative, then don't draw the pixel
	// HLSL: dot( float3, float4 ), which truncates the register to its .xyz.
	o.T3.x = dot( worldNormal, -cShadowTextureMatrix[2].xyz );

	// Shadow color, falloff
	o.vColor.xyz = cModulationColor.xyz;
	o.vColor.w = flShadowFade * flShadowScale;

	// COLOR0 reaches the pixel shader through OpenGL's clamped vertex colors (PORTING.md rule 7).
	o.vColor = saturate( o.vColor );

	return o;
}
