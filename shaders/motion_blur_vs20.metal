// Port of motion_blur_vs20.fxc. Rules: PORTING.md.
// HLSL: materialsystem/stdshaders/motion_blur_vs20.fxc.
// (no STATIC or DYNAMIC combos)

// Valve's build passes /DSHADER_MODEL_VS_2_0=1 for a vs20 program; the loader does not (yet).
#ifndef SHADER_MODEL_VS_2_0
#define SHADER_MODEL_VS_2_0 1
#endif
#include "common_vs_fxc.metal"

// HLSL VS_INPUT, read from SourceVertex:
//	float3 vPos				: POSITION;		v.position.xyz
//	float2 vBaseTexCoord	: TEXCOORD0;	v.texcoord[0].xy

// Interpolated values ============================================================================
struct VS_OUTPUT
{
	float4 projPos		[[position]];			// HLSL: projPos : POSITION
	float4 vUv0			[[user(TEXCOORD0)]];	// float2
};

// Main ===========================================================================================
static VS_OUTPUT vertexMain( SourceVertex v, constant SourceConstants &c )
{
	VS_OUTPUT o = {};

	o.projPos.xyzw = float4( v.position.xyz, 1.0f );
	o.vUv0.xy = v.texcoord[0].xy;

	return o;
}
