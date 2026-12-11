// Port of shadowbuildtexture_ps2x.fxc for the ps20b label. Rules: PORTING.md.
// HLSL: materialsystem/stdshaders/shadowbuildtexture_ps2x.fxc.
// STATIC: "CONVERT_TO_SRGB" "0..1"	[ps20b][= g_pHardwareConfig->NeedsShaderSRGBConversion()] [PC]
// STATIC: "CONVERT_TO_SRGB" "0..0"	[= 0] [XBOX]

// shadowbuild_dx9.cpp (class ShadowBuild_DX9, material engine/shadowbuild) draws it with
// unlitgeneric_vs20 (VERTEXCOLOR 0), which writes every field read here.

// Valve's build passes /DSHADER_MODEL_PS_2_B=1 for a ps20b program; the loader does not (yet).
#ifndef SHADER_MODEL_PS_2_B
#define SHADER_MODEL_PS_2_B 1
#endif

#include "common_ps_fxc.metal"

// sampler BaseTextureSampler	: register( s0 );
// shadowbuild_dx9.cpp binds the $basetexture of $translucent_material there, or the full-bright
// lightmap texture when there is none.
struct PS_SAMPLERS
{
	SOURCE_SAMPLER_2D( BaseTextureSampler, 0 );
};

// HLSL float2 fields are the .xy of a float4 here (rule 6).
struct PS_INPUT
{
	float4 fragCoord [[position]];
	float4 vTexCoord0 [[user(TEXCOORD0)]];		// float2
	float4 vColor [[user(COLOR0)]];

	// _X360 only: vTexCoord1 (TEXCOORD1), vTexCoord2 (TEXCOORD2), vTexCoord3 (TEXCOORD3), fogFactorW
	// (COLOR1) and worldPos_projPosZ (TEXCOORD7), declared there only to match the vertex shader's
	// outputs, left out.
};

static float4 pixelMain( PS_INPUT i, PS_SAMPLERS s, constant SourceConstants &c )
{
	//relevant data is in the alpha channel, modulate vertex alpha by texture alpha
	float returnAlpha = tex2D( SAMPLER_2D( s, BaseTextureSampler ), i.vTexCoord0.xy ).a * i.vColor.a;

	return FinalOutput( float4( 1.0f, 1.0f, 1.0f, returnAlpha ), 0, PIXEL_FOG_TYPE_NONE, TONEMAP_SCALE_NONE, c );
}
