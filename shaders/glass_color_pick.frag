#include <flutter/runtime_effect.glsl>

uniform vec2 u_size;
uniform float u_strength;
uniform float u_sigma;
uniform sampler2D u_texture_input;

out vec4 frag_color;

vec3 sampleAt(vec2 uv) {
  return texture(u_texture_input, clamp(uv, vec2(0.0), vec2(1.0))).rgb;
}

void main() {
  vec2 uv = FlutterFragCoord().xy / u_size;
#ifdef IMPELLER_TARGET_OPENGLES
  uv.y = 1.0 - uv.y;
#endif
  vec2 texel = 1.0 / u_size;
  vec3 color;
  if (u_sigma <= 0.01) {
    color = sampleAt(uv);
  } else {
    vec2 o = texel * max(u_sigma * 0.75, 0.5);
    vec3 acc = sampleAt(uv) * 0.20;
    acc += (sampleAt(uv + vec2(o.x, 0.0)) +
            sampleAt(uv - vec2(o.x, 0.0)) +
            sampleAt(uv + vec2(0.0, o.y)) +
            sampleAt(uv - vec2(0.0, o.y))) * 0.12;
    acc += (sampleAt(uv + o) +
            sampleAt(uv - o) +
            sampleAt(uv + vec2(o.x, -o.y)) +
            sampleAt(uv + vec2(-o.x, o.y))) * 0.08;
    color = acc;
  }
  float luma = dot(color, vec3(0.2126, 0.7152, 0.0722));
  float vibrance = 1.0 + 1.2 * u_strength;
  vec3 picked = mix(vec3(luma), color, vibrance);
  picked = clamp(picked * (1.0 + 0.08 * u_strength), 0.0, 1.0);
  frag_color = vec4(picked, 1.0);
}
