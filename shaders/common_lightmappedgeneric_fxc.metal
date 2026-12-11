// Port of Valve's common_lightmappedgeneric_fxc.h: the base texture, normal map and lightmap fetches
// of the LightmappedGeneric pixel programs. Rules: PORTING.md.
// HLSL: materialsystem/stdshaders/common_lightmappedgeneric_fxc.h.
//
// Like the HLSL header this includes nothing: the program includes common_ps_fxc.metal first, and
// the loader defines the program's combos (SEAMLESS) before any of it. HLSL's sampler parameters
// are Sampler2D here, and its out parameters are thread references.


#if defined( _X360 )

#error "_X360 only: the Xbox 360 GetBaseTextureAndNormal (seamless weights with [branch]) is not ported"

#else // PC

static inline void GetBaseTextureAndNormal( Sampler2D base, Sampler2D base2, Sampler2D bump, bool bBase2, bool bBump, float3 coords, float3 vWeights,
							 thread float4 &vResultBase, thread float4 &vResultBase2, thread float4 &vResultBump )
{
	vResultBase = float4( 0.0f );
	vResultBase2 = float4( 0.0f );
	vResultBump = float4( 0.0f );

	if ( !bBump )
	{
		vResultBump = float4(0, 0, 1, 1);
	}

#if SEAMLESS

	vResultBase  += vWeights.x * tex2D( base, coords.zy );
	if ( bBase2 )
	{
		vResultBase2 += vWeights.x * tex2D( base2, coords.zy );
	}
	if ( bBump )
	{
		vResultBump  += vWeights.x * tex2D( bump, coords.zy );
	}

	vResultBase  += vWeights.y * tex2D( base, coords.xz );
	if ( bBase2 )
	{
		vResultBase2 += vWeights.y * tex2D( base2, coords.xz );
	}
	if ( bBump )
	{
		vResultBump  += vWeights.y * tex2D( bump, coords.xz );
	}

	vResultBase  += vWeights.z * tex2D( base, coords.xy );
	if ( bBase2 )
	{
		vResultBase2 += vWeights.z * tex2D( base2, coords.xy );
	}
	if ( bBump )
	{
		vResultBump  += vWeights.z * tex2D( bump, coords.xy );
	}

#else  // not seamless

	vResultBase  = tex2D( base, coords.xy );
	if ( bBase2 )
	{
		vResultBase2 = tex2D( base2, coords.xy );
	}
	if ( bBump )
	{
		vResultBump  = tex2D( bump, coords.xy );
	}
#endif

}

#endif




static inline float3 LightMapSample( Sampler2D LightmapSampler, float2 vTexCoord )
{
#	if ( !defined( _X360 ) || !defined( USE_32BIT_LIGHTMAPS_ON_360 ) )
	{
		float3 sample = tex2D( LightmapSampler, vTexCoord ).xyz;	// HLSL: float4 truncated to float3

		return sample;
	}
#	else
#		error "_X360 only: the 32-bit lightmap path (tfetch2D, getWeights2D) is not ported"
#	endif
}


