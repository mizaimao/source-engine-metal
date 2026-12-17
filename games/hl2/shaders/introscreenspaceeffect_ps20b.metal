// Port of introscreenspaceeffect_ps2x.fxc for the ps20b label. Rules: PORTING.md.
// HLSL: materialsystem/stdshaders/introscreenspaceeffect_ps2x.fxc.
// DYNAMIC: "MODE"				"0..9"

// STATIC: "CONVERT_TO_SRGB"	"0..1"	[ps20b][= g_pHardwareConfig->NeedsShaderSRGBConversion()] [PC]
// STATIC: "CONVERT_TO_SRGB"	"0..0"	[= 0] [XBOX]
// STATIC: "LINEAR_TO_SRGB"		"0..1"	[ps20b]

// Valve's build passes /DSHADER_MODEL_PS_2_B=1 for a ps20b program; the loader does not (yet).
#ifndef SHADER_MODEL_PS_2_B
#define SHADER_MODEL_PS_2_B 1
#endif

#define HDRTYPE HDR_TYPE_NONE
#include "common_ps_fxc.metal"

#define g_Alpha				(c.pc[0].x)		// const float

// sampler BaseTextureSampler	: register( s0 );
// sampler BaseTextureSampler2	: register( s1 );
struct PS_SAMPLERS
{
	SOURCE_SAMPLER_2D( BaseTextureSampler, 0 );
	SOURCE_SAMPLER_2D( BaseTextureSampler2, 1 );
};

struct PS_INPUT
{
	float4 fragCoord [[position]];
	float4 baseTexCoord [[user(TEXCOORD0)]];		// float2
};

static inline float3 RGBtoHSV( float3 rgb )
{
	float3 hsv;
	float fmin, fmax, delta;
	fmin = min( min( rgb.r, rgb.g ), rgb.b );
	fmax = max( max( rgb.r, rgb.g) , rgb.b );
	hsv.b = fmax;				// v
	delta = fmax - fmin;
	if( delta != 0 )
	{
		hsv.g = delta / fmax;		// s
		if( rgb.r == fmax )
			hsv.r = ( rgb.g - rgb.b ) / delta;		// between yellow & magenta
		else if( rgb.g == fmax )
			hsv.r = 2 + ( rgb.b - rgb.r ) / delta;	// between cyan & yellow
		else
			hsv.r = 4 + ( rgb.r - rgb.g ) / delta;	// between magenta & cyan
		hsv.r *= 60;				// degrees
		if( hsv.r < 0 )
			hsv.r += 360;
	}
	else
	{
		// r = g = b = 0		// s = 0, v is undefined
		hsv.g = 0;
		hsv.r = -1;
	}
	return hsv;
}

static inline float3 HSVtoRGB( float3 hsv )
{
	int i;
	float3 rgb;
	float h = hsv.r;
	float s = hsv.g;
	float v = hsv.b;
	float f, p, q, t;
	if( s == 0 )
	{
		// achromatic (grey)
		rgb.rgb = float3( v );
	}
	else
	{
		h /= 60;			// sector 0 to 5
		i = int( floor( h ) );
		f = h - i;			// factorial part of h
		p = v * ( 1 - s );
		q = v * ( 1 - s * f );
		t = v * ( 1 - s * ( 1 - f ) );
		if( h < 1)
		{
			rgb.r = v;
			rgb.g = t;
			rgb.b = p;
		}
		else if( h >= 1 && h < 2 )
		{
			rgb.r = q;
			rgb.g = v;
			rgb.b = p;
		}
		else if( h >= 2 && h < 3 )
		{
			rgb.r = p;
			rgb.g = v;
			rgb.b = t;
		}
		else if( h >= 3 && h < 4 )
		{
			rgb.r = p;
			rgb.g = q;
			rgb.b = v;
		}
		else if( h >= 4 && h < 5 )
		{
			rgb.r = t;
			rgb.g = p;
			rgb.b = v;
		}
		else // if ( h >= 5 )
		{
			rgb.r = v;
			rgb.g = p;
			rgb.b = q;
		}
	}
	return rgb;
}

// We have to run through this input converter on OpenGL if the
// rest of the shader code is expecting sRGB values
static inline float3 SampleTexture( Sampler2D texSampler, float2 tc )
{
	float3 c = tex2D( texSampler, tc ).xyz;

	#if ( LINEAR_TO_SRGB )
	{
		c = LinearToGamma( c );
	}
	#endif

	return c;
}

// We have to run through this output converter on OpenGL if we
// expect to be writing out sRGB values (since sRGB will be forced on)
static inline float3 OutputColor( float3 result )
{
	#if ( LINEAR_TO_SRGB )
	{
		return GammaToLinear( result );
	}
	#endif

	return result;
}


static float4 pixelMain( PS_INPUT i, PS_SAMPLERS s, constant SourceConstants &c )
{
	// The HLSL's global samplers (see PS_SAMPLERS).
	Sampler2D BaseTextureSampler = SAMPLER_2D( s, BaseTextureSampler );
	Sampler2D BaseTextureSampler2 = SAMPLER_2D( s, BaseTextureSampler2 );

	float3 result;
#if MODE == 0
	// negative greyscale of scene * gman
	float3 scene = SampleTexture( BaseTextureSampler, i.baseTexCoord.xy );
	float3 gman = SampleTexture( BaseTextureSampler2, i.baseTexCoord.xy );

	float scale = 1.0f / 3.0f;
	scene.xyz = float3( dot( float3( scale, scale, scale), scene.xyz ) );
	scene = float3( 1, 1, 1 ) - scene;

	return FinalOutput( float4( OutputColor( scene * gman ), g_Alpha ), 0, PIXEL_FOG_TYPE_NONE, TONEMAP_SCALE_NONE, c );
#endif

#if MODE == 1
	float3 scene = SampleTexture( BaseTextureSampler, i.baseTexCoord.xy );
	float3 gman = SampleTexture( BaseTextureSampler2, i.baseTexCoord.xy );
	float scale = 1.0f / 3.0f;
	scene.xyz = float3( dot( float3( scale, scale, scale ), scene.xyz ) );

	float gmanLum = dot( float3( scale, scale, scale ), gman );
	if( gmanLum < 0.3 )
	{
		result = OutputColor( float3( 1, 1, 1 ) - gman );
		return FinalOutput( float4( result, g_Alpha ), 0, PIXEL_FOG_TYPE_NONE, TONEMAP_SCALE_NONE, c );
	}
	else
	{
		result = OutputColor( ( float3( 1, 1, 1 ) - gman ) * scene );
		return FinalOutput( float4( result, g_Alpha ), 0, PIXEL_FOG_TYPE_NONE, TONEMAP_SCALE_NONE, c );
	}
#endif

#if MODE == 2
	float3 scene = SampleTexture( BaseTextureSampler, i.baseTexCoord.xy );
	float3 gman = SampleTexture( BaseTextureSampler2, i.baseTexCoord.xy );

	float startRamp = .2;
	float endRamp = .5;

	float scale = 1.0f / 3.0f;
	float gmanLum = dot( float3( scale, scale, scale ), gman );
	float sceneLum = dot( float3( scale, scale, scale ), scene );

	float blend = ( gmanLum - startRamp ) * ( 1.0f / ( endRamp - startRamp ) );
	blend = saturate( blend );

//	return gmanLum * ( 1.0f - blend ) + scene * blend;

	result = OutputColor( min( float3( gmanLum ), scene ) );
	return FinalOutput( float4( result, g_Alpha ), 0, PIXEL_FOG_TYPE_NONE, TONEMAP_SCALE_NONE, c );
#endif

#if MODE == 3
	float3 scene = SampleTexture( BaseTextureSampler, i.baseTexCoord.xy );
	float3 gman = SampleTexture( BaseTextureSampler2, i.baseTexCoord.xy );
	float scale = 1.0f / 3.0f;
	float gmanLum = dot( float3( scale, scale, scale ), gman );
	float sceneLum = dot( float3( scale, scale, scale ), scene );

	// The HLSL names these a, b, c and d; "c" is the constants here.
	float rampA = 0.0f;
	float rampB = 0.4f;
	float rampC = 0.7f;
	float rampD = 1.0f;

	float blend;
	if( gmanLum < rampB )
	{
		blend = ( gmanLum - rampA ) / ( rampB - rampA );
	}
	else if( gmanLum > rampC )
	{
		blend = 1.0f - ( ( gmanLum - rampC) / ( rampD - rampC ) );
	}
	else
	{
		blend = 1.0f;
	}

	blend = saturate( blend );

	result = OutputColor( float3( gmanLum ) * ( float3( 1, 1, 1 ) - float3( blend ) ) + scene * float3( blend ) );
	return FinalOutput( float4( result, g_Alpha ), 0, PIXEL_FOG_TYPE_NONE, TONEMAP_SCALE_NONE, c );
#endif

#if MODE == 4
	float3 scene = SampleTexture( BaseTextureSampler, i.baseTexCoord.xy );
	float3 gman = SampleTexture( BaseTextureSampler2, i.baseTexCoord.xy );
	float scale = 1.0f / 3.0f;
	float gmanLum = dot( float3( scale, scale, scale ), gman );
	float sceneLum = dot( float3( scale, scale, scale ), scene );

	// The HLSL names these a, b, c and d; "c" is the constants here.
	float rampA = 0.0f;
	float rampB = 0.4f;
	float rampC = 0.7f;
	float rampD = 1.0f;

	float blend;
	if( gmanLum < rampB )
	{
		blend = ( gmanLum - rampA ) / ( rampB - rampA );
	}
	else if( gmanLum > rampC )
	{
		blend = 1.0f - ( ( gmanLum - rampC) / ( rampD - rampC ) );
	}
	else
	{
		blend = 1.0f;
	}

	blend = saturate( blend );

	result = OutputColor( gman * ( float3( 1, 1, 1 ) - float3( blend ) ) + scene * float3( blend ) );
	return FinalOutput( float4( result, g_Alpha ), 0, PIXEL_FOG_TYPE_NONE, TONEMAP_SCALE_NONE, c );
#endif

#if MODE == 5
	float3 scene = SampleTexture( BaseTextureSampler, i.baseTexCoord.xy );
	float3 gman = SampleTexture( BaseTextureSampler2, i.baseTexCoord.xy );
	float scale = 1.0f / 3.0f;
//	float sceneLum = dot( float3( scale, scale, scale ), scene );
	float sceneLum = scene.r;

	if( sceneLum > 0.0f )
	{
		return FinalOutput( float4( OutputColor( scene ), g_Alpha ), 0, PIXEL_FOG_TYPE_NONE, TONEMAP_SCALE_NONE, c );
	}
	else
	{
		float3 hsv = RGBtoHSV( gman );

//		float blend = saturate( hsv.b - .5 );
		float blend = hsv.b - .5;

		hsv.b *= 1.0f + blend;
		hsv.g *= 1.0f - blend;
		return FinalOutput( float4( OutputColor( HSVtoRGB( hsv ) ), g_Alpha ), 0, PIXEL_FOG_TYPE_NONE, TONEMAP_SCALE_NONE, c );
	}
#endif

#if MODE == 6
	float3 scene = SampleTexture( BaseTextureSampler, i.baseTexCoord.xy );
	float3 gman = SampleTexture( BaseTextureSampler2, i.baseTexCoord.xy );
	return FinalOutput( float4( OutputColor( scene + gman ), g_Alpha ), 0, PIXEL_FOG_TYPE_NONE, TONEMAP_SCALE_NONE, c );
#endif

#if MODE == 7
	float3 scene = SampleTexture( BaseTextureSampler, i.baseTexCoord.xy );
	return FinalOutput( float4( OutputColor( scene ), g_Alpha ), 0, PIXEL_FOG_TYPE_NONE, TONEMAP_SCALE_NONE, c );
#endif

#if MODE == 8
	float3 gman = SampleTexture( BaseTextureSampler2, i.baseTexCoord.xy );
	return FinalOutput( float4( OutputColor( gman ), g_Alpha ), 0, PIXEL_FOG_TYPE_NONE, TONEMAP_SCALE_NONE, c );
#endif

#if MODE == 9
	// Fetch textures
	float3 cLayer1 = SampleTexture( BaseTextureSampler, i.baseTexCoord.xy );
	float3 cLayer2 = SampleTexture( BaseTextureSampler2, i.baseTexCoord.xy );

	// (The HLSL keeps an older gamma-space overlay here, commented out.)

	float flLayer1Brightness = saturate( dot( cLayer1.rgb, float3( 0.333f, 0.334f, 0.333f ) ) );
	float flLayer2Brightness = saturate( dot( cLayer2.rgb, float3( 0.333f, 0.334f, 0.333f ) ) );

	// Modify layer 1 to be more contrasty
	cLayer1.rgb = saturate( cLayer1.rgb * cLayer1.rgb * 2.0f );
	float3 cLinearOverlayResult = cLayer1.rgb + cLayer2.rgb * saturate( 1.0f - flLayer1Brightness * 2.0f );

	// Tonemap, fog, etc.
	return FinalOutput( float4( OutputColor( cLinearOverlayResult.rgb ), g_Alpha ), 0, PIXEL_FOG_TYPE_NONE, TONEMAP_SCALE_NONE, c );
#endif
}
