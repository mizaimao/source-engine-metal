// Port of screenspaceeffect_vs20.fxc. Rules: PORTING.md.
// STATIC: "X360APPCHOOSER" "0..1" [= 0]

// Valve's build passes /DSHADER_MODEL_VS_2_0=1 for a vs20 program; the loader does not (yet).
#ifndef SHADER_MODEL_VS_2_0
#define SHADER_MODEL_VS_2_0 1
#endif
#include "common_vs_fxc.metal"

// HLSL VS_INPUT:
//	float3 vPos						: POSITION;		v.position.xyz
//	float2 vBaseTexCoord			: TEXCOORD0;	v.texcoord[0].xy
//	#if X360APPCHOOSER
//		float4 vColor				: COLOR0;		v.color
//	#endif

struct VS_OUTPUT {
    float4 projPos [[position]];
    float4 baseTexCoord [[user(TEXCOORD0)]];			// float2
    float4 ZeroTexCoord [[user(TEXCOORD1)]];			// float2
    float4 bloomTexCoord [[user(TEXCOORD2)]];			// float2

#if X360APPCHOOSER
    float4 vColor [[user(TEXCOORD3)]];
#endif
};

#define Texel_Sizes (c.vc[SHADER_SPECIFIC_CONST_0])

static VS_OUTPUT vertexMain(SourceVertex v, constant SourceConstants &c) {
	VS_OUTPUT o = {};

	o.projPos = float4( v.position.xyz, 1.0f );
	o.baseTexCoord.xy = v.texcoord[0].xy;
	o.ZeroTexCoord.xy=float2(0,0);
	o.bloomTexCoord.x=v.texcoord[0].x+Texel_Sizes.z;
	o.bloomTexCoord.y=v.texcoord[0].y+Texel_Sizes.w;

	#if X360APPCHOOSER
		o.vColor.rgba = v.color.rgba;
		o.projPos.xyzw = mul4x4( float4( v.position.xyz, 1.0f ), cModelViewProj );
	#endif

	return o;
}
