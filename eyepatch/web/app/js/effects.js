// The looks, effects and weather, and the two shaders that draw them. The Mac app draws the same ones with the same names.
export const LOOKS = [
  ['natural', 'Natural', {}], ['warm', 'Warm', { warmth: .34, light: .06, colour: .08 }], ['crisp', 'Crisp', { contrast: .28, light: .05, colour: .06 }],
  ['soft', 'Soft', { contrast: -.22, light: .12, warmth: .1 }], ['golden', 'Golden', { warmth: .6, contrast: .1, light: .08, colour: .14 }],
  ['dusk', 'Dusk', { warmth: -.38, contrast: .16, colour: -.08 }], ['faded', 'Faded', { contrast: -.34, colour: -.34, warmth: .16, light: .08 }],
  ['noir', 'Noir', { colour: -1, contrast: .42 }],
]
// id, name, default strength
export const EFFECTS = [
  ['none', 'None', 1], ['cartoon', 'Cartoon', .7], ['sketch', 'Sketch', .7], ['halftone', 'Halftone', .5], ['duotone', 'Duotone', .9], ['pixel', 'Pixels', .45],
  ['film', 'Old film', .7], ['vhs', 'VHS', .6], ['crt', 'Tube TV', .6], ['glitch', 'Glitch', .5], ['neon', 'Neon edges', .7], ['thermal', 'Thermal', 1],
  ['night', 'Night vision', .8], ['dream', 'Dream', .6], ['prism', 'Prism', .5], ['bulge', 'Fisheye', .6], ['mirror', 'Mirror', 1], ['kaleido', 'Kaleidoscope', .5],
  ['ripple', 'Under water', .5],
]
export const AIR = [['none', 'Clear'], ['snow', 'Snow'], ['rain', 'Rain'], ['bokeh', 'Lights'], ['embers', 'Embers']]

export const VERTEX = `#version 300 es
in vec2 p; out vec2 uv; void main(){ uv = p * .5 + .5; gl_Position = vec4(p, 0., 1.); }`

export const BLUR = `#version 300 es
precision mediump float; in vec2 uv; out vec4 o; uniform sampler2D src; uniform vec2 step1;
void main(){ vec3 c = texture(src, uv).rgb * .227; c += (texture(src, uv + step1 * 1.385).rgb + texture(src, uv - step1 * 1.385).rgb) * .316;
  c += (texture(src, uv + step1 * 3.231).rgb + texture(src, uv - step1 * 3.231).rgb) * .07; o = vec4(c, 1.); }`

// The camera's picture: framed, coloured, and the person set in front of something else.
export const FRAME = `#version 300 es
precision highp float; in vec2 uv; out vec4 o;
uniform sampler2D cam, soft, mask, back; uniform vec2 camSize, outSize, backSize, pan; uniform float zoom, turn, flip;
uniform int mode; uniform vec3 colour; uniform float light, contrast, warmth, sat, vignette;
vec2 rot(vec2 v, float a){ float c = cos(a), s = sin(a); return vec2(c*v.x - s*v.y, s*v.x + c*v.y); }
vec3 grade(vec3 c){
  c *= exp2(light * 1.6);
  c *= vec3(1. + warmth * .22, 1. + warmth * .02, 1. - warmth * .26);
  float l = dot(c, vec3(.2126, .7152, .0722)); c = mix(vec3(l), c, 1. + sat);
  c = clamp(c, 0., 1.); vec3 s = c * c * (3. - 2. * c); c = contrast > 0. ? mix(c, s, contrast * 1.3) : mix(c, vec3(.5) + (c - .5) * .62, -contrast);
  return clamp(c, 0., 1.); }
void main(){
  if (mode == 5) { o = vec4(texture(back, vec2(uv.x, 1. - uv.y)).rgb, 1.); return; } // covered: nothing of the room gets through
  vec2 q = uv - .5; float a = turn * 1.5707963; bool side = mod(turn, 2.) > .5;
  vec2 cam2 = side ? camSize.yx : camSize; float ro = outSize.x / outSize.y, rc = cam2.x / cam2.y;
  q *= side ? (rc < ro ? vec2(ro / rc, 1.) : vec2(1., rc / ro)) : (rc > ro ? vec2(ro / rc, 1.) : vec2(1., rc / ro)); // sideways pictures are shown whole
  if (flip > .5) q.x = -q.x;
  q = q / zoom + pan; bool out1 = abs(q.x) > .5 || abs(q.y) > .5;
  vec2 v = rot(q * cam2, a) / camSize + .5; v.y = 1. - v.y;
  vec3 c = grade(texture(cam, v).rgb); if (out1) c = vec3(.078, .05, .055);
  if (mode > 0) {
    float m = smoothstep(.32, .72, texture(mask, v).r); if (out1) m = 0.;
    vec3 b;
    if (mode == 1) b = grade(texture(soft, vec2(v.x, v.y)).rgb);
    else if (mode == 2) { float rb = backSize.x / backSize.y; vec2 w = uv - .5; w *= rb > ro ? vec2(ro / rb, 1.) : vec2(1., rb / ro); b = texture(back, vec2(w.x + .5, .5 - w.y)).rgb; }
    else if (mode == 3) b = colour;
    else { vec3 g = grade(texture(cam, v).rgb); b = vec3(dot(g, vec3(.3, .59, .11))) * .82; }
    c = mix(b, c, m);
  }
  float d = length((uv - .5) * vec2(1.1, 1.)); c *= 1. - vignette * smoothstep(.32, .86, d);
  o = vec4(c, 1.); }`

export const EFFECT = `#version 300 es
precision highp float; in vec2 uv; out vec4 o; uniform sampler2D src; uniform vec2 size; uniform float time, k; uniform int fx, air;
#define T(x) texture(src, clamp(x, .0005, .9995)).rgb
float L(vec3 c){ return dot(c, vec3(.299, .587, .114)); }
float h(vec2 p){ p = fract(p * vec2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
float n2(vec2 p){ vec2 i = floor(p), f = fract(p); f = f*f*(3.-2.*f); return mix(mix(h(i), h(i+vec2(1,0)), f.x), mix(h(i+vec2(0,1)), h(i+vec2(1,1)), f.x), f.y); }
float edge(vec2 u, float w){ vec2 e = w / size; float a=L(T(u+e*vec2(-1,-1))), b=L(T(u+e*vec2(0,-1))), c=L(T(u+e*vec2(1,-1))), d=L(T(u+e*vec2(-1,0))), f=L(T(u+e*vec2(1,0))), g=L(T(u+e*vec2(-1,1))), i=L(T(u+e*vec2(0,1))), j=L(T(u+e*vec2(1,1)));
  return length(vec2(a+2.*d+g-c-2.*f-j, a+2.*b+c-g-2.*i-j)); }
vec3 mean(vec2 u, float r){ vec3 s = vec3(0); float w = 0.; vec3 m = T(u); for(int i=0;i<16;i++){ float a = float(i)*2.4, q = r*sqrt(float(i)/16.); vec3 c = T(u + vec2(cos(a), sin(a))*q/size); float t = exp(-dot(c-m,c-m)*30.); s += c*t; w += t; } return s/w; }
void main(){
  vec2 u = uv, px = uv * size; float asp = size.x / size.y, un = size.y / 720.; vec3 c = T(u);
  if (fx == 1) { c = mean(u, 9.*un); float l = L(c), q = floor(l*6.+.5)/6.; c *= mix(1., (q+.04)/(l+.04), .8*k); c = mix(vec3(L(c)), c, 1.+.55*k); c = mix(c, vec3(.08,.04,.05), smoothstep(.34, .8, edge(u, 1.6*un)) * k); }
  else if (fx == 2) { float e = smoothstep(.06, .55, edge(u, 1.3*un)), l = L(mean(u, 5.*un)); vec2 r = mat2(.7,-.7,.7,.7)*px/un; float g = n2(px*.7/un);
    float ha = smoothstep(.42,.3,l)*smoothstep(.35,.0,abs(fract(r.x/6.)-.5)-.12) + smoothstep(.24,.12,l)*smoothstep(.35,.0,abs(fract(r.y/6.)-.5)-.12); vec3 paper = vec3(.97,.93,.86) - .05*g;
    c = mix(paper, vec3(.13,.08,.1), clamp(e*(.75+.5*g) + ha*.55*k, 0., 1.)); }
  else if (fx == 3) { float s = mix(5., 15., k)*un; mat2 r = mat2(.866,-.5,.5,.866); vec2 q = r*px, g = (floor(q/s)+.5)*s; vec3 d = T((g*r)/size); float l = L(d), rad = s*.74*sqrt(1.-l); float ink = smoothstep(rad+.8*un, rad-.8*un, length(q-g)); c = mix(vec3(.98,.94,.87), mix(vec3(.36,.06,.13), d*.55, .35), ink); }
  else if (fx == 4) { float s = mix(6., 42., k)*un; vec2 g = (floor(px/s)+.5)*s; c = T(g/size); c = floor(c*10.+.5)/10.; vec2 f = abs(fract(px/s)-.5); c *= 1. - .1*smoothstep(.42,.5,max(f.x,f.y)); }
  else if (fx == 5) { float t = floor(time*14.); vec2 j = vec2(h(vec2(t,1.))-.5, h(vec2(t,7.))-.5)*.004*k; float l = L(T(u+j)); l = pow(l, .92)*(.93+.1*h(vec2(t,3.))); c = mix(vec3(l), l*vec3(1.12,.98,.78), .8*k);
    c += (h(px/un+t)-.5)*.2*k; float sx = h(vec2(floor(time*3.),9.)); c += smoothstep(.0014,.0,abs(u.x-sx-.004*n2(vec2(u.y*9.,t))))*.35*k*step(.45,h(vec2(floor(time*3.),4.))); c -= smoothstep(.012,.0,length((u-vec2(h(vec2(t,5.)),h(vec2(t,6.))))*vec2(asp,1.))-.004)*.5*k*step(.7,h(vec2(t,8.)));
    float d = length((u-.5)*vec2(1.15,1.)); c *= 1.-.85*k*smoothstep(.35,.8,d); }
  else if (fx == 6) { float y = u.y, w = (n2(vec2(y*90., time*9.))-.5)*.008*k; float band = smoothstep(.1,.0,abs(fract(y*.8 + time*.13)-.5)); u.x += w + band*(h(vec2(floor(y*size.y/2.),floor(time*30.)))-.5)*.05*k; float s = .006*k;
    c = vec3(L(T(u))); vec3 a = T(u+vec2(s,0)), b = T(u-vec2(s*1.6,0)); c = vec3(a.r, mix(T(u).g, c.g, .3), b.b); c = mix(vec3(L(c)), c, 1.18); c += (h(px+time*60.)-.5)*.16*k; c *= .94+.06*sin(px.y*3.14159/un); c += band*.1*k; c = pow(c, vec3(.94)); }
  else if (fx == 7) { vec2 q = u-.5; q *= 1.+dot(q,q)*.34*k; u = q+.5; c = T(u); vec3 g = (T(u+vec2(2.*un,0)/size)+T(u-vec2(2.*un,0)/size)+T(u+vec2(0,2.*un)/size))/3.; c = mix(c, g, .3)*1.25; float s = 3.*un; c *= mix(1., .55+.6*pow(abs(sin(px.y*3.14159/s)),1.2), k); float m = mod(floor(px.x/un), 3.); c *= mix(vec3(1.), vec3(m<.5?1.25:.82, m>.5&&m<1.5?1.25:.82, m>1.5?1.25:.82), .75*k); vec2 b = smoothstep(.5,.488,abs(q)); c *= b.x*b.y; c *= 1.-.5*dot(q,q)*2.; }
  else if (fx == 8) { float t = floor(time*9.), on = step(.52, h(vec2(floor(time*1.6),2.))); float r = floor(u.y*mix(10.,28.,h(vec2(t,1.)))); float d = (h(vec2(r,t))-.5)*.22*k*on*step(.62,h(vec2(r,t+3.))); float s = (.006+.02*on)*k; c = vec3(T(u+vec2(d+s,0)).r, T(u+vec2(d,0)).g, T(u+vec2(d-s,0)).b); if (h(vec2(r,t+9.)) > 1.-.07*k*on) c = c.brg*1.15; }
  else if (fx == 9) { float e = edge(u, 1.6*un); vec3 b = T(u); vec3 hue = normalize(b+.05)*1.4; c = b*.1*(1.-k*.6) + hue*pow(clamp(e*1.15,0.,1.4),1.1)*vec3(1.1,.95,1.25); c += hue*edge(u, 5.*un)*.3*k; }
  else if (fx == 10) { float l = clamp(L(mean(u,4.*un))*1.08,0.,1.); vec3 a = vec3(.05,.02,.2), b = vec3(.5,.04,.5), d = vec3(.92,.25,.2), e = vec3(1.,.74,.16), f = vec3(1.,.98,.84); c = l<.25?mix(a,b,l*4.):l<.5?mix(b,d,l*4.-1.):l<.75?mix(d,e,l*4.-2.):mix(e,f,l*4.-3.); c = mix(T(u), c, k); }
  else if (fx == 11) { float l = pow(L(T(u)),.72)*1.35; l += (h(px/un+time)-.5)*.26*k; c = l*vec3(.22,1.,.36); c *= .9+.1*sin(px.y*2.1/un); float d = length((u-.5)*vec2(asp,1.)); c *= smoothstep(.62,.5,d*mix(.8,1.,k)); }
  else if (fx == 12) { vec3 s = vec3(0); for(int i=0;i<20;i++){ float a=float(i)*2.4, q=26.*un*sqrt(float(i)/20.); vec3 t=T(u+vec2(cos(a),sin(a))*q/size); s+=max(t-.38,0.)*1.7; } c = mix(c, mean(u,10.*un), .5*k); c = 1.-(1.-c)*(1.-s/20.*1.25*k); c = mix(c, c*vec3(1.05,.98,1.02)+vec3(.035,.02,.03), k); }
  else if (fx == 13) { vec2 q = u-.5; float s = .055*k; vec3 a = vec3(0); for(int i=0;i<8;i++){ float f = float(i)/7.; vec3 w = clamp(vec3(1.5-abs(f*4.-.8), 1.5-abs(f*4.-2.), 1.5-abs(f*4.-3.2)),0.,1.); a += T(.5+q*(1.+s*(f-.5)*2.*(.5+length(q)*2.)))*w; } c = a/vec3(2.7,2.9,2.7); }
  else if (fx == 14) { vec2 q = (u-.5)*vec2(asp,1.); float r = length(q), m = .72; if (r<m) { float t = r/m; q *= mix(1., pow(t, 1.1*k), 1.-t*t*.4); } c = T(q/vec2(asp,1.)+.5); }
  else if (fx == 15) { u.x = k > .5 ? .5-abs(u.x-.5) : .5+abs(u.x-.5); c = T(u); }
  else if (fx == 16) { float N = floor(mix(3.,12.,k)); vec2 q = (u-.5)*vec2(asp,1.); float a = atan(q.y,q.x)+time*.06, r = length(q), s = 6.2831853/N; a = abs(mod(a,s)-s*.5); q = vec2(cos(a),sin(a))*r; c = T(abs(fract(q/vec2(asp,1.)*.5+.62)*2.-1.)); }
  else if (fx == 17) { u += vec2(sin(u.y*17.+time*1.7)+.5*sin(u.y*39.-time*2.3), cos(u.x*13.+time*1.4)+.4*cos(u.x*31.+time*2.))*.0065*k; c = T(u); float ca = pow(1.-abs(sin(n2(u*vec2(asp,1.)*7.+time*.35)*6.2831+time*.5)),5.); c = c*mix(vec3(1.),vec3(.52,.9,1.02),.8*k) + ca*vec3(.35,.6,.55)*.6*k; }
  else if (fx == 18) { float l = L(c); vec3 a = vec3(.23,.03,.09), b = vec3(1.,.88,.68); c = mix(c, mix(a, b, smoothstep(.04,.9,l)), k); }
  if (air == 1 || air == 4) { for(int i=0;i<4;i++){ float z = float(i)+1., s = 5.+z*4.; vec2 q = uv*vec2(asp,1.)*s; float sg = air==1?1.:-1.; q.y += sg*time*(1.5+.35*z); q.x += sin(time*.5+z+floor(q.y)*.7)*.32; vec2 g = floor(q), f = fract(q)-.5; float r = h(g+z*17.); vec2 d = f-vec2(r-.5,h(g+z*31.)-.5)*.6; float w = (air==1?.1:.05)*(.5+r*.8); float m = smoothstep(w,w*.25,length(d))*step(.45,r);
      c = air==1 ? mix(c, vec3(1.), m*(.9-.12*z)) : c+vec3(1.,.5,.14)*m*(.6+.4*sin(time*6.+r*30.))*1.2; } }
  else if (air == 2) { for(int i=0;i<3;i++){ float z=float(i)+1.; vec2 q = uv*vec2(asp,1.)*vec2(26.*z,1.7*z); q.x += q.y*.55; q.y += time*(4.4+z); vec2 g=floor(q), f=fract(q); float r=h(g+z*7.); float m = smoothstep(.5,.0,abs(f.x-.5)/.16)*smoothstep(.0,.5,f.y)*smoothstep(1.,.8,f.y)*step(.8,r); c += vec3(.72,.82,.95)*m*(.34/z); } c = mix(c, c*vec3(.82,.88,.96), .5); }
  else if (air == 3) { for(int i=0;i<14;i++){ float f=float(i); vec2 p = vec2(h(vec2(f,1.)), h(vec2(f,2.))); p.x = fract(p.x+time*.006*(h(vec2(f,3.))-.3)); p.y += .03*sin(time*.4+f); float r = .03+.06*h(vec2(f,4.)); float d = length((uv-p)*vec2(asp,1.)); float m = smoothstep(r,r*.86,d)*(.5+.5*smoothstep(r*.5,r,d)); vec3 t = mod(f,3.)<1.?vec3(1.,.76,.28):mod(f,3.)<2.?vec3(1.,.46,.36):vec3(.5,.88,.8); c = 1.-(1.-c)*(1.-t*m*(.24+.1*sin(time*.7+f*2.))); } }
  o = vec4(clamp(c, 0., 1.), 1.); }`
