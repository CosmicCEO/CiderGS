// Metal shaders for the KEGS Mac front end: draw the Apple IIgs frame buffer
//  texture across the whole drawable.
//	This code is covered by the GNU GPL v3
//	See the file COPYING.txt or https://www.gnu.org/licenses/

#include <metal_stdlib>
using namespace metal;

struct VOut {
	float4	pos [[position]];
	float2	uv;
};

struct Params {
	float2	tex_size;	// frame buffer size in texels
	float2	scale;		// drawable pixels per texel
};

// One oversized triangle covers the screen: no vertex buffer needed
vertex VOut
kegs_vertex(uint vid [[vertex_id]])
{
	float2	p = float2((vid << 1) & 2, vid & 2);	// (0,0) (2,0) (0,2)
	VOut	o;

	o.pos = float4(p * 2.0 - 1.0, 0.0, 1.0);
	o.uv = float2(p.x, 1.0 - p.y);		// texture row 0 is the top
	return o;
}

// "Sharp bilinear": keep texel interiors flat and blend only across a
//  one-drawable-pixel-wide seam, so non-integer window scales stay crisp.
fragment float4
kegs_fragment(VOut in [[stage_in]], texture2d<float> tex [[texture(0)]],
		sampler smp [[sampler(0)]], constant Params &prm [[buffer(0)]])
{
	float2	p = in.uv * prm.tex_size;
	float2	s = max(prm.scale, 1.0);
	float2	range = 0.5 - 0.5 / s;
	float2	c = fract(p) - 0.5;
	float2	f = (c - clamp(c, -range, range)) * s + 0.5;
	float2	q = (floor(p) + f) / prm.tex_size;

	return float4(tex.sample(smp, q).rgb, 1.0);	// X byte is not alpha
}
