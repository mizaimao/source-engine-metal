// Port of eyeglint_vs20.fxc. Rules: PORTING.md.
// HLSL: materialsystem/stdshaders/eyeglint_vs20.fxc.
//
// Vertex shader to pass through texcoords needed to run the
// procedural glint generation inner loop in the pixel shader

// Valve's build passes /DSHADER_MODEL_VS_2_0=1 for a vs20 program; the loader does not (yet).
#ifndef SHADER_MODEL_VS_2_0
#define SHADER_MODEL_VS_2_0 1
#endif
#include "common_vs_fxc.metal"

// HLSL VS_INPUT, read from SourceVertex:
//	float3 vPos			: POSITION;		v.position.xyz
//	float2 tc			: TEXCOORD0;	v.texcoord[0].xy	// Interpolated coordinate of current texel in 3x3 quad
//	float2 glintCenter	: TEXCOORD1;	v.texcoord[1].xy	// Uniform value containing center of glint in local 3x3 quad
//	float3 glintColor	: TEXCOORD2;	v.texcoord[2].xyz	// Uniform value of color of glint

struct VS_OUTPUT
{
    float4 projPos		[[position]];
	float4 tc			[[user(TEXCOORD0)]];	// float2	Interpolated coordinate of current texel in 3x3 quad
	float4 glintCenter	[[user(TEXCOORD1)]];	// float2	Uniform value containing center of glint in local 3x3 quad
	float4 glintColor	[[user(TEXCOORD2)]];	// float3	Uniform value of color of glint
};

static VS_OUTPUT vertexMain( SourceVertex v, constant SourceConstants &c )
{
	VS_OUTPUT o = {};
	o.projPos = float4( v.position.xyz, 1.0f );
	o.tc.xy = v.texcoord[0].xy;
	o.glintCenter.xy = v.texcoord[1].xy;
	o.glintColor.xyz = v.texcoord[2].xyz;
	return o;
}
