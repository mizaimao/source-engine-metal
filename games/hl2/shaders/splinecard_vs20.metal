// Port of splinecard_vsxx.fxc for the vs20 label. Rules: PORTING.md.
// HLSL: materialsystem/stdshaders/splinecard_vsxx.fxc. No STATIC or DYNAMIC lines.
// The vertex program of SpriteCard with $splinetype (spritecard.cpp), paired with spritecard_ps20b: a beam
// along a Catmull-Rom curve, for example the vortigaunts' zap (particle/bendibeam_cheap).

// Valve's build passes /DSHADER_MODEL_VS_2_0=1 for a vs20 program; kept as the other files have it.
#ifndef SHADER_MODEL_VS_2_0
#define SHADER_MODEL_VS_2_0 1
#endif
#include "common_vs_fxc.metal"

// HLSL: cModelView (SHADER_SPECIFIC_CONST_0) and cProj (SHADER_SPECIFIC_CONST_3) are declared and not used.

// derivative of catmull rom spline courtesy of calc
// HLSL: DCatmullRomSpline, the float4 version, is not called and left out.
static float3 DCatmullRomSpline3( float3 a, float3 b, float3 c, float3 d, float t )
{
	return 0.5f *( c - a + t * ( 2 * a - 5 * b + 4 * c - d + t * (3 * b - a - 3 * c + d ) )
				 + t * ( 2 * a - 5 * b + 4 * c - d + 2 * ( t * ( 3 * b - a - 3 * c + d ) ) ) );
}


static float4 CatmullRomSpline( float4 a, float4 b, float4 c, float4 d, float t )
{
	return b + 0.5f * t * ( c - a + t * ( 2 * a - 5 * b + 4 * c - d + t * ( -a + 3 * b -3 * c + d ) ) );
}

// The HLSL's VS_INPUT, filled from SourceVertex at the top of vertexMain.
struct VS_INPUT
{
	// This is all of the stuff that we ever use.
	float4 vTint;				// COLOR
	float4 vParms;				// POSITION		// T V side_id
	float4 vSplinePt0;			// TEXCOORD0	// x y z rad
	float4 vSplinePt1;			// TEXCOORD1	// x y z rad
	float4 vSplinePt2;			// TEXCOORD2	// x y z rad
	float4 vSplinePt3;			// TEXCOORD3	// x y z rad
};

// HLSL float2 fields are the .xy of a float4 here (rule 6).
struct VS_OUTPUT
{
	float4 projPos			[[position]];

	float4 texCoord0		[[user(TEXCOORD0)]];	// float2
	float4 texCoord1		[[user(TEXCOORD1)]];	// float2
	float4 argbcolor		[[user(COLOR0)]];		// HLSL semantic COLOR
	float4 blendfactor0		[[user(TEXCOORD2)]];
	float4 vScreenPos		[[user(TEXCOORD7)]];

	// Not in the HLSL. spritecard_ps20b reads these with ADDBASETEXTURE2 (3), EXTRACTGREENALPHA (4) and
	// DUALSEQUENCE (5, 6), whatever the vertex program. Valve's leaves them undefined there; Metal doesn't
	// link a pair with an input that nothing writes, so they are 0.
	float4 unwritten3		[[user(TEXCOORD3)]];
	float4 unwritten4		[[user(TEXCOORD4)]];
	float4 unwritten5		[[user(TEXCOORD5)]];
	float4 unwritten6		[[user(TEXCOORD6)]];
};

static VS_OUTPUT vertexMain( SourceVertex sourceVertex, constant SourceConstants &c )
{
	VS_INPUT v;
	v.vTint				= sourceVertex.color;
	v.vParms			= sourceVertex.position;
	v.vSplinePt0		= sourceVertex.texcoord[0];
	v.vSplinePt1		= sourceVertex.texcoord[1];
	v.vSplinePt2		= sourceVertex.texcoord[2];
	v.vSplinePt3		= sourceVertex.texcoord[3];

	VS_OUTPUT o = {};

	float4 posrad =
		CatmullRomSpline( v.vSplinePt0, v.vSplinePt1, v.vSplinePt2, v.vSplinePt3, v.vParms.x );
	float3 v2p = ( posrad.xyz - cEyePos );
	// HLSL passes the float4 points to float3 parameters, which takes their .xyz.
	float3 tangent=DCatmullRomSpline3( v.vSplinePt0.xyz, v.vSplinePt1.xyz, v.vSplinePt2.xyz, v.vSplinePt3.xyz, v.vParms.x );
	float3 ofs = normalize( cross(v2p, normalize( tangent) ) );
	posrad.xyz += ofs * ( posrad.w * ( v.vParms.z - .5f ) );
	o.projPos  = mul4x4( float4(posrad.xyz, 1.0f), cViewProj );
	o.texCoord0.xy = o.texCoord1.xy = float2( (1-v.vParms.z), v.vParms.y);
	o.argbcolor = v.vTint;
	o.blendfactor0 = float4(0,0,0,0);
	o.vScreenPos = float4(0,0,0,0);

	// COLOR0 reaches the pixel shader through OpenGL's clamped vertex colors (PORTING.md rule 7).
	o.argbcolor = saturate( o.argbcolor );

	return o;
}
