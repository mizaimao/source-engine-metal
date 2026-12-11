// DYNAMIC: "FOGTYPE" "0..1"

// Port of particlesphere_vs20.fxc. Rules: PORTING.md.
// HLSL: materialsystem/stdshaders/particlesphere_vs20.fxc.

// Valve's build passes /DSHADER_MODEL_VS_2_0=1 for a vs20 program; the loader does not (yet).
#ifndef SHADER_MODEL_VS_2_0
#define SHADER_MODEL_VS_2_0 1
#endif
#include "common_vs_fxc.metal"

constant int g_FogType = FOGTYPE;	// read only by the FOG output, which is left out (rule 6)
#define cCustomConstants			(c.vc + SHADER_SPECIFIC_CONST_0)	// float4 [6]


#define g_vLightPosition			(c.vc[SHADER_SPECIFIC_CONST_0])
#define g_vLightColor				(c.vc[SHADER_SPECIFIC_CONST_1])		// range 0-1
#define g_flLightIntensity			(c.vc[SHADER_SPECIFIC_CONST_2].x)	// HLSL: const float; scales g_vLightColor


// The HLSL's VS_INPUT, filled from SourceVertex at the top of vertexMain.
struct VS_INPUT
{
	// If this is float4, and the input is float3, the w component default to one.
	float4 vPos;				// POSITION
	float2 vBumpTexCoord;		// TEXCOORD0
	float4 vAmbientColor;		// COLOR0
};

// HLSL float2 and float3 fields are the .xy and .xyz of a float4 here (rule 6). The FOG output is
// left out (rule 6).
struct VS_OUTPUT
{
	float4 projPos [[position]];
	float4 vBumpTexCoord [[user(TEXCOORD0)]];			// float2
	float4 vTangentSpaceLightDir [[user(TEXCOORD1)]];	// float3
	float4 vAmbientColor [[user(TEXCOORD2)]];			// float3

	// _X360 only: vScreenPos_ReverseZ (TEXCOORD3) left out.
	float4 vScreenPos [[user(TEXCOORD3)]];


	float4 vDirLightScale [[user(COLOR0)]];

	float4 worldPos_projPosZ [[user(TEXCOORD7)]];		// Necessary for pixel fog
};

static VS_OUTPUT vertexMain( SourceVertex sourceVertex, constant SourceConstants &c )
{
	const VS_INPUT v = { sourceVertex.position, sourceVertex.texcoord[0].xy, sourceVertex.color };

	// HLSL: "VS_OUTPUT o;", not zeroed, but every field is written below.
	VS_OUTPUT o = {};

	// Transform the input position.
	float4 projPos = mul4x4( v.vPos, cModelViewProj );
	o.projPos = projPos;
	projPos.z = dot( v.vPos, cModelViewProjZ );

	// _X360 only: o.vScreenPos_ReverseZ left out.
	o.vScreenPos.x = projPos.x;
	o.vScreenPos.y = -projPos.y; // invert Y
	o.vScreenPos.xy = (o.vScreenPos.xy + projPos.w) * 0.5f;
	o.vScreenPos.z = projPos.z;
	o.vScreenPos.w = projPos.w;

	o.worldPos_projPosZ = float4( v.vPos.xyz, projPos.z );

	// Setup fog.
	// o.fog = CalcFog( mul( v.vPos, cModel[0] ), projPos, g_FogType ): FOG left out (rule 6).

	// Copy texcoords over.
	o.vBumpTexCoord.xy = v.vBumpTexCoord;

	// Copy the vertex color over.
	o.vAmbientColor.xyz = v.vAmbientColor.xyz;	// HLSL: float4 assigned to a float3 (truncated)

	// ------------------------------------------------------------------------------
	//  Generate a tangent space and rotate L.
	//  This can be thought of as rotating the normal map to face the viewer.
	//
	//  This is useful when a particle is way off to the side of the screen.
	//  You should be looking at the half-sphere with a normal pointing from the
	//  particle to the viewer. Instead, you're looking at the half-sphere with
	//  a normal along Z. This tangent space builder code fixes the problem.
	//
	//  Note that since the model and view matrices are identity, the coordinate
	//  system has X=right, Y=up, and Z=behind you  (negative Z goes into the screen).
	// ------------------------------------------------------------------------------

	// This basis wants Z positive going into the screen so flip it here.
	float4 vForward = normalize( float4( v.vPos.x, v.vPos.y, -v.vPos.z, 1 ) );

	// This is the same as CrossProduct( vForward, Vector( 1, 0, 0 ) )
	float4 vUp = normalize( float4( 0, vForward.z, -vForward.y, vForward.w ) );

	// vRight = CrossProduct( vUp, vForward )
	float4 vRight =  vUp.yzxw * vForward.zxyw;
	vRight       += -vUp.zxyw * vForward.yzxw;


	// Put the light in tangent space.
	float4 vToLight = g_vLightPosition - v.vPos;
	float4 vTangentSpaceLight = vRight*vToLight.x + vUp*vToLight.y + vForward*vToLight.z;

	// Output texcoord 1 holds the normalized transformed light direction.
	// HLSL: the float4 result is assigned to a float3 (truncated); normalize() takes all four
	// components.
	o.vTangentSpaceLightDir.xyz = ( normalize( vTangentSpaceLight ) * 0.5 + 0.5 ).xyz; // make it 0-1 for the pixel shader


	// Handle oversaturation here. The shader code already scaled the light color so its max value is 1,
	// so if our intensity/distance scale is > 1, then all we need to do is use the light color.
	float flTransposedLenSqr = dot( vTangentSpaceLight, vTangentSpaceLight );
	float flScaledIntensity = g_flLightIntensity / flTransposedLenSqr;
	if ( flScaledIntensity > 1 )
	{
		o.vDirLightScale.xyz = g_vLightColor.xyz;	// HLSL: float4 truncated
	}
	else
	{
		o.vDirLightScale.xyz = ( g_vLightColor * flScaledIntensity ).xyz;	// HLSL: float4 truncated
	}

	// Alpha comes right from the vertex color.
	o.vDirLightScale.a = v.vAmbientColor.a;

	// COLOR0 reaches the pixel shader through OpenGL's clamped vertex colors (rule 7).
	o.vDirLightScale = saturate( o.vDirLightScale );

	return o;
}
