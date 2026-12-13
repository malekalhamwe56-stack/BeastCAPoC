#version 300 es
#extension GL_OES_EGL_image_external_essl3 : require
precision highp float;
precision highp sampler2D;
in vec2 vUv;
uniform samplerExternalOES uTex;
uniform mat4 uST;
out vec4 o;
void main() {
    vec2 uv = (uST * vec4(vUv, 0.0, 1.0)).xy;
    o = vec4(texture(uTex, uv).rgb, 1.0);
}
