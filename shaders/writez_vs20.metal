// Port of writez_vs20.fxc. Rules: PORTING.md.
// DYNAMIC: "COMPRESSED_VERTS"			"0..1"
// DYNAMIC: "DOWATERFOG"				"0..1"

// Valve's build passes /DSHADER_MODEL_VS_2_0=1 for a vs20 program; the loader does not (yet).
#ifndef SHADER_MODEL_VS_2_0
#define SHADER_MODEL_VS_2_0 1
#endif
#include "common_vs_fxc.metal"

// HLSL VS_INPUT: float4 vPos : POSITION  (v.position)

struct VS_OUTPUT {
    float4 projPos [[position]];	// vProjPos : POSITION
};


static VS_OUTPUT vertexMain(SourceVertex v, constant SourceConstants &c) {
    VS_OUTPUT o = {};

    o.projPos = mul4x4( v.position, cModelViewProj );

    return o;
}
