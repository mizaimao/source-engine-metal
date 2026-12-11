// Port of Downsample_vs20.fxc (the game's label is Downsample_vs20). Rules: PORTING.md.
// (no STATIC or DYNAMIC combos)

// Valve's build passes /DSHADER_MODEL_VS_2_0=1 for a vs20 program; the loader does not (yet).
#ifndef SHADER_MODEL_VS_2_0
#define SHADER_MODEL_VS_2_0 1
#endif
#include "common_vs_fxc.metal"

// HLSL VS_INPUT:
//	float3 vPos						: POSITION;		v.position.xyz
//	float2 vBaseTexCoord			: TEXCOORD0;	v.texcoord[0].xy

struct VS_OUTPUT {
    float4 projPos [[position]];
    float4 coordTap0 [[user(TEXCOORD0)]];				// float2
    float4 coordTap1 [[user(TEXCOORD1)]];				// float2
    float4 coordTap2 [[user(TEXCOORD2)]];				// float2
    float4 coordTap3 [[user(TEXCOORD3)]];				// float2
};

// float2 vsTapOffs[4] : register ( SHADER_SPECIFIC_CONST_0 ): one register per element, use .xy.
#define vsTapOffs (c.vc + SHADER_SPECIFIC_CONST_0)

static VS_OUTPUT vertexMain(SourceVertex v, constant SourceConstants &c) {
	VS_OUTPUT o = {};

	o.projPos = float4( v.position.xyz, 1.0f );

	o.coordTap0.xy    = v.texcoord[0].xy + vsTapOffs[0].xy;
	o.coordTap1.xy    = v.texcoord[0].xy + vsTapOffs[1].xy;
	o.coordTap2.xy    = v.texcoord[0].xy + vsTapOffs[2].xy;
	o.coordTap3.xy    = v.texcoord[0].xy + vsTapOffs[3].xy;

	return o;
}
