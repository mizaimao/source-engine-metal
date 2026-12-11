// Port of flashlight_ps2x.fxc for the ps20b label. Rules: PORTING.md.
// HLSL: materialsystem/stdshaders/flashlight_ps2x.fxc.
// The pixel program of the flashlight pass on map surfaces (DrawFlashlight_dx90 in
// BaseVSShader.cpp), paired with lightmappedgeneric_flashlight_vs20.

// STATIC: "NORMALMAP"					"0..2"
// STATIC: "NORMALMAP2"					"0..1"
// STATIC: "WORLDVERTEXTRANSITION"		"0..1"
// STATIC: "SEAMLESS"               	"0..1"
// STATIC: "DETAILTEXTURE"             	"0..1"
// STATIC: "DETAIL_BLEND_MODE"			"0..1"
// STATIC: "FLASHLIGHTDEPTHFILTERMODE"	"0..2"	[ps20b] [PC]
// STATIC: "FLASHLIGHTDEPTHFILTERMODE"	"0..0"	[ps20b] [XBOX]

// DYNAMIC: "PIXELFOGTYPE"				"0..1"
// DYNAMIC: "FLASHLIGHTSHADOWS"			"0..1"	[ps20b]

// SKIP: !$WORLDVERTEXTRANSITION && $NORMALMAP2
// SKIP: !$NORMALMAP && $NORMALMAP2
// SKIP: !$DETAILTEXTURE && ( $DETAIL_BLEND_MODE != 0 )

// Valve's build passes /DSHADER_MODEL_PS_2_B=1 for a ps20b program; the loader does not (yet).
#ifndef SHADER_MODEL_PS_2_B
#define SHADER_MODEL_PS_2_B 1
#endif

// HLSL: #include "shader_constant_register_map.h", which includes common_vertexlitgeneric_dx9.h;
// its PSREG_* names are in common_ps_fxc.metal.
#include "common_vertexlitgeneric_dx9.metal"
#include "common_flashlight_fxc.metal"
#include "common_lightmappedgeneric_fxc.metal"

#define g_vShadowTweaks				(c.pc[PSREG_ENVMAP_TINT__SHADOW_TWEAKS])
#define g_FogParams					(c.pc[PSREG_FOG_PARAMS])
#define g_EyePos					(c.pc[PSREG_EYEPOS_SPEC_EXPONENT])
#define g_FlashlightAttenuation		(c.pc[PSREG_FLASHLIGHT_ATTENUATION])
#define g_DetailConstants			(c.pc[0])

// The HLSL's samplers, under the same #if conditions; pixelMain copies them into locals of the
// same names. What DrawFlashlight_dx90 (BaseVSShader.cpp) binds: s0 the flashlight's texture, s1
// the base texture, s2 the normalizing cube map (TEXTURE_NORMALIZATION_CUBEMAP), s3 the bump map
// with NORMALMAP and otherwise the same normalizing cube map, s4 $basetexture2, s6 $bumpmap2, s8
// the detail texture, and with shadows s5 the noise texture (TEXTURE_SHADOW_NOISE_2D) and s7 the
// shadow depth map (SOURCE_SAMPLER_SHADOW, common_flashlight_fxc.metal).
struct PS_SAMPLERS
{
	SOURCE_SAMPLER_2D( SpotSampler, 0 );
	SOURCE_SAMPLER_2D( BaseTextureSampler, 1 );
	SOURCE_SAMPLER_CUBE( NormalizingCubemapSampler, 2 );

	// use a normalizing cube map here if we aren't normal mapping
#if NORMALMAP
	SOURCE_SAMPLER_2D( BumpMapSampler, 3 );
#else
	SOURCE_SAMPLER_CUBE( BumpMapSampler, 3 );		// not sampled (see pixelMain)
#endif
	SOURCE_SAMPLER_2D( BaseTextureSampler2, 4 );

#ifdef WORLDVERTEXTRANSITION
	SOURCE_SAMPLER_2D( NormalMap2Sampler, 6 );
#endif

#if DETAILTEXTURE
	SOURCE_SAMPLER_2D( DetailSampler, 8 );
#endif

#if FLASHLIGHTSHADOWS && ( defined( SHADER_MODEL_PS_2_B ) || defined( SHADER_MODEL_PS_3_0 ) )
	SOURCE_SAMPLER_2D( RandomRotationSampler, 5 );	//  Random rotation sampler
	SOURCE_SAMPLER_SHADOW( FlashlightDepthSampler, 7 );
#endif
};

// HLSL float2 and float3 fields are the .xy and .xyz of a float4 here (rule 6).
struct PS_INPUT
{
	float4 fragCoord						[[position]];
	float4 spotTexCoord						[[user(TEXCOORD0)]];
#if SEAMLESS
	float4 SeamlessTexCoord					[[user(TEXCOORD1)]];	// float3
#else
	float4 baseTexCoord						[[user(TEXCOORD1)]];	// float2
#endif
#if NORMALMAP
	float4 tangentPosToLightVector			[[user(TEXCOORD2)]];	// float3
	float4 normalMapTexCoord				[[user(TEXCOORD3)]];	// float2
#else
	float4 worldPosToLightVector			[[user(TEXCOORD2)]];	// float3
	float4 normal							[[user(TEXCOORD3)]];	// float3
#endif

	float4 detailCoords						[[user(TEXCOORD4)]];	// float2
	float4 worldPos_worldTransition			[[user(TEXCOORD5)]];
	float4 projPos							[[user(TEXCOORD6)]];	// float3
	float4 fogFactorW						[[user(TEXCOORD7)]];
};



static inline float4 SampleNormal( Sampler2D s, PS_INPUT i )
{
#if SEAMLESS
	float4 szy=tex2D( s, i.SeamlessTexCoord.zy );
	float4 sxz=tex2D( s, i.SeamlessTexCoord.xz );
	float4 syx=tex2D( s, i.SeamlessTexCoord.xy );
	return i.fogFactorW.r*szy + i.fogFactorW.g*sxz + i.fogFactorW.b*syx;
#else
#if NORMALMAP
	return tex2D( s, i.normalMapTexCoord.xy);
#else
	return float4(0,0,1,1);
#endif
#endif

}

static float4 pixelMain( PS_INPUT i, PS_SAMPLERS s, constant SourceConstants &c )
{
	Sampler2D SpotSampler = SAMPLER_2D( s, SpotSampler );
	Sampler2D BaseTextureSampler = SAMPLER_2D( s, BaseTextureSampler );
	SamplerCube NormalizingCubemapSampler = SAMPLER_CUBE( s, NormalizingCubemapSampler );
#if NORMALMAP
	Sampler2D BumpMapSampler = SAMPLER_2D( s, BumpMapSampler );
#else
	// Not in the HLSL: without NORMALMAP the game binds a cube map at s3 and GetBaseTextureAndNormal
	// does not sample its bump sampler (bBump is false), but it takes a Sampler2D; the base texture
	// stands in.
	Sampler2D BumpMapSampler = BaseTextureSampler;
#endif
	Sampler2D BaseTextureSampler2 = SAMPLER_2D( s, BaseTextureSampler2 );
#ifdef WORLDVERTEXTRANSITION
	Sampler2D NormalMap2Sampler = SAMPLER_2D( s, NormalMap2Sampler );
#endif
#if DETAILTEXTURE
	Sampler2D DetailSampler = SAMPLER_2D( s, DetailSampler );
#endif
#if FLASHLIGHTSHADOWS && ( defined( SHADER_MODEL_PS_2_B ) || defined( SHADER_MODEL_PS_3_0 ) )
	Sampler2D RandomRotationSampler = SAMPLER_2D( s, RandomRotationSampler );
	SamplerShadow FlashlightDepthSampler = SAMPLER_SHADOW( s, FlashlightDepthSampler );
#endif

	bool bBase2 = WORLDVERTEXTRANSITION ? true : false;
	bool bBump  = (NORMALMAP != 0) ? true : false;

	// Do spot stuff early since we can bail out
	float3 spotColor = float3(0,0,0);
	float3 vProjCoords = i.spotTexCoord.xyz / i.spotTexCoord.w;

#if ( defined( _X360 ) )
#error "_X360 only: the early out outside the flashlight frustum (clip, [branch]) is not ported"
#else
	// HLSL: tex2D with the float3 vProjCoords (its .xy), and the float4 result truncated to .xyz.
	spotColor = tex2D( SpotSampler, vProjCoords.xy ).xyz;
#endif

	float4 baseColor = float4( 0.0f );
	float4 baseColor2 = float4( 0.0f );
	float4 vNormal = float4(0, 0, 1, 1);
	float3 baseTexCoords = float3(0,0,0);

#if SEAMLESS
	baseTexCoords = i.SeamlessTexCoord.xyz;
#else
	baseTexCoords.xy = i.baseTexCoord.xy;
#endif

	GetBaseTextureAndNormal( BaseTextureSampler, BaseTextureSampler2, BumpMapSampler, bBase2, bBump, baseTexCoords, i.fogFactorW.xyz, baseColor, baseColor2, vNormal );

#if WORLDVERTEXTRANSITION
	float lerpAlpha = 1-i.worldPos_worldTransition.a;
#endif

#if ( NORMALMAP == 0 )
	vNormal.xyz = normalize( i.normal.xyz );
#endif

#if ( NORMALMAP == 1 )
	vNormal.xyz = vNormal.xyz * 2.0f - 1.0f;		// signed

#	if NORMALMAP2
	// HLSL: a float4 assigned to a float3, truncated to its .xyz.
	float3 normal2 = ( SampleNormal( NormalMap2Sampler, i ) * 2.0f - 1.0f ).xyz;
	vNormal.xyz = lerp( normal2, vNormal.xyz, lerpAlpha );
#	endif
#endif

// ssbump
#if ( NORMALMAP == 2 )

#	if NORMALMAP2
	float3 normal2 = SampleNormal( NormalMap2Sampler, i ).xyz;	// HLSL: float4 truncated to float3
	vNormal.xyz = lerp( normal2, vNormal.xyz, lerpAlpha );
#	endif
#else
	// Normalize normal after all of the lerps above (including the tri/bilinear texel fetches)
	vNormal.xyz = normalize( vNormal.xyz );
#endif

	spotColor.rgb *= cFlashlightColor.rgb;

	// Compute per-pixel distance attenuation
	float3 delta = g_EyePos.xyz - i.worldPos_worldTransition.xyz;
	float distSquared = dot( delta, delta );
	float dist = sqrt( distSquared );
	float farZ = g_FlashlightAttenuation.w;
	float endFalloffFactor = RemapValClamped( dist, farZ, 0.6f * farZ, 0.0f, 1.0f );
	float flAtten = saturate(endFalloffFactor * dot( g_FlashlightAttenuation.xyz, float3( 1.0f, 1.0f/dist, 1.0f/distSquared ) ) );

#if FLASHLIGHTSHADOWS && ( defined( SHADER_MODEL_PS_2_B ) || defined( SHADER_MODEL_PS_3_0 ) )
	float flShadow = DoFlashlightShadow( FlashlightDepthSampler, RandomRotationSampler, vProjCoords, i.projPos.xy / i.projPos.z, FLASHLIGHTDEPTHFILTERMODE, g_vShadowTweaks, false, c );
	float flAttenuated = lerp( flShadow, 1.0f, g_vShadowTweaks.y );	// Blend between fully attenuated and not attenuated
	flShadow = saturate(lerp( flAttenuated, flShadow, flAtten ));	// Blend between shadow and above, according to light attenuation
	spotColor *= flShadow;
#endif

#if WORLDVERTEXTRANSITION
	baseColor.xyz = lerp( baseColor2.xyz, baseColor.xyz, lerpAlpha );
#endif

#if DETAILTEXTURE
	float4 detailColor = float4( g_DetailConstants.xyz, 1.0f ) * tex2D( DetailSampler, i.detailCoords.xy );
	float4 vBase = TextureCombine( float4(baseColor.xyz, 1.0f), detailColor, DETAIL_BLEND_MODE, g_DetailConstants.w );
	baseColor.xyz = vBase.xyz;
#endif

#if NORMALMAP == 0
	// HLSL: a float4 assigned to a float3, truncated to its .xyz.
	float3 worldPosToLightVector = ( texCUBE( NormalizingCubemapSampler, i.worldPosToLightVector.xyz ) * 2.0f - 1.0f ).xyz;
	float nDotL = dot( worldPosToLightVector, vNormal.xyz );
#endif

#if NORMALMAP == 1
	// flashlightfixme: wrap this!
	// HLSL: a float4 assigned to a float3, truncated to its .xyz.
	float3 tangentPosToLightVector = ( texCUBE( NormalizingCubemapSampler, i.tangentPosToLightVector.xyz ) * 2.0f - 1.0f ).xyz;
	float nDotL = dot( tangentPosToLightVector, vNormal.xyz );
#endif

#if NORMALMAP == 2
	float3 tangentPosToLightVector = normalize( i.tangentPosToLightVector.xyz );

	float nDotL = 
		vNormal.x*dot( tangentPosToLightVector, bumpBasis[0]) +
		vNormal.y*dot( tangentPosToLightVector, bumpBasis[1]) +
		vNormal.z*dot( tangentPosToLightVector, bumpBasis[2]);
#endif

	float3 outColor;
	outColor = spotColor * baseColor.xyz * saturate( nDotL );
	outColor *= flAtten;

	float fogFactor = CalcPixelFogFactor( PIXELFOGTYPE, g_FogParams, g_EyePos.z, i.worldPos_worldTransition.z, i.projPos.z );
	return FinalOutput( float4(outColor, baseColor.a) , fogFactor, PIXELFOGTYPE, TONEMAP_SCALE_LINEAR, c );

	// _X360 only: the closing braces of the early-out blocks above ("so we can jump over all of the
	// above") left out with them.
}
