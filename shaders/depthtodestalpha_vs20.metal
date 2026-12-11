// Port of depthtodestalpha_vs20.fxc. Rules: PORTING.md.
// HLSL: materialsystem/stdshaders/depthtodestalpha_vs20.fxc.
// (no STATIC or DYNAMIC combos)
//
// Drawn by CBaseVSShader::DrawEqualDepthToDestAlpha (BaseVSShader.cpp) with depth test EQUAL,
// color writes off and alpha writes on, paired with depthtodestalpha_ps20b.

// Valve's build passes /DSHADER_MODEL_VS_2_0=1 for a vs20 program; the loader does not (yet).
#ifndef SHADER_MODEL_VS_2_0
#define SHADER_MODEL_VS_2_0 1
#endif
#include "common_vs_fxc.metal"

// The HLSL's VS_INPUT, filled from SourceVertex at the top of vertexMain.
struct VS_INPUT
{
	float4 vPos;		// POSITION
};

struct VS_OUTPUT
{
	float4 projPos [[position]];				// HLSL: vProjPos : POSITION
	float4 projPosZ [[user(TEXCOORD0)]];		// float
};


static VS_OUTPUT vertexMain( SourceVertex sourceVertex, constant SourceConstants &c )
{
	const VS_INPUT v = { sourceVertex.position };

	VS_OUTPUT o = {};

	o.projPos = mul4x4( v.vPos, cModelViewProj );
	o.projPosZ.x = o.projPos.z;

	return o;
}
