#include <flutter/runtime_effect.glsl>
uniform vec2 uOrigin;
uniform float uRadius;
uniform vec4 uGrain;
uniform sampler2D uTile;
out vec4 fragColor;
void main() {
  vec2 position = FlutterFragCoord().xy;
  float fade = mix(1.0, 0.1, clamp(distance(position, uOrigin) / uRadius, 0.0, 1.0));
  float alpha = texture(uTile, fract(position / 128.0)).a * uGrain.a * fade;
  fragColor = vec4(uGrain.rgb * alpha, alpha);
}
