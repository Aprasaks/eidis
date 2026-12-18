// EIDIS 살아 있는 코어 — 실시간 WebGL2 엔진 (외부 라이브러리 없음)
// 2026-12-18 DECHIVE "제대로 돌아가는 하나의 자비스 코어 · 빛나고 돌아다니고 퍼지고 쭉쭉"
// 시안: ~/Desktop/eidis-brand/concepts/chip/live/index.html. 이 파일은 앱 칩 화면(chip/index.html)이 쓴다.
// window.EidisCore(canvas) → { fire(i, dir, rgb), shock(), burst(), busy(on), ends, center, onFrame(cb), traces }
// 빛은 실제 일에서만 fire 된다. 평소엔 회로를 따라 잔잔한 흐름·먼지·빛 기둥만 숨 쉰다.
window.EidisCore = function (cv) {
const gl = cv.getContext('webgl2', { antialias: false, alpha: false });
if (!gl) return null;
const HDR = !!gl.getExtension('EXT_color_buffer_float');
gl.getExtension('OES_texture_float_linear');
// ───────── 수학
const sub = (a, b) => a.map((v, i) => v - b[i]), dot = (a, b) => a.reduce((s, v, i) => s + v * b[i], 0);
const cross = (a, b) => [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];
const norm = (a) => { const l = Math.hypot(...a) || 1; return a.map((v) => v / l); };
function persp(f, a, n, fa) { const t = 1 / Math.tan(f / 2); return new Float32Array([t / a, 0, 0, 0, 0, t, 0, 0, 0, 0, (fa + n) / (n - fa), -1, 0, 0, 2 * fa * n / (n - fa), 0]); }
function look(e, c, u) { const z = norm(sub(e, c)), x = norm(cross(u, z)), y = cross(z, x);
  return new Float32Array([x[0], y[0], z[0], 0, x[1], y[1], z[1], 0, x[2], y[2], z[2], 0, -dot(x, e), -dot(y, e), -dot(z, e), 1]); }
function mul(a, b) { const o = new Float32Array(16); for (let i = 0; i < 4; i++) for (let j = 0; j < 4; j++) { let s = 0; for (let k = 0; k < 4; k++) s += a[k * 4 + j] * b[i * 4 + k]; o[i * 4 + j] = s; } return o; }
function project(m, p) { const x = m[0] * p[0] + m[4] * p[1] + m[8] * p[2] + m[12], y = m[1] * p[0] + m[5] * p[1] + m[9] * p[2] + m[13], w = m[3] * p[0] + m[7] * p[1] + m[11] * p[2] + m[15]; return [x / w, y / w]; }

// ───────── GL 도우미
function prog(vs, fs) {
  const p = gl.createProgram();
  for (const [t, s] of [[gl.VERTEX_SHADER, vs], [gl.FRAGMENT_SHADER, fs]]) {
    const sh = gl.createShader(t); gl.shaderSource(sh, '#version 300 es\nprecision highp float;\n' + s); gl.compileShader(sh);
    if (!gl.getShaderParameter(sh, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(sh));
    gl.attachShader(p, sh);
  }
  gl.linkProgram(p); if (!gl.getProgramParameter(p, gl.LINK_STATUS)) throw new Error(gl.getProgramInfoLog(p));
  p.u = {}; const n = gl.getProgramParameter(p, gl.ACTIVE_UNIFORMS);
  for (let i = 0; i < n; i++) { const inf = gl.getActiveUniform(p, i); p.u[inf.name.replace('[0]', '')] = gl.getUniformLocation(p, inf.name); }
  return p;
}
function mesh(attrs, count) {
  const v = gl.createVertexArray(); gl.bindVertexArray(v);
  attrs.forEach(([loc, size, data]) => { const b = gl.createBuffer(); gl.bindBuffer(gl.ARRAY_BUFFER, b);
    gl.bufferData(gl.ARRAY_BUFFER, new Float32Array(data), gl.STATIC_DRAW); gl.enableVertexAttribArray(loc); gl.vertexAttribPointer(loc, size, gl.FLOAT, false, 0, 0); });
  gl.bindVertexArray(null); return { v, n: count };
}
function target(w, h, depth) {
  const t = gl.createTexture(); gl.bindTexture(gl.TEXTURE_2D, t);
  gl.texImage2D(gl.TEXTURE_2D, 0, HDR ? gl.RGBA16F : gl.RGBA8, w, h, 0, gl.RGBA, HDR ? gl.HALF_FLOAT : gl.UNSIGNED_BYTE, null);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR); gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE); gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
  const f = gl.createFramebuffer(); gl.bindFramebuffer(gl.FRAMEBUFFER, f);
  gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, t, 0);
  if (depth) { const r = gl.createRenderbuffer(); gl.bindRenderbuffer(gl.RENDERBUFFER, r);
    gl.renderbufferStorage(gl.RENDERBUFFER, gl.DEPTH_COMPONENT24, w, h); gl.framebufferRenderbuffer(gl.FRAMEBUFFER, gl.DEPTH_ATTACHMENT, gl.RENDERBUFFER, r); }
  return { t, f, w, h };
}

let seed = 7; const rnd = () => (seed = (seed * 16807) % 2147483647) / 2147483647;
const PINS = 9, PITCH = 0.2, EDGE = 1.13, traces = [];
[[1, 0], [-1, 0], [0, 1], [0, -1]].forEach(([ox, oz]) => {
  const qx = -oz, qz = ox;
  for (let k = 0; k < PINS; k++) {
    const off = (k - 4) * PITCH, ab = Math.abs(off), sg = Math.sign(off);
    const x1 = 1.4 + (1 - ab / 0.8) * 0.65, d = ab * 1.55, extra = 0.9 + rnd() * 1.9;
    const loc = [[EDGE, off], [x1, off]];
    if (d > 0) loc.push([x1 + d, off + sg * d]);
    loc.push([x1 + d + extra, off + sg * d]);
    traces.push(loc.map(([a, l]) => [ox * a + qx * l, oz * a + qz * l]));
  }
});

// 리본(평평한 띠) 메시: 위치 + (u 진행, side 가로, 난수, 선 번호) + 선 길이
const TP = [], TD = [], TL = [];
traces.forEach((pts, idx) => {
  const L = [0]; for (let i = 1; i < pts.length; i++) L.push(L[i - 1] + Math.hypot(pts[i][0] - pts[i - 1][0], pts[i][1] - pts[i - 1][1]));
  const tot = L[L.length - 1], r = rnd(), w = idx % 3 === 0 ? 0.03 : 0.022;
  const V = pts.map((p, i) => {
    const d0 = i > 0 ? norm([p[0] - pts[i - 1][0], p[1] - pts[i - 1][1]]) : null;
    const d1 = i < pts.length - 1 ? norm([pts[i + 1][0] - p[0], pts[i + 1][1] - p[1]]) : null;
    const t = d0 && d1 ? norm([d0[0] + d1[0], d0[1] + d1[1]]) : (d0 || d1);
    const n = [-t[1], t[0]]; let m = 1;
    if (d0 && d1) m = 1 / Math.max(0.3, n[0] * -d0[1] + n[1] * d0[0]);
    return { p, n, m, u: L[i] / tot };
  });
  for (let i = 0; i < V.length - 1; i++) {
    const A = V[i], B = V[i + 1];
    const q = (P, s) => [P.p[0] + P.n[0] * w * P.m * s, 0.004, P.p[1] + P.n[1] * w * P.m * s];
    [[A, -1], [B, -1], [B, 1], [A, -1], [B, 1], [A, 1]].forEach(([P, s]) => { TP.push(...q(P, s)); TD.push(P.u, s, r, idx); TL.push(tot); });
  }
});

// 칩: 기판 + 뚜껑 턱 + 뚜껑 + 다리
const CP = [], CN = [], CK = [];
function box(cx, cy, cz, sx, sy, sz, kind) {
  for (const n of [[1, 0, 0], [-1, 0, 0], [0, 1, 0], [0, -1, 0], [0, 0, 1], [0, 0, -1]]) {
    const [a, b] = n[0] ? [[0, 1, 0], [0, 0, 1]] : n[1] ? [[1, 0, 0], [0, 0, 1]] : [[1, 0, 0], [0, 1, 0]];
    const c = [[-1, -1], [1, -1], [1, 1], [-1, 1]].map(([s, t]) => [0, 1, 2].map((i) => [cx, cy, cz][i] + (n[i] * 0.5 + a[i] * s * 0.5 + b[i] * t * 0.5) * [sx, sy, sz][i]));
    for (const i of [0, 1, 2, 0, 2, 3]) { CP.push(...c[i]); CN.push(...n); CK.push(kind); }
  }
}
box(0, 0.05, 0, 2.25, 0.09, 2.25, 0);
box(0, 0.115, 0, 1.9, 0.04, 1.9, 1);
box(0, 0.225, 0, 1.72, 0.2, 1.72, 1);
traces.forEach((pts) => { const [p0, p1] = pts, dx = Math.sign(p1[0] - p0[0]), dz = Math.sign(p1[1] - p0[1]);
  box(p0[0] + dx * 0.04, 0.02, p0[1] + dz * 0.04, dx ? 0.12 : 0.06, 0.03, dz ? 0.12 : 0.06, 2); });

// 점들: 떠오르는 빛 먼지(0) + 회로 끝 패드(1)
const PP = [], PD = [];
for (let i = 0; i < 650; i++) { const a = rnd() * Math.PI * 2, r = 0.8 + Math.pow(rnd(), 0.7) * 9;
  PP.push(Math.cos(a) * r, 0, Math.sin(a) * r); PD.push(0, rnd(), 0.04 + rnd() * 0.12, 0.03 + rnd() * 0.05); }
traces.forEach((pts) => { const e = pts[pts.length - 1]; PP.push(e[0], 0.01, e[1]); PD.push(1, rnd(), 0, 0.11); });

// 빛 기둥: 고리 위 곳곳에서 위로 쭉쭉 (교차한 판 두 장)
const BP = [], BD = [];
for (let i = 0; i < 14; i++) {
  const a = rnd() * Math.PI * 2, r = i < 4 ? 1.25 : 2.9 + rnd() * 1.8, x = Math.cos(a) * r, z = Math.sin(a) * r;
  const h = 1.5 + rnd() * 3, w = 0.05 + rnd() * 0.08, s = rnd();
  for (const [ax, az] of [[1, 0], [0, 1]]) {
    const q = (sx, y) => [x + ax * w * sx, y, z + az * w * sx];
    [[-1, 0], [1, 0], [1, 1], [-1, 0], [1, 1], [-1, 1]].forEach(([sx, sy]) => { BP.push(...q(sx, sy * h)); BD.push(sx, sy, s, i); });
  }
}

// 바닥 큰 판
const FP = []; const S = 40;
[[-S, -S], [S, -S], [S, S], [-S, -S], [S, S], [-S, S]].forEach(([x, z]) => FP.push(x, 0, z));

// 칩 위 글자 (빛나는 DECHIVE)
const lc = document.createElement('canvas'); lc.width = lc.height = 1024; const lx = lc.getContext('2d');
lx.fillStyle = '#000'; lx.fillRect(0, 0, 1024, 1024); lx.fillStyle = '#fff'; lx.textAlign = 'center'; lx.textBaseline = 'middle';
lx.font = '700 150px "Avenir Next","Helvetica Neue",Arial'; lx.fillText('DECHIVE', 512, 480);
lx.font = '600 44px "Avenir Next","Helvetica Neue",Arial'; lx.fillText('E  I  D  I  S     C  O  R  E', 512, 610);
lx.strokeStyle = 'rgba(255,255,255,.35)'; lx.lineWidth = 3; lx.strokeRect(90, 90, 844, 844);
lx.fillStyle = 'rgba(255,255,255,.8)'; [[90, 90], [934, 90], [90, 934], [934, 934]].forEach(([x, y]) => lx.fillRect(x - 10, y - 10, 20, 20));
const labelTex = gl.createTexture(); gl.bindTexture(gl.TEXTURE_2D, labelTex);
gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, lc); gl.generateMipmap(gl.TEXTURE_2D);
gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR);

// ───────── 셰이더
const VS3 = `layout(location=0) in vec3 aP; layout(location=1) in vec4 aD; layout(location=2) in float aL;
uniform mat4 uVP; out vec3 vW; out vec4 vD; out float vL;
void main(){ vW=aP; vD=aD; vL=aL; gl_Position=uVP*vec4(aP,1.); }`;

const P_FLOOR = prog(VS3, `in vec3 vW; uniform float uT,uBusy,uBoot; uniform vec4 uShock; uniform vec3 uEye; out vec4 o;
float ln(float x,float w){ float d=abs(fract(x-.5)-.5); return 1.-smoothstep(w,w+fwidth(x)*1.5,d); }
void main(){
  vec2 p=vW.xz; float r=length(p), fade=exp(-r*.15);
  float g=max(ln(p.x/.5,.02),ln(p.y/.5,.02))*.3 + max(ln(p.x/2.,.008),ln(p.y/2.,.008))*.7;
  float rv=uBoot*19., reveal=smoothstep(rv,rv-2.5,r), front=exp(-pow((r-rv)*1.4,2.))*(1.-smoothstep(.9,1.,uBoot));
  float late=smoothstep(.7,1.,uBoot);
  vec3 c=vec3(.04,.25,.65)*g*fade*.16*reveal + vec3(.2,.7,1.)*front*(.25+g*5.)*fade*1.6;
  c+=vec3(0.,.35,.8)*exp(-r*r*.3)*.3*(1.+.25*sin(uT*1.6)+uBusy*.6)*smoothstep(0.,.3,uBoot);
  float a=atan(p.y,p.x);
  for(int k=0;k<3;k++){ float R=k==0?2.9:(k==1?3.25:4.6), w=k==1?.008:.014;
    float l=1.-smoothstep(w,w+fwidth(r)*1.5,abs(r-R));
    float dash=k==0?1.:step(.4,fract(a/6.2831*(k==1?72.:20.)+(k==1?-1.:1.)*uT*.025*(1.+uBusy*2.)));
    c+=vec3(.2,.75,1.)*l*dash*(k==0?.9:.6)*late; }
  vec2 q=abs(p); c+=vec3(.3,.85,1.)*(1.-smoothstep(.012,.035,abs(max(q.x,q.y)-1.2)))*2.2*(1.+uBusy*.6)*smoothstep(.15,.35,uBoot);
  for(int k=0;k<4;k++){ float age=uT-uShock[k]; if(age>0.&&age<5.){ float R=1.2+age*3.4; float s=exp(-pow((r-R)*2.6,2.))*exp(-age*.75);
    c+=vec3(.2,.7,1.)*s*2.2 + vec3(.1,.5,1.)*g*s*10.*fade; } }
  // 검은 유리: 비스듬히 볼수록 더 많이 비친다 (트론 바닥)
  vec3 v=normalize(uEye-vW); float fa=mix(.8,.42,pow(1.-abs(v.y),2.5));
  o=vec4(vec3(.0015,.003,.007)*fa + c, fa);
}`);

const P_CHIP = prog(`layout(location=0) in vec3 aP; layout(location=1) in vec3 aN; layout(location=2) in float aK;
uniform mat4 uVP; out vec3 vW; out vec3 vN; out float vK;
void main(){ vW=aP; vN=aN; vK=aK; gl_Position=uVP*vec4(aP,1.); }`,
`in vec3 vW; in vec3 vN; in float vK; uniform vec3 uEye; uniform float uT,uBusy,uFlash,uBoot; uniform sampler2D uLabel; out vec4 o;
void main(){
  vec3 n=normalize(vN), v=normalize(uEye-vW), L=normalize(vec3(-.4,1.,.55));
  bool lid=vK>.5&&vK<1.5;
  vec3 base=vK<.5?vec3(.01,.04,.05):(lid?vec3(.02,.025,.035):vec3(.55,.6,.66));
  float diff=max(dot(n,L),0.)*(lid?.35:1.); float spec=pow(max(dot(n,normalize(L+v)),0.),lid?110.:30.);
  vec3 r=reflect(-v,n); vec3 env=mix(vec3(0.,.005,.015),vec3(.03,.18,.45),smoothstep(.2,1.,r.y));
  float fr=pow(1.-max(dot(n,v),0.),4.);
  vec3 c=base*(.18+diff*.7)+spec*vec3(.85,.93,1.)*1.2+env*(lid?.35:.15)+fr*vec3(.1,.6,1.)*(.7+uBusy*.5);
  c+=vec3(0.,.4,.8)*smoothstep(.25,0.,vW.y)*.5*(1.+uBusy);
  if(lid&&n.y>.9&&vW.y>.3){ vec2 uv=vW.xz/1.72+.5; float m=texture(uLabel,uv).r;
    float on=smoothstep(.45,.62,uBoot); c+=m*vec3(.35,.85,1.)*3.2*(.85+.25*sin(uT*1.6)+uFlash*2.5+uBusy*.4)*on
      + m*vec3(1.)*2.5*exp(-pow((uBoot-.6)*14.,2.)); }
  if(vK<.5&&abs(n.y)<.5) c+=vec3(.1,.7,1.)*(.7+.4*sin(uT*2.)+uFlash*3.+uBusy*.6)*.8*smoothstep(.05,.3,uBoot);
  o=vec4(c*(.25+.75*smoothstep(0.,.35,uBoot)),1.);
}`);

const P_TRACE = prog(VS3, `in vec4 vD; in float vL; uniform float uT,uBusy,uBoot; uniform float uBurst[36]; uniform float uDir[36]; uniform vec3 uCol[36]; out vec4 o;
vec3 grad(float u){ vec3 a=vec3(.75,.97,1.),b=vec3(.12,.85,1.),c=vec3(.16,.38,1.),d=vec3(.62,.22,1.);
  return u<.18?mix(a,b,u/.18):(u<.55?mix(b,c,(u-.18)/.37):mix(c,d,(u-.55)/.45)); }
void main(){
  float u=vD.x, side=vD.y, rn=vD.z; int i=int(vD.w+.5);
  float core=pow(1.-abs(side),1.4); vec3 col=grad(u);
  float base=(.22+1.2*pow(1.-u,2.))*core;
  float spd=(.18+rn*.22)*(1.+uBusy*1.8);
  float head=fract(uT*spd+rn*7.), d=head-u; if(d<0.) d+=1.;
  float tail=exp(-d*vL/.45)*core;
  float age=uT-uBurst[i], b=0.;
  if(age>0.&&age<2.){ float h=age*1.1; if(uDir[i]<0.) { h=1.-h; float d2=u-h; b=d2>0.?exp(-d2*vL/.8):exp(d2*vL*25.); }
    else { float d2=h-u; b=d2>0.?exp(-d2*vL/.8):exp(d2*vL*25.); }
    b*=core*smoothstep(2.,1.2,age); }
  vec3 c=col*base*.55 + mix(col,vec3(1.),.45)*tail*(1.4+uBusy*1.6) + (dot(uCol[i],uCol[i])>0.? uCol[i]*1.4 : mix(col,vec3(1.),.6))*b*8.;
  float rv=uBoot*2.1-.3-rn*.75, shown=smoothstep(rv,rv-.03,u);
  float bf=exp(-abs(u-rv)*vL*7.)*step(u,rv+.03)*(1.-smoothstep(.95,1.,uBoot))*core;
  c=c*shown + mix(col,vec3(1.),.4)*bf*2.2;
  o=vec4(c*(1.-smoothstep(.75,1.,abs(side))),1.);
}`);

const P_PTS = prog(`layout(location=0) in vec3 aP; layout(location=1) in vec4 aD;
uniform mat4 uVP; uniform float uT,uBusy,uH,uBoot; out float vA; out float vTy; out vec3 vC;
void main(){ vec3 p=aP; float s=aD.y; vTy=aD.x;
  if(aD.x<.5){ float ph=fract(uT*aD.z*(1.+uBusy*1.5)+s); p.y=ph*3.2; p.x+=sin(uT*.3+s*20.)*.25; p.z+=cos(uT*.25+s*13.)*.25;
    vA=sin(ph*3.14159)*(.55+uBusy*.4); vC=mix(vec3(.2,.8,1.),vec3(.6,.3,1.),step(.7,fract(s*7.))); }
  else { vA=.75+.25*sin(uT*2.+s*10.); vC=vec3(.45,.9,1.); }
  vA*=aD.x<.5?smoothstep(.6,1.,uBoot):smoothstep(.75,.95,uBoot)+exp(-pow((uBoot-.85)*12.,2.))*2.;
  vec4 cp=uVP*vec4(p,1.); gl_Position=cp; gl_PointSize=max(1.5,aD.w*uH/cp.w); }`,
`in float vA; in float vTy; in vec3 vC; out vec4 o;
void main(){ float d=length(gl_PointCoord-.5)*2.; if(d>1.) discard;
  float v = vTy<.5 ? exp(-d*d*5.) : (exp(-d*d*10.)*1.5 + smoothstep(.15,0.,abs(d-.7))*.8);
  o=vec4(vC*v*vA*(vTy<.5?1.6:3.),1.); }`);

const P_BEAM = prog(VS3, `in vec4 vD; uniform float uT,uBusy,uFlash,uBoot; out vec4 o;
void main(){ float x=vD.x, y=vD.y, s=vD.z;
  float across=exp(-x*x*5.);
  float streak=pow(fract(y*2.2-uT*(.35+s*.5)*(1.+uBusy*1.5)+s*5.),7.)*1.6;
  float fade=pow(1.-y,2.)*smoothstep(0.,.04,y);
  float on=.35+.3*sin(uT*(.4+s)+s*20.)+uBusy*.5+uFlash*1.5;
  o=vec4(vec3(.15,.6,1.)*across*fade*(streak+.12)*max(on,0.)*1.4*smoothstep(.65,1.,uBoot),1.); }`);

const P_HUD = prog(`layout(location=0) in vec3 aP; uniform mat4 uVP; uniform float uY; out vec3 vW;
void main(){ vW=aP; gl_Position=uVP*vec4(aP.x,uY,aP.z,1.); }`,
`in vec3 vW; uniform float uT,uBusy,uBoot,uR0,uR1,uRot,uMode,uShow; uniform sampler2D uTx; out vec4 o;
void main(){ vec2 p=vW.xz; float r=length(p); if(r<uR0||r>uR1) discard;
  float ar=fract(atan(p.y,p.x)/6.2831853+.5+uRot), t=(r-uR0)/(uR1-uR0), aw=fwidth(r)*1.5;
  float edge=smoothstep(0.,aw,r-uR0)*smoothstep(0.,aw,uR1-r), v=0.;
  if(uMode<.5){ float aa=fwidth(ar)*1.2;
    v=(1.-smoothstep(.0,.18,abs(t-.9)))*.9 + (1.-smoothstep(0.,aa*2.,abs(fract(ar*120.)-.5)-.47))*step(t,.55)*.45
      + (1.-smoothstep(0.,aa*2.,abs(fract(ar*12.)-.5)-.494))*1.3; }
  else if(uMode<1.5){ float m=texture(uTx,vec2(ar,t)).r;
    v=m*1.25 + (1.-smoothstep(0.,.08,t))*.5 + (1.-smoothstep(0.,.08,1.-t))*.5; }
  else { v=step(fract(ar*3.),.26)*.9 + step(.5,fract(ar*64.))*step(.3,fract(ar*3.))*step(fract(ar*3.),.9)*.18; }
  float show=smoothstep(.78,1.,uBoot)*uShow;
  o=vec4(vec3(.25,.8,1.)*v*edge*show*(uMode<.5?.35:(uMode<1.5?.6:.5))*(1.+uBusy*.6),1.); }`);

const VSQ = `out vec2 vUV; void main(){ vec2 p=vec2((gl_VertexID<<1)&2, gl_VertexID&2); vUV=p; gl_Position=vec4(p*2.-1.,0.,1.); }`;
const P_BRIGHT = prog(VSQ, `in vec2 vUV; uniform sampler2D uS; uniform vec2 uPx; out vec4 o;
void main(){ vec3 c=(texture(uS,vUV+uPx*vec2(-1,-1)).rgb+texture(uS,vUV+uPx*vec2(1,-1)).rgb+texture(uS,vUV+uPx*vec2(-1,1)).rgb+texture(uS,vUV+uPx*vec2(1,1)).rgb)*.25;
  o=vec4(max(c-vec3(.6),0.),1.); }`);
const P_COPY = prog(VSQ, `in vec2 vUV; uniform sampler2D uS; out vec4 o; void main(){ o=texture(uS,vUV); }`);
const P_BLUR = prog(VSQ, `in vec2 vUV; uniform sampler2D uS; uniform vec2 uD; out vec4 o;
void main(){ vec3 c=texture(uS,vUV).rgb*.227; c+=(texture(uS,vUV+uD*1.385).rgb+texture(uS,vUV-uD*1.385).rgb)*.316;
  c+=(texture(uS,vUV+uD*3.231).rgb+texture(uS,vUV-uD*3.231).rgb)*.07; o=vec4(c,1.); }`);
const P_COMP = prog(VSQ, `in vec2 vUV; uniform sampler2D uS,uB0,uB1,uB2,uB3; out vec4 o;
vec3 aces(vec3 x){ return clamp((x*(2.51*x+.03))/(x*(2.43*x+.59)+.14),0.,1.); }
void main(){ vec3 c=texture(uS,vUV).rgb;
  vec3 b=texture(uB0,vUV).rgb*.5+texture(uB1,vUV).rgb*.7+texture(uB2,vUV).rgb*.9+texture(uB3,vUV).rgb*1.1;
  c=aces((c+b*.85)*1.05); float v=smoothstep(1.25,.25,length((vUV-.5)*vec2(1.2,1.))); c*=mix(.45,1.,v);
  o=vec4(pow(c,vec3(1./2.2)),1.); }`);

const M_FLOOR = mesh([[0, 3, FP]], FP.length / 3);
const M_CHIP = mesh([[0, 3, CP], [1, 3, CN], [2, 1, CK]], CP.length / 3);
const M_TRACE = mesh([[0, 3, TP], [1, 4, TD], [2, 1, TL]], TP.length / 3);
const M_PTS = mesh([[0, 3, PP], [1, 4, PD]], PP.length / 3);
const M_BEAM = mesh([[0, 3, BP], [1, 4, BD]], BP.length / 3);
const EMPTY = gl.createVertexArray();
const HQ = []; [[-2.3, -2.3], [2.3, -2.3], [2.3, 2.3], [-2.3, -2.3], [2.3, 2.3], [-2.3, 2.3]].forEach(([x, z]) => HQ.push(x, 0, z));
const M_HUD = mesh([[0, 3, HQ]], 6);
// 글자 고리: 실제 숫자 한 줄을 띠에 이어 쓰고 고리에 감는다
const hc = document.createElement('canvas'); hc.width = 4096; hc.height = 96; const hx = hc.getContext('2d');
const hudTex = gl.createTexture();
function drawHud(text) {
  hx.fillStyle = '#000'; hx.fillRect(0, 0, 4096, 96); hx.fillStyle = '#fff'; hx.textBaseline = 'middle';
  hx.font = '600 50px "Avenir Next","Apple SD Gothic Neo","Helvetica Neue",sans-serif';
  const unit = text + '   ·   '; let x = 20;
  while (x < 4096) { hx.fillText(unit, x, 50); x += Math.max(200, hx.measureText(unit).width); }
  gl.bindTexture(gl.TEXTURE_2D, hudTex); gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, hc);
  gl.generateMipmap(gl.TEXTURE_2D); gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR);
}
drawHud('EIDIS CORE   ·   DECHIVE   ·   ONLINE');

// ───────── 상태
const N = traces.length, burst = new Float32Array(N).fill(-99), dir = new Float32Array(N).fill(1), col = new Float32Array(N * 3), shocks = [-99, -99, -99, -99];
let busy = 0, busyTarget = 0, flash = 0, shockI = 0, bootAt = performance.now() / 1000, booted = false;
const now = () => performance.now() / 1000;
const SW = 1920, SH = 1080;   // 무대 좌표 (chip/index.html 의 #stage)
const BOOT = 3.6;             // 켜짐: 바닥이 퍼지고 → 회로에 빛이 차례로 → 칩 글자 번쩍 → 패드·고리·먼지
const api = {
  traces, ends: traces.map(() => [0, 0]), center: [SW / 2, SH / 2], frameCbs: [], boot: 0,
  fire(i, d = 1, rgb = null) { i = ((i % N) + N) % N; burst[i] = now(); dir[i] = d;
    const c = rgb || [0, 0, 0]; col[i * 3] = c[0]; col[i * 3 + 1] = c[1]; col[i * 3 + 2] = c[2]; },
  shock() { shocks[shockI++ % 4] = now(); },
  burst() { for (let i = 0; i < N; i++) { burst[i] = now() + Math.random() * 0.15; dir[i] = 1; col.fill(0); } api.shock(); flash = 1; },
  busy(v) { busyTarget = v ? 1 : 0; },
  hud(text) { if (text && text !== api._hud) { api._hud = text; drawHud(text); } },
  reboot() { bootAt = now(); booted = false; },
  onFrame(cb) { api.frameCbs.push(cb); },
};

let W = 0, H = 0, scene, B = [];
function resize() {
  const r = cv.getBoundingClientRect(), dpr = Math.min(devicePixelRatio || 1, 1.5);
  const w = Math.max(320, Math.min(2880, Math.round(r.width * dpr))), h = Math.round(w * SH / SW);
  if (w === W && h === H) return; W = cv.width = w; H = cv.height = h;
  scene = target(W, H, true);
  B = [2, 4, 8, 16].map((d) => [target(Math.max(1, W / d | 0), Math.max(1, H / d | 0)), target(Math.max(1, W / d | 0), Math.max(1, H / d | 0))]);
}
function pass(p, dst, texs, set) {
  gl.bindFramebuffer(gl.FRAMEBUFFER, dst ? dst.f : null); gl.viewport(0, 0, dst ? dst.w : W, dst ? dst.h : H);
  gl.useProgram(p); texs.forEach((t, i) => { gl.activeTexture(gl.TEXTURE0 + i); gl.bindTexture(gl.TEXTURE_2D, t); });
  set && set(p); gl.bindVertexArray(EMPTY); gl.drawArrays(gl.TRIANGLES, 0, 3);
}
const toStage = (m, p) => { const [x, y] = project(m, p); return [(x * 0.5 + 0.5) * SW, (0.5 - y * 0.5) * SH]; };
const MIRROR = new Float32Array([1, 0, 0, 0, 0, -1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]);
const RINGS = [   // y, 안·바깥 반지름, 모양(0 눈금 · 1 글자 · 2 호), 도는 속도
  { y: 0.42, r0: 1.5, r1: 1.62, mode: 0, sp: 0.012 },
  { y: 0.66, r0: 1.74, r1: 1.98, mode: 1, sp: -0.006 },
  { y: 0.92, r0: 1.4, r1: 1.46, mode: 2, sp: 0.02 },
];
let rot = [0, 0, 0], lastT = now();

function u1(p, n, v) { gl.uniform1f(p.u[n], v); }
function objects(VPx, eye, t, boot, uH, mirror) {
  gl.enable(gl.DEPTH_TEST); gl.depthMask(true); gl.disable(gl.BLEND);
  gl.useProgram(P_CHIP); gl.uniformMatrix4fv(P_CHIP.u.uVP, false, VPx); gl.uniform3fv(P_CHIP.u.uEye, eye);
  u1(P_CHIP, 'uT', t); u1(P_CHIP, 'uBusy', busy); u1(P_CHIP, 'uFlash', flash); u1(P_CHIP, 'uBoot', boot);
  gl.activeTexture(gl.TEXTURE0); gl.bindTexture(gl.TEXTURE_2D, labelTex); gl.uniform1i(P_CHIP.u.uLabel, 0);
  gl.bindVertexArray(M_CHIP.v); gl.drawArrays(gl.TRIANGLES, 0, M_CHIP.n);

  gl.enable(gl.BLEND); gl.blendFunc(gl.ONE, gl.ONE); gl.depthMask(false);
  if (!mirror) {   // 회로는 바닥에 붙어 있어 비친 모습은 빼고 그린다
    gl.useProgram(P_TRACE); gl.uniformMatrix4fv(P_TRACE.u.uVP, false, VPx);
    u1(P_TRACE, 'uT', t); u1(P_TRACE, 'uBusy', busy); u1(P_TRACE, 'uBoot', boot);
    gl.uniform1fv(P_TRACE.u.uBurst, burst); gl.uniform1fv(P_TRACE.u.uDir, dir); gl.uniform3fv(P_TRACE.u.uCol, col);
    gl.bindVertexArray(M_TRACE.v); gl.drawArrays(gl.TRIANGLES, 0, M_TRACE.n);
  }
  gl.useProgram(P_BEAM); gl.uniformMatrix4fv(P_BEAM.u.uVP, false, VPx);
  u1(P_BEAM, 'uT', t); u1(P_BEAM, 'uBusy', busy); u1(P_BEAM, 'uFlash', flash); u1(P_BEAM, 'uBoot', boot);
  gl.bindVertexArray(M_BEAM.v); gl.drawArrays(gl.TRIANGLES, 0, M_BEAM.n);

  gl.useProgram(P_HUD); gl.uniformMatrix4fv(P_HUD.u.uVP, false, VPx);
  u1(P_HUD, 'uT', t); u1(P_HUD, 'uBusy', busy); u1(P_HUD, 'uBoot', boot); u1(P_HUD, 'uShow', mirror ? 0.5 : 1);
  gl.activeTexture(gl.TEXTURE0); gl.bindTexture(gl.TEXTURE_2D, hudTex); gl.uniform1i(P_HUD.u.uTx, 0);
  gl.bindVertexArray(M_HUD.v);
  RINGS.forEach((R, k) => { u1(P_HUD, 'uY', R.y); u1(P_HUD, 'uR0', R.r0); u1(P_HUD, 'uR1', R.r1); u1(P_HUD, 'uMode', R.mode); u1(P_HUD, 'uRot', rot[k]);
    gl.drawArrays(gl.TRIANGLES, 0, 6); });

  gl.useProgram(P_PTS); gl.uniformMatrix4fv(P_PTS.u.uVP, false, VPx);
  u1(P_PTS, 'uT', t); u1(P_PTS, 'uBusy', busy); u1(P_PTS, 'uH', uH); u1(P_PTS, 'uBoot', boot);
  gl.bindVertexArray(M_PTS.v); gl.drawArrays(gl.POINTS, 0, M_PTS.n);
}

const ease = (x) => 1 - Math.pow(1 - x, 3);
function frame() {
  if (document.hidden) { requestAnimationFrame(frame); return; }
  resize();
  const t = now(), tt = t - bootAt, dt = Math.min(0.1, t - lastT); lastT = t;
  const boot = Math.min(1, tt / BOOT); api.boot = boot;
  if (!booted && boot >= 0.97) { booted = true; api.shock(); flash = 1; }
  busy += (busyTarget - busy) * 0.03; flash *= 0.94;
  RINGS.forEach((R, k) => { rot[k] += R.sp * dt * (1 + busy * 2.5); });
  // 앱 카메라: 켜질 땐 멀리서 다가오고, 그 뒤엔 작게 숨 쉰다 (패드·카드가 따라다님)
  const az = 0.13 * Math.sin(tt * 0.05) + (1 - ease(boot)) * 0.35, el = 0.56 + 0.025 * Math.sin(tt * 0.04) + (1 - ease(boot)) * 0.2;
  const r = 8.6 + 0.25 * Math.sin(tt * 0.045) - busy * 0.3 + (1 - ease(boot)) * 5;
  const eye = [r * Math.cos(el) * Math.sin(az), r * Math.sin(el), r * Math.cos(el) * Math.cos(az)];
  const VP = mul(persp(0.62, SW / SH, 0.1, 120), look(eye, [0, 0.0, 0.2], [0, 1, 0]));
  const uH = H * 0.5 / Math.tan(0.31);
  traces.forEach((pts, i) => { const e = pts[pts.length - 1]; api.ends[i] = toStage(VP, [e[0], 0, e[1]]); });
  api.center = toStage(VP, [0, 0.3, 0]);

  gl.bindFramebuffer(gl.FRAMEBUFFER, scene.f); gl.viewport(0, 0, W, H);
  gl.clearColor(0, 0, 0, 1); gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
  // 1) 유리 바닥에 비친 모습 (위아래 뒤집어 먼저 그림)
  objects(mul(VP, MIRROR), [eye[0], -eye[1], eye[2]], t, boot, uH, true);
  // 2) 바닥: 비친 모습 위에 반투명으로
  gl.enable(gl.DEPTH_TEST); gl.depthMask(true); gl.enable(gl.BLEND); gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
  gl.useProgram(P_FLOOR); gl.uniformMatrix4fv(P_FLOOR.u.uVP, false, VP); gl.uniform3fv(P_FLOOR.u.uEye, eye);
  u1(P_FLOOR, 'uT', t); u1(P_FLOOR, 'uBusy', busy); u1(P_FLOOR, 'uBoot', boot); gl.uniform4fv(P_FLOOR.u.uShock, shocks);
  gl.bindVertexArray(M_FLOOR.v); gl.drawArrays(gl.TRIANGLES, 0, M_FLOOR.n);
  // 3) 진짜 물체
  objects(VP, eye, t, boot, uH, false);

  gl.disable(gl.BLEND); gl.disable(gl.DEPTH_TEST); gl.depthMask(true);
  pass(P_BRIGHT, B[0][0], [scene.t], (p) => { gl.uniform1i(p.u.uS, 0); gl.uniform2f(p.u.uPx, 1 / W, 1 / H); });
  for (let l = 0; l < 4; l++) {
    if (l) pass(P_COPY, B[l][0], [B[l - 1][0].t], (p) => gl.uniform1i(p.u.uS, 0));
    const [a, b] = B[l];
    pass(P_BLUR, b, [a.t], (p) => { gl.uniform1i(p.u.uS, 0); gl.uniform2f(p.u.uD, 1 / a.w, 0); });
    pass(P_BLUR, a, [b.t], (p) => { gl.uniform1i(p.u.uS, 0); gl.uniform2f(p.u.uD, 0, 1 / a.h); });
  }
  pass(P_COMP, null, [scene.t, B[0][0].t, B[1][0].t, B[2][0].t, B[3][0].t], (p) => {
    ['uS', 'uB0', 'uB1', 'uB2', 'uB3'].forEach((n, i) => gl.uniform1i(p.u[n], i)); });
  api.frameCbs.forEach((cb) => cb(api));
  requestAnimationFrame(frame);
}
requestAnimationFrame(frame);
return api;
};
