#version 300 es
precision highp float;
precision highp sampler2D;
in vec2 vUv;
uniform sampler2D uTex;
uniform vec2 uStep;   // quarter of one output texel
out vec4 o;
void main() {
    vec3 c = texture(uTex, vUv + vec2(-uStep.x, -uStep.y)).rgb
           + texture(uTex, vUv + vec2( uStep.x, -uStep.y)).rgb
           + texture(uTex, vUv + vec2(-uStep.x,  uStep.y)).rgb
           + texture(uTex, vUv + vec2( uStep.x,  uStep.y)).rgb;
    o = vec4(dot(c * 0.25, vec3(0.299, 0.587, 0.114)));
}
