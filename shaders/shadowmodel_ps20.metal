// Port of shadowmodel_ps20.fxc for the ps20 label. Rules: PORTING.md.
// HLSL: materialsystem/stdshaders/shadowmodel_ps20.fxc.
//
// The HLSL has no combos, includes no header, reads no SHADER_MODEL_* macro and declares no
// sampler; source_common.metal is included only for SourceConstants and lerp.
// shadowmodel_dx9.cpp (class ShadowModel_DX9) always picks this ps20 program, with
// shadowmodel_vs20. It binds $basetexture at s0, which this program never reads.
#include "source_common.metal"

// HLSL float3 and float fields are the .xyz and .x of a float4 here (rule 6).
struct PS_INPUT
{
	float4 fragCoord	[[position]];
	float4 T0			[[user(TEXCOORD0)]];	// float4; shadowmodel_vs20 writes only .xyz
	float4 T1			[[user(TEXCOORD1)]];	// float3
	float4 T2			[[user(TEXCOORD2)]];	// float3
	float4 T3			[[user(TEXCOORD3)]];	// float
	float4 vColor		[[user(COLOR0)]];		// float3
};
struct PS_SAMPLERS {
};

static float4 pixelMain( PS_INPUT i, PS_SAMPLERS s, constant SourceConstants &c )
{
	// Kill pixel against various fields computed in vertex shader
	if ( any( i.T1.xyz < 0 ) )		// HLSL: clip ( i.T1 );
		discard_fragment();
	if ( any( i.T2.xyz < 0 ) )		// HLSL: clip ( i.T2 );
		discard_fragment();
	if ( i.T3.x < 0 )				// HLSL: clip ( i.T3 ); // Backface cull
		discard_fragment();

	// i.T0.a is uninitialized by the vs, but this is how the original asm shader was written????
	// (shadowmodel_vs20.metal zeroes it; see there.)
	return float4( lerp( float3(1,1,1), i.vColor.xyz, i.T0.a ), 1 );
}
