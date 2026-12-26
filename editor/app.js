C.FX2 = C.FX1;
const M = ['WAH','FX1','FX2','DS','AMP','CAB','EQ','MOD','DLY','REV'];
/* Every visible text comes from the files in lang/, through L(key, values). H() is the same, safe to use inside HTML. */
let lang = [window.tankLanguage, (() => { try { return localStorage.getItem('tank-pro-language'); } catch (e) { return null; } })(), FIRST].find(x => Object.hasOwn(TEXTS, x || ''));
const L = (k, ...a) => (TEXTS[lang][k] ?? k).replace(/\{(\d)\}/g, (_, i) => a[i]), H = (k) => esc(L(k));
const LABEL = []; const labels = () => M.forEach((m, i) => { LABEL[i] = L('block.' + m); }); labels();
const LONG = ['MODE CTRL','PEDAL SWITCH','DLY FREEZE','KILL SWITCH','PRESET+1','PRESET-1','PRESET+4','PRESET-4','VOL+5','VOL-5','BPM+1','BPM-1','LOOP','DRUM','DRUM-1','DRUM+1','BYPASS','MUTE','PATCH SAVE','NONE','LOOP STOP'];
const SHORT = LONG.slice(0,12).concat(['MOD TAP','DLY TAP','DRUM TAP','BPM TAP'], LONG.slice(12));
const SIZE = 0x184, COUNT = 120, CHUNK = 1015;
/* Offsets within a preset */
const VOL = 0x14, BPM = 0x16, ORDER = 0x22, ON = 0x2C, TYPE = 0x36, VALS = 0x40, EXP = 0x130, KNOB = 0x140, FEET = 0x14A, TAIL = 0x16A;
const EDIT = 0x10000000, SELECT = 0xE0000000, COMMIT = 0xF0000000;
/* Two general settings of the pedal that have no controller of their own; known for firmware 40 */
const DRUM_VOL = 0x20000016, DRUM_BPM = 0x20000018;
/* What the free controllers 50-99 do: three bytes each, block, model and setting. Three zeros means not set. */
const USER_CC = 0x2000003E;
/* Model memory: start, distance and number of slots; bank for storing; number for previewing */
const SLOTS = { AMP: { base: 0x5A000, step: 0x3000, n: 90, bank: 0, hear: 1 }, CAB: { base: 0x168000, step: 0x2000, n: 90, bank: 1, hear: 2 } };
const NAM_SIZE = 7836, CAB_SIZE = 6164, FILES = { NAM: NAM_SIZE, CAB: CAB_SIZE, AM4: 0x1F00, AM3: 0x1880 };

/* ---------- Messages to and from the pedal ---------- */
function frame(cmd, payload) {
  const n = payload.length; let sum = 0; for (const b of payload) sum += b;
  return Uint8Array.from([0x00,0x59,cmd,n&255,n>>8&255,n>>16&255,...payload,~sum&255]);
}
function pack(bytes) {
  const out = [0xF0]; let acc = 0, n = 0;
  for (const b of bytes) { acc |= b << n; n += 8; while (n >= 7) { out.push(acc & 0x7F); acc >>= 7; n -= 7; } }
  if (n) out.push(acc & 0x7F);
  out.push(0xF7); return out;
}
function unpack(msg) {
  const out = []; let acc = 0, n = 0;
  for (let i = 1; i < msg.length - 1; i++) { acc |= msg[i] << n; n += 7; if (n >= 8) { out.push(acc & 255); acc >>= 8; n -= 8; } }
  return Uint8Array.from(out);
}
function parse(f) {
  if (f.length < 7 || f[0] !== 0 || f[1] !== 0x59) return null;
  const n = f[3] | f[4] << 8 | f[5] << 16; if (n + 7 !== f.length) return null;
  const p = f.slice(6, 6 + n); let sum = 0; for (const b of p) sum += b;
  return (~sum & 255) === f[6 + n] ? { cmd: f[2], p } : null;
}
const READS = { presets:[4,0,SIZE*COUNT], global:[4,0x20000000,0xEE], CAB:[5,0x80000000,1260], AMP:[5,0x90000000,1260], DS:[5,0xA0000000,420] };
const tag = (b) => String.fromCharCode(...b.slice(0, 4)).replace(/\0.*$/s, '');
const isOrder = (o) => o.length === 10 && [...o].sort((x, y) => x - y).every((x, i) => x === i);
function recordProblem(b) {
  if (b.length !== SIZE) return L('bad.length');
  const z = b.indexOf(0), n = z < 0 ? 99 : z;
  if (n < 1 || n > 16 || b.slice(0, n).some(c => c < 32 || c > 126) || b[16]) return L('bad.name');
  if (tag(b.slice(0x16C, 0x170)) !== 'NGD4') return L('bad.format');
  if (!isOrder(b.slice(ORDER, ORDER + 10)) || b.slice(ON, ON + 10).some(x => x > 1)) return L('bad.chain');
  const v = view(b), vol = v.getUint16(VOL, true), bpm = v.getUint16(BPM, true);
  return vol > 100 || bpm < 40 || bpm > 240 ? L('bad.range') : null;
}
/* Everything this app may send to the pedal. Anything else is refused. */
function mayWrite(area, off, d) {
  const n = d.length;
  if (area === 4) {
    if (off < SIZE*COUNT) return off % SIZE === 0 && !recordProblem(d);
    if (off >= SELECT && off < SELECT + COUNT) return n === 1 && d[0] === 1;
    if (off === COMMIT) return n === 0;
    if (off === DRUM_VOL) return n === 1 && d[0] <= 100;
    if (off >= USER_CC && off < USER_CC + 150) return n === 3 && (off - USER_CC) % 3 === 0 && d[0] < 10 && d[1] < C[M[d[0]]].length && d[2] < pars(d[0], d[1]).length;
    if (off === DRUM_BPM) return n === 1 && d[0] >= 40 && d[0] <= 240;
    const o = off - EDIT;
    if (o === VOL) return n === 2 && (d[0] | d[1] << 8) <= 100;
    if (o === BPM) return n === 2 && (d[0] | d[1] << 8) >= 40 && (d[0] | d[1] << 8) <= 240;
    if (o === ORDER) return isOrder(d);
    if (o >= ON && o < ON + 10) return n === 1 && d[0] <= 1;
    if (o >= TYPE && o < TYPE + 10) return n === 1 && d[0] < C[M[o - TYPE]].length;
    return o >= VALS && o < EXP && o % 2 === 0 && n === 2;
  }
  if (area === 5) {
    if (off < 0x1F00) return n > 0 && n <= CHUNK && off % CHUNK === 0 && off + n <= 0x1F00;
    if (off === 0xA0000000) return n === 1 && (d[0] === 1 || d[0] === 2);
    const s = off - 0xF0000000; return n === 1 && d[0] === 0 && ((s >= 0 && s < 90) || (s >= 0x100 && s < 0x100 + 90));
  }
  return false;
}
/* The controllers this app may send: 11-13 drums, 15-24 looper, 40 and 41 their screens on the pedal, 42 the tuner. */
const mayControl = (n, v) => n === 11 ? Number.isInteger(v) && v >= 0 && v < 100 : n === 18 || n === 19 ? Number.isInteger(v) && v >= 0 && v < 128 : n === 20 ? [0, 32, 64, 96].includes(v) : [15, 16, 17].includes(n) ? v === 127 : [12, 13, 22, 23, 24, 40, 41, 42].includes(n) && (v === 0 || v === 127);
class Pedal {
  constructor(input, output) {
    this.in = input; this.out = output; this.queue = Promise.resolve(); this.wait = null; this.closed = false;
    input.onmidimessage = (e) => { const d = e.data; if (!this.wait || d[0] !== 0xF0 || d[d.length-1] !== 0xF7) return; const r = parse(unpack(d)); if (r) this.wait(r); };
  }
  ask(cmd, payload, match, ms = 1500) {
    const run = () => new Promise((ok, no) => {
      if (this.closed) return no(new Error(L('err.closed')));
      const t = setTimeout(() => { this.wait = null; no(new Error(L('err.silent'))); }, ms);
      this.wait = (r) => { const v = match(r); if (v === undefined) return; clearTimeout(t); this.wait = null; v instanceof Error ? no(v) : ok(v); };
      try { this.out.send(pack(frame(cmd, payload))); } catch (e) { clearTimeout(t); this.wait = null; no(e); }
    });
    const p = this.queue.then(run, run); this.queue = p.catch(() => {}); return p;
  }
  static head(area, off, n) { return [area, off&255, off>>>8&255, off>>>16&255, off>>>24&255, n&255, n>>8&255, n>>16&255]; }
  async again(fn) { for (let t = 0; ; t++) try { return await fn(); } catch (e) { if (t === 2 || this.closed) throw e; } }
  identify() { return this.again(() => this.ask(0x11, [], (r) => r.cmd === 0x11 ? String.fromCharCode(...r.p).replace(/\0.*$/s, '') : undefined)); }
  part(area, off, count) {
    const h = Pedal.head(area, off, count);
    return this.ask(0x23, h, (r) => {
      if (r.cmd === 0 && r.p.length === 1 && r.p[0] === 1) return new Error(L('err.refuseRead'));
      if (r.cmd !== 0x23 || r.p.length !== count + 8 || h.some((b, i) => r.p[i] !== b)) return undefined;
      return r.p.slice(8);
    });
  }
  async readAt(area, base, size, step) {
    const buf = new Uint8Array(size);
    for (let at = 0; at < size;) { const n = Math.min(CHUNK, size - at), a = at; buf.set(await this.again(() => this.part(area, base + a, n)), at); at += n; if (step) step(at / size); }
    return buf;
  }
  read(name, step) { return this.readAt(...READS[name], step); }
  async write(area, off, data, ms = 3000) {
    if (!mayWrite(area, off, data)) throw new Error(L('err.blocked'));
    return this.ask(0x22, [...Pedal.head(area, off, data.length), ...data], (r) => r.cmd !== 0 || r.p.length !== 1 ? undefined : r.p[0] === 0 ? true : new Error(L('err.refuseWrite')), ms);
  }
  /* Drums and looper listen to normal MIDI controllers. The pedal does not answer those. */
  cc(n, v) {
    if (!mayControl(n, v)) return Promise.reject(new Error(L('err.blocked')));
    const run = async () => { if (this.closed) throw new Error(L('err.closed')); this.out.send([0xB0, n, v]); await sleep(20); };
    const p = this.queue.then(run, run); this.queue = p.catch(() => {}); return p;
  }
  close() { this.closed = true; this.in.onmidimessage = null; }
}

/* ---------- Converting files ---------- */
function wavSamples(buf) {
  const v = new DataView(buf), four = (o) => String.fromCharCode(v.getUint8(o), v.getUint8(o+1), v.getUint8(o+2), v.getUint8(o+3));
  if (buf.byteLength < 44 || four(0) !== 'RIFF' || four(8) !== 'WAVE') throw new Error(L('wav.no'));
  let fmt = null, at = 0, len = 0;
  for (let o = 12; o + 8 <= buf.byteLength;) { const id = four(o), n = v.getUint32(o + 4, true); if (id === 'fmt ') { let kind = v.getUint16(o + 8, true); if (kind === 0xFFFE && n >= 26) kind = v.getUint16(o + 32, true); fmt = { kind, ch: v.getUint16(o + 10, true), rate: v.getUint32(o + 12, true), bits: v.getUint16(o + 22, true) }; } else if (id === 'data') { at = o + 8; len = Math.min(n, buf.byteLength - at); break; } o += 8 + n + (n & 1); }
  const get = fmt && ({ '1/16': (o) => v.getInt16(o, true) / 32768, '1/24': (o) => (v.getUint8(o) | v.getUint8(o+1) << 8 | v.getInt8(o+2) << 16) / 8388608, '1/32': (o) => v.getInt32(o, true) / 2147483648, '3/32': (o) => v.getFloat32(o, true) })[fmt.kind + '/' + fmt.bits];
  if (!get || !fmt.ch || !len) throw new Error(L('wav.kind'));
  if (fmt.rate < 8000 || fmt.rate > 192000) throw new Error(L('wav.rate'));
  const w = fmt.bits / 8 * fmt.ch, x = []; for (let i = 0; i < Math.min(Math.floor(len / w), 20000); i++) x.push(get(at + i * w));
  return { x, rate: fmt.rate, stereo: fmt.ch > 1 };
}
/* To 44.1 kHz with a sinc filter; the level of the IR stays the same. */
function to44(x, rate) {
  if (rate === 44100) return x.slice(0, 2048);
  const step = rate / 44100, cut = Math.min(1, 1 / step), half = 32 / cut, out = [];
  for (let n = 0; n < Math.min(2048, Math.ceil(x.length / step)); n++) {
    const t = n * step; let s = 0;
    for (let k = Math.max(0, Math.ceil(t - half)); k <= Math.min(x.length - 1, Math.floor(t + half)); k++) { const d = t - k, a = Math.PI * cut * d; s += x[k] * cut * (a ? Math.sin(a) / a : 1) * (.42 + .5 * Math.cos(Math.PI * d / half) + .08 * Math.cos(2 * Math.PI * d / half)); }
    out.push(s * step);
  }
  return out;
}
function putName(b, name) { for (let i = 0; i < 14; i++) b[4 + i] = i < Math.min(13, name.length) ? name.charCodeAt(i) : 0; return b; }
function cabBuffer(x) {
  if (!x.some(s => Math.abs(s) > 1e-6)) throw new Error(L('wav.silent'));
  const b = new Uint8Array(CAB_SIZE); b.set([67,65,66,0]); b[18] = 1; b[19] = 0x32;
  x.slice(0, 2048).forEach((s, i) => { const v = Math.max(-8388608, Math.min(8388607, Math.round(s * 8388608))); b[20+i*3] = v & 255; b[21+i*3] = v >> 8 & 255; b[22+i*3] = v >> 16 & 255; });
  return b;
}
/* NAM A2 to the form the pedal stores: weights reordered, with the initial state for silence. */
function namBuffer(nam) {
  const no = () => new Error(L('nam.a1'));
  const K = [...Array(14).fill(6),15,15,...Array(7).fill(6)], D = [1,3,7,17,41,101,239], DD = [...D,...D,1,13,...D], F = Math.fround;
  let w; try { const m = nam.config.submodels[0].model, l = m.config.layers[0]; if (nam.architecture !== 'SlimmableContainer' || l.kernel_sizes.join() !== K.join() || l.dilations.join() !== DD.join() || l.channels !== 3 || l.head.kernel_size !== 16 || m.weights.length !== 1871) throw 0; w = m.weights.map(x => F(x)); if (w.some(x => !Number.isFinite(x))) throw 0; } catch (e) { throw no(); }
  const out = []; let at = 0;
  const matrix = (r, c, k) => { const m = w.slice(at, at += r*c*k); for (let j = 0; j < k; j++) for (let i = 0; i < c; i++) for (let o = 0; o < r; o++) out.push(m[o*c*k + i*k + j]); return m; };
  const vector = (n) => { const v = w.slice(at, at += n); out.push(...v); return v; };
  matrix(3, 1, 1); let x = [0,0,0], sum = [0,0,0]; const state = [], T = [0,1,2];
  for (const k of K) {
    const conv = matrix(3, 3, k), bias = vector(3); vector(3); const mix = matrix(3, 3, 1), mb = vector(3); state.push(...x);
    const a = T.map(o => { let s = 0; for (const i of T) for (let j = 0; j < k; j++) s += conv[o*3*k + i*k + j] * x[i]; const z = F(s + bias[o]); return z > 0 ? z : F(.01 * z); });
    sum = sum.map((s, i) => F(s + a[i])); x = x.map((v, o) => { let s = 0; for (const i of T) s += mix[o*3 + i] * a[i]; return F(v + s + mb[o]); });
  }
  matrix(1, 3, 16); vector(2);
  const b = new Uint8Array(NAM_SIZE), v = new DataView(b.buffer); b.set([78,65,77,0]); b.set([0x64,0x64,0x3C,0x1E], 18);
  let o = 24; for (const f of [150,-20,20,425,-15,15,1800,-10,10,...out]) { v.setFloat32(o, f, true); o += 4; }
  b.set([66,69,78,68], o); o += 4; for (const f of [...state, ...sum]) { v.setFloat32(o, f, true); o += 4; }
  return b;
}

/* ---------- Reading data from a preset ---------- */
const view = (b) => new DataView(b.buffer, b.byteOffset, b.length);
const text = (b) => { let s = ''; for (const c of b) { if (!c) break; s += c >= 32 && c < 127 ? String.fromCharCode(c) : '?'; } return s; };
const clean = (s, n) => s.replace(/[^\x20-\x7e]/g, '').slice(0, n);
const le16 = (v) => Uint8Array.of(v & 255, v >> 8 & 255);
function decode(b) {
  const v = view(b), order = [...b.slice(ORDER, ORDER + 10)], good = isOrder(order) && tag(b.slice(0x16C, 0x170)) === 'NGD4';
  return { good, name: text(b.slice(0, 16)), vol: v.getUint16(VOL, true), bpm: v.getUint16(BPM, true), order: isOrder(order) ? order : M.map((_, i) => i),
    on: [...b.slice(ON, ON + 10)].map(Boolean), type: [...b.slice(TYPE, TYPE + 10)], vals: M.map((_, m) => Array.from({ length: 12 }, (_, k) => v.getInt16(VALS + m*24 + k*2, true))),
    s: [0,1,2,3].map(i => v.getUint32(FEET + i*4, true)), g: [4,5,6,7].map(i => v.getUint32(FEET + i*4, true)),
    knobs: [0,1,2].map(i => [...b.slice(KNOB + i*3, KNOB + i*3 + 3)]), exp: [0,1].map(i => ({ to: b[EXP+i*8], set: b[EXP+i*8+2], min: v.getInt16(EXP+i*8+4, true), max: v.getInt16(EXP+i*8+6, true) })) };
}
const names = (b) => Array.from({ length: b.length / 14 | 0 }, (_, i) => text(b.slice(i*14, i*14 + 14)));

/* ---------- State ---------- */
const S = { data: null, i: 0, cur: null, over: new Map(), hist: [], cmp: null, block: 4, tab: 'sound', kind: 'AMP', slot: 0, q: '', mq: '', lq: '', to: 1, next: null, lock: false, rev: 0, slotUndo: null, backed: false, imp: null, restore: null, sure: false, view: null, met: 0, tempo: false, back: null, gl: new Uint8Array(16), glAt: 0, dq: '', clear: false, tuner: null, um: new Uint8Array(150), cc: 0, part: 'pedal', learn: '', screen: 0 };
let pedal = null, access = null, timer = 0;
const pend = new Map(); let pumping = null;
const $ = (id) => document.getElementById(id);
const esc = (s) => String(s).replace(/[&<>"']/g, (c) => '&#' + c.charCodeAt(0) + ';');
const num = (i) => (i >> 2) + 1 + 'ABCD'[i % 4];
const say = (t) => { $('msg').textContent = t; };
const sleep = (ms) => new Promise(r => setTimeout(r, ms));
const stored = (i) => S.data.raw.presets.slice(i*SIZE, (i+1)*SIZE);
const same = (a, b) => a.length === b.length && a.every((x, i) => x === b[i]);
function shown() { const b = S.cur.slice(); for (const [o, x] of S.over) b[o] = x; return b; }
const preset = (i) => i === S.i ? S.now : S.data.presets[i];
/* Only fields you can see count as a change. */
function differs(a, b) {
  for (let o = 0; o < TAIL; o++) { if (a[o] === b[o]) continue; if (o < VALS || o >= EXP) { if (o >= 0x18 && o < ORDER) continue; return true; } const m = (o - VALS) / 24 | 0, k = (o - VALS) % 24 >> 1; if (k < pars(m, a[TYPE + m]).length) return true; }
  return false;
}
const dirty = () => !S.cmp && differs(shown(), stored(S.i));
const canWrite = () => !pedal || ['38','40'].includes(S.data.fw);
function refresh() { S.now = decode(shown()); S.met |= onBits(S.now); }
function modelName(code, t) {
  if (t === 254) return 'Snap Shot'; if (t === 255) return L('model.host');
  const list = S.data.names[code], std = C[code][t] && C[code][t][0];
  if (list && t < list.length) return list[t] ? (std && std.startsWith(list[t]) ? std : list[t]) : L('model.empty');
  return std || L('model.unknown', t + 1);
}
function pars(m, t) {
  const c = C[M[m]], x = c[t] || (m === 3 || m === 4 || m === 5 ? c[0] : null);
  return x ? P[x[1]] : Array.from({ length: 6 }, (_, k) => [L('value.n', k + 1), 0, 100, 0]);
}
const isEq = (m, p) => m === 6 && p[1] === -24 && p[2] === 24;
function show(m, p, v) {
  const n = p[0];
  if (isEq(m, p)) return (v > 0 ? '+' : '') + (v / 2).toFixed(1).replace('.', L('decimal')) + ' dB';
  if (n === 'Detect') return ['Input','PreGate'][v] || v; if (n === 'Sync') return v ? L('on') : L('off'); if (n === 'Stage') return ['A','B'][v] || v;
  if (n === 'Time') return v + ' ms'; if (n === 'LCut') return v + ' Hz'; if (n === 'HCut') return (v / 10).toFixed(1).replace('.', L('decimal')) + ' kHz';
  return v;
}
const frac = (p, v) => Math.max(0, Math.min(1, (v - p[1]) / (p[2] - p[1] || 1)));

/* ---------- Pedals on the board ---------- */
/* A choice per preset { n: name of the preset, m: one bit per block }, kept on this computer. The pedal does not know about it.
   Whatever is on is always visible, so a hidden block never sounds. Without a choice you see what is on in the saved preset.
   S.view belongs to a preset that was just opened from a file; S.met remembers what has been on since loading. */
const onBits = (d) => d.on.reduce((s, x, m) => s | (x ? 1 << m : 0), 0);
const viewOf = (i) => { const v = S.data.views[i]; return v && v.n === S.data.presets[i].name ? v.m : null; };
const inView = () => { const own = (S.cmp ? null : S.view) ?? viewOf(S.i) ?? onBits(S.data.presets[S.i]); return own | onBits(S.now) | S.met || 1 << 4; };
const visible = (m) => !!(inView() >> m & 1);
const seen = () => S.now.order.filter(visible);
const goodViews = (l) => Array.from({ length: COUNT }, (_, i) => { const v = Array.isArray(l) ? l[i] : null; return v && typeof v.n === 'string' && Number.isInteger(v.m) && v.m > 0 && v.m < 1024 ? { n: v.n, m: v.m } : null; });
async function keptViews() { try { const t = window.tankApp ? await tankApp.kept() : localStorage.getItem('tank-pro-pedalen'); return goodViews(t ? JSON.parse(t) : null); } catch (e) { return goodViews(null); } }
async function keepViews() { if (!pedal && !S.data.lost) return; const t = JSON.stringify(S.data.views); try { if (window.tankApp) await tankApp.keep(t); else localStorage.setItem('tank-pro-pedalen', t); } catch (e) { say(L('keep.failed')); } }
function setView(m) { if (S.view != null) S.view = m; else { S.data.views[S.i] = { n: S.data.presets[S.i].name, m }; keepViews(); } }
function reveals(m) { setView(inView() | 1 << m); S.block = m; S.mq = ''; }
function hide(m) {
  if (S.cmp) return say(L('cmp.first'));
  const left = inView() & ~(1 << m); if (!left) return say(L('view.last'));
  const was = S.now.on[m]; if (was && !change([[ON + m, [0]]])) return;
  S.met &= ~(1 << m); setView(left);
  say(was ? L('hide.off', LABEL[m]) : L('hide.done', LABEL[m], num(S.i)));
}
function toggle(m) { const v = inView(); if (change([[ON + m, [S.now.on[m] ? 0 : 1]]])) setView(v | 1 << m); }

/* ---------- Editing ---------- */
const isLive = (o) => (o >= VOL && o < BPM) || (o >= ORDER && o < EXP);
/* The tempo is sent right away too, but it stays in S.over until the pedal reports it back. If the pedal does not take it, saving still does. */
async function sendBpm(d) { try { await pedal.write(4, EDIT + BPM, d); } catch (e) { if (!pedal || pedal.closed) throw e; } }
function settle(b) { if (S.over.has(BPM) && S.over.get(BPM) === b[BPM] && (S.over.get(BPM + 1) ?? b[BPM + 1]) === b[BPM + 1]) { S.cur.set(b.slice(BPM, BPM + 2), BPM); S.over.delete(BPM); S.over.delete(BPM + 1); } }
/* Single changes go to the pedal one by one; only the last position of each knob counts. */
function flush() {
  if (!pedal) { pend.clear(); return Promise.resolve(); }
  if (!pend.size && !pumping) return Promise.resolve();
  return pumping = pumping || (async () => {
    try { while (pend.size && pedal) { const [o, d] = pend.entries().next().value; pend.delete(o); if (o === BPM) await sendBpm(d); else await pedal.write(4, EDIT + o, d); } }
    catch (e) { pend.clear(); say(L('change.lost', e.message)); }
    finally { pumping = null; }
  })();
}
function allowed() {
  if (S.lock) return false;
  if (S.cmp) { say(L('cmp.first')); return false; }
  if (!canWrite()) { say(L('fw.readonly', S.data.fw)); return false; }
  if (!S.now.good) { say(L('preset.locked')); return false; }
  return true;
}
function remember() { S.hist.push({ b: shown(), view: S.view }); if (S.hist.length > 100) S.hist.shift(); }
/* parts: [offset, bytes]. Live fields sound right away, the rest is sent when saving. */
function change(parts, keep) {
  if (!allowed()) return false;
  if (!keep) remember();
  for (const [o, d] of parts) if (isLive(o)) { S.cur.set(d, o); pend.set(o, Uint8Array.from(d)); } else { d.forEach((x, k) => S.over.set(o + k, x)); if (o === BPM) pend.set(o, Uint8Array.from(d)); }
  if (parts.some(([o]) => o >= ON && o < EXP)) { if (S.tempo) followSoon(); }
  S.rev++; S.touched = performance.now(); refresh(); flush(); return true;
}
const setVal = (m, k, v, keep) => { if (k === beats(m)) S.tempo = false; return change([[VALS + m*24 + k*2, le16(v)]], keep); };
/* The pedal shows the page of whatever is written. Writing a value it already has changes nothing in the sound, but does open that page. */
const canShow = () => !!pedal && !S.lock && S.now.good && canWrite();
function showOnPedal(m) {
  if (!canShow()) return; const l = pars(m, S.now.type[m]), k = Math.max(0, l.findIndex(p => !/^(Time|Speed|Rate|Sync|S-Bpm)$/.test(p[0]))), o = l.length ? VALS + m*24 + k*2 : ON + m;
  if (!pend.has(o)) pend.set(o, S.cur.slice(o, o + (l.length ? 2 : 1))); flush();
}
async function resync() { if (pedal) { S.cur = await pedal.readAt(4, EDIT, SIZE); settle(S.cur); S.rev++; refresh(); } }
/* Puts a complete version in the editor and on the pedal, without saving. */
async function apply(target, view = null) {
  S.over.clear(); target.forEach((x, o) => { if (o < TAIL && !isLive(o) && x !== S.cur[o]) S.over.set(o, x); });
  const live = (from) => {
    const types = [], rest = [];
    for (let m = 0; m < 10; m++) { if (from[TYPE+m] !== target[TYPE+m] && target[TYPE+m] < C[M[m]].length) types.push([TYPE+m, target.slice(TYPE+m, TYPE+m+1)]); if (from[ON+m] !== target[ON+m]) rest.push([ON+m, target.slice(ON+m, ON+m+1)]); }
    for (let o = VALS; o < EXP; o += 2) if (from[o] !== target[o] || from[o+1] !== target[o+1]) rest.push([o, target.slice(o, o+2)]);
    if (!same(from.slice(ORDER, ORDER+10), target.slice(ORDER, ORDER+10))) rest.push([ORDER, target.slice(ORDER, ORDER+10)]);
    if (!same(from.slice(VOL, VOL+2), target.slice(VOL, VOL+2))) rest.push([VOL, target.slice(VOL, VOL+2)]);
    if (!same(from.slice(BPM, BPM+2), target.slice(BPM, BPM+2))) rest.push([BPM, target.slice(BPM, BPM+2)]);
    return [types, rest];
  };
  if (pedal) {
    await flush();
    /* A new model sets its own values, so first the models and then the rest, until it matches. */
    for (let round = 0; round < 4; round++) {
      const [types, rest] = live(S.cur); if (!types.length && !rest.length) break;
      for (const [o, d] of types.length ? types : rest) await (o === BPM ? sendBpm(d) : pedal.write(4, EDIT + o, d));
      if (types.length) await sleep(150); await resync();
    }
  } else for (const list of live(S.cur)) for (const [o, d] of list) S.cur.set(d, o);
  S.view = view; S.met = 0; S.rev++; refresh(); S.tempo = !S.cmp && S.now.bpm !== S.data.presets[S.i].bpm;
  /* If this turns a hidden block on again, it joins the choice again. */
  const own = S.cmp ? null : S.view ?? viewOf(S.i); if (own != null && onBits(S.now) & ~own) setView(own | onBits(S.now));
}
async function job(label, fn) {
  if (S.lock) return; S.lock = true; progress(label, 0);
  try { await flush(); return await fn((f, t) => progress(t || label, f)); }
  catch (e) { say(e.message); if (pedal) await resync().catch(() => {}); return false; }
  finally { S.lock = false; $('jobbox').hidden = true; $('view').inert = document.querySelector('aside').inert = false; if (S.data) draw(); }
}
function progress(t, f) { $('jobbox').hidden = false; $('jobtext').textContent = t; $('jobprog').value = f; $('view').inert = document.querySelector('aside').inert = true; }
function setType(m, t) {
  if (!allowed() || S.now.type[m] === t) return; remember();
  if (!pedal) { const b = [[TYPE + m, [t]], ...pars(m, t).map((p, k) => [VALS + m*24 + k*2, le16(p[0] === 'S-Bpm' ? S.now.bpm : p[3])])]; change(b, true); return draw(); }
  return job(L('job.model'), async () => { await pedal.write(4, EDIT + TYPE + m, Uint8Array.of(t)); for (let n = 0; n < 6; n++) { await sleep(120); await resync(); if (S.cur[TYPE+m] === t) break; } if (S.cur[TYPE+m] !== t) throw new Error(L('model.refused')); say(L('model.now', LABEL[m], modelName(M[m], t))); });
}
/* Only the preset tempo is sent while you turn. The pedal shows the page of whatever is written, so sending the tempo of the
   effects along makes its screen jump between Home and that effect. Synced effects follow once, after you let go. */
const beats = (m) => pars(m, S.now.type[m]).findIndex(p => p[0] === 'S-Bpm');
const synced = (m) => { const k = pars(m, S.now.type[m]).findIndex(p => p[0] === 'Sync'); return beats(m) >= 0 && S.now.on[m] && k >= 0 && S.now.vals[m][k]; };
let follow = 0;
function setBpm(v, keep) { if (!change([[BPM, le16(v)]], keep)) return false; S.tempo = true; followSoon(); return true; }
function followSoon() { clearTimeout(follow); follow = setTimeout(followTempo, taps.length && performance.now() - taps.at(-1) < 1700 ? 1700 : 500); }
async function followTempo() {
  if (!S.tempo || S.cmp || !S.data) return; if (held || pressing || S.lock || pumping || pend.size) return followSoon();
  const rev = S.rev, i = S.i; try { if (pedal) { const b = await pedal.part(4, EDIT, SIZE); if (i !== S.i || !S.tempo) return; if (rev !== S.rev || held || S.lock) return followSoon(); settle(b); S.cur = b; refresh(); } } catch (e) { return; }
  const bpm = S.now.bpm, parts = []; for (let m = 0; m < 10; m++) if (synced(m) && S.now.vals[m][beats(m)] !== bpm) parts.push([VALS + m*24 + beats(m)*2, le16(bpm)]);
  if (parts.length && allowed()) { change(parts, true); pend.set(BPM, le16(bpm)); flush(); } // the tempo last, so the pedal ends on Home
  /* Drums with Sync on: if the pedal did not pass the tempo on to them, do that here. */
  if (pedal && S.data.fw === '40') { await readPlay().catch(() => {}); if (S.gl[15] && S.tempo && !held && S.now.bpm === bpm && (S.gl[10] | S.gl[11] << 8) !== bpm) drumSetting(DRUM_BPM, bpm); }
  draw();
}
/* Saving gives every effect the tempo of the preset, as the pedal does itself. */
function withTempo(b) { if (S.tempo) for (let m = 0; m < 10; m++) if (beats(m) >= 0) b.set(b.slice(BPM, BPM + 2), VALS + m*24 + beats(m)*2); return b; }
function move(from, to) { if (to < 0 || to > 9 || from === to) return; const o = S.now.order.slice(); o.splice(to, 0, o.splice(from, 1)[0]); if (change([[ORDER, o]])) draw(); }
/* To the other side of the next visible block; hidden blocks are skipped. */
function beside(step) { const l = seen(), n = l[l.indexOf(S.block) + step]; if (n != null) move(S.now.order.indexOf(S.block), S.now.order.indexOf(n)); }
let taps = [];
function tap() {
  const now = performance.now(), last = taps.at(-1); if (last && now - last > 2000) taps = []; taps.push(now); taps = taps.slice(-6);
  if (taps.length < 2) return say(L('tap.more'));
  if (setBpm(Math.max(40, Math.min(240, Math.round(60000 * (taps.length - 1) / (now - taps[0])))), taps.length > 2)) { draw(); say(L('tempo.now', S.now.bpm)); }
}
function discard() { if (!allowed()) return; if (!dirty()) return say(L('discard.none')); remember(); return job(L('job.saved'), async () => { await apply(stored(S.i)); say(L('discard.done')); }); }
function undo() { if (S.cmp || !S.hist.length) return say(L('undo.none')); const t = S.hist.pop(); return job(L('undo'), async () => { await apply(t.b, t.view); say(L('undo.done')); }); }
function compare() {
  if (S.cmp) { const t = S.cmp; return job(L('job.mine'), async () => { await apply(t.b, t.view); S.cmp = null; say(L('cmp.mine')); }); }
  if (!dirty()) return say(L('cmp.none'));
  const mine = { b: shown(), view: S.view }; return job(L('job.saved'), async () => { S.cmp = mine; await apply(stored(S.i)); say(L('cmp.saved')); });
}

/* ---------- Saving and switching ---------- */
/* Writes whole presets, stores them permanently and reads them back to check. */
async function store(list, step) {
  const bad = list.map(x => recordProblem(x[1])).find(Boolean); if (bad) throw new Error(bad);
  const old = list.map(([i]) => [i, stored(i), S.data.views[i]]);
  /* Without a new choice a slot keeps its own, also under a new name. */
  const views = list.map(([i, b, v]) => { const m = v === undefined ? viewOf(i) : v && v.m; return m == null ? null : { n: decode(b).name, m }; });
  if (pedal) {
    if (!S.backed) { await backup(); S.backed = true; }
    let fail = null; const p = pedal;
    try { for (let n = 0; n < list.length; n++) { await p.write(4, list[n][0]*SIZE, list[n][1]); if (step) step((n + 1) / list.length * .5); } await p.write(4, COMMIT, new Uint8Array(0), 8000); } catch (e) { fail = e; }
    for (let n = 0; n < list.length; n++) { const [i, r] = list[n], got = await p.readAt(4, i*SIZE, SIZE); put(i, got); if (!same(got, r)) fail = fail || new Error(L('save.differs', num(i))); if (step) step(.5 + (n + 1) / list.length * .5); }
    if (fail) throw new Error(L('save.unsure', fail.message));
  } else { for (const [i, r] of list) put(i, r); S.data.mine = !S.data.demo; }
  list.forEach(([i], n) => { S.data.views[i] = views[n]; }); await keepViews(); S.slotUndo = old;
}
function put(i, b) { S.data.raw.presets.set(b, i*SIZE); S.data.presets[i] = decode(b); }
async function load(i) {
  S.i = i; S.over.clear(); S.hist = []; S.cmp = null; S.next = null; S.view = null; S.met = 0; S.tempo = false; pend.clear();
  if (pedal) { await pedal.write(4, SELECT + i, Uint8Array.of(1)); await sleep(80); await resync(); } else S.cur = stored(i);
  S.met = 0; S.rev++; refresh();
}
const local = () => pedal ? '' : S.data.demo ? L('local.demo') : L('local.file');
function save(then) {
  if (!allowed()) return; if (!dirty()) return say(L('save.none'));
  return job(L('save'), async (step) => {
    if (pedal) { const g = await pedal.part(4, READS.global[1], 1); if (g[0] !== S.i) throw new Error(L('save.moved')); await resync(); }
    const i = S.i; await store([[i, withTempo(shown()), S.view == null ? undefined : { m: S.view }]], step); await load(then == null ? i : then); say(L('save.done', num(i), S.data.presets[i].name) + local());
  });
}
function go(i) {
  if (S.lock || i === S.i) return;
  if (S.cmp || dirty()) { S.next = i; draw(); return; }
  return job(L('job.go', num(i)), () => load(i));
}
function organise(what) {
  if (!allowed()) return; const a = S.i, b = S.to; if (a === b) return say(L('copy.same', num(a)));
  if (dirty()) return say(L('dirty.in', num(a)));
  return job(what === 'copy' ? L('job.copy') : L('job.swap'), async (step) => { const of = (i) => { const m = viewOf(i); return m == null ? null : { m }; }, list = [[b, stored(a), of(a)]]; if (what === 'swap') list.push([a, stored(b), of(b)]); await store(list, step); await load(a); say((what === 'copy' ? L('copy.done', num(a), num(b)) : L('swap.done', num(a), num(b))) + local()); });
}
function undoSlot() { const l = S.slotUndo; if (!l || S.lock) return; if (S.cmp || dirty()) return say(L('dirty.now')); return job(L('job.slot'), async (step) => { await store(l, step); S.slotUndo = null; await load(S.i); say(L(l.length > 4 ? 'slot.many' : 'slot.done', l.map(x => num(x[0])).slice(0, 4).join(', ')) + local()); }); }
function feetToBank() { const a = S.i >> 2 << 2, src = shown().slice(FEET, TAIL), list = [0,1,2,3].map(x => a + x).filter(i => i !== S.i).map(i => { const r = stored(i); r.set(src, FEET); return [i, r]; }); if (allowed()) return job(L('job.feet'), async (step) => { await store(list, step); say(L('feet.done', a/4 + 1) + local()); }); }

/* ---------- Drums and looper ---------- */
/* Their settings are 16 bytes of the general settings of the pedal, from 0x0E:
   0 loop play level, 2 position (0 head, 1 tail), 3 auto record, 4 record level, 5 drum sync of the looper, 8 drum level, 10 drum tempo, 14 pattern, 15 drum sync.
   Whether something is playing right now cannot be read. */
const PLAY = 0x2000000E, AUTO = [[0, 0], [1, 96], [2, 64], [3, 32]], ccs = new Map(); let ccBusy = false;
const playing = () => S.tab === 'drums' || S.tab === 'looper';
function control(n, v) {
  if (S.lock) return false; if (!canWrite()) { say(L('fw.readonly', S.data.fw)); return false; }
  const g = S.gl, on = v ? 1 : 0; if (n === 42 && v && S.tuner) S.tuner.at = performance.now();
  if (n === 11) g[14] = v; else if (n === 13) g[15] = on; else if (n === 18) { g[0] = Math.floor(v * 100 / 127); g[1] = 0; } else if (n === 19) g[4] = Math.floor(v * 100 / 127);
  else if (n === 20) g[3] = AUTO.find(x => x[1] === v)[0]; else if (n === 22) g[2] = on; else if (n === 23) g[5] = on; else if (n === 24) g[5] = on * 2;
  S.glAt = performance.now(); if (pedal) { ccs.set(n, v); sendControls(); } return true;
}
function drumSetting(off, v) {
  if (S.lock) return false; if (pedal && S.data.fw !== '40') { say(L('drums.fw')); return false; }
  if (off === DRUM_VOL) S.gl[8] = v; else { S.gl[10] = v; S.gl[11] = 0; }
  S.glAt = performance.now(); if (pedal) { ccs.set(off, v); sendControls(); } return true;
}
/* With Sync on the drums and the preset share one tempo, so then this dial turns the tempo of the preset. */
const drumTempo = (v, keep) => S.gl[15] ? setBpm(v, keep) : drumSetting(DRUM_BPM, v);
/* Only the last position of a dial counts. */
async function sendControls() {
  if (ccBusy) return; ccBusy = true;
  try { while (ccs.size && pedal) { const [n, v] = ccs.entries().next().value; ccs.delete(n); await (n < 128 ? pedal.cc(n, v) : pedal.write(4, n, Uint8Array.of(v))); } } catch (e) { ccs.clear(); say(L('change.lost', e.message)); } finally { ccBusy = false; }
}
async function readPlay() {
  const p = pedal, at = S.glAt; if (!p) return; const b = await p.part(4, PLAY, 16);
  if (p !== pedal || at !== S.glAt || performance.now() - at < 1000 || same(b, S.gl)) return; S.gl = b; draw();
}
/* The names of the 100 patterns, read once, when you open the drums. */
async function readPatterns() {
  const p = pedal, d = S.data; if (!p || d.pats) return; d.pats = [];
  try {
    const head = await p.readAt(6, 0, 0x328), v = view(head), list = []; if (text(head.slice(0, 5)) !== 'drumd') throw 0;
    for (let i = 0; i < 100; i++) { const at = v.getUint32(8 + i*8, true); if (at < 0x328 || at > 0x1FF00) throw 0; const n = text(await p.again(() => p.part(6, at, 18))); list.push(n.startsWith(String(i + 1)) ? n.slice(String(i + 1).length) : n); }
    if (d === S.data) { d.pats = list; if (S.tab === 'drums') draw(); }
  } catch (e) { if (d === S.data && !p.closed) say(L('drums.noNames')); }
}
const pattern = (i) => S.data.pats?.[i] || L('drums.n', i + 1);
function patternList() {
  const q = S.dq.trim().toLowerCase();
  return Array.from({ length: 100 }, (_, i) => i).filter(i => !q || pattern(i).toLowerCase().includes(q) || String(i + 1).startsWith(q)).map(i => `<button class="item" data-cc="11:${i}" aria-pressed="${i === S.gl[14]}"><span class="mono">${i + 1}</span><span class="nm">${esc(pattern(i))}</span></button>`).join('') || `<p class="quiet">${H('none')}</p>`;
}
/* ---------- MIDI ---------- */
const userCc = (i) => { const [m, t, k] = S.um.slice(i*3, i*3 + 3); return m || t || k ? m < 10 ? { m, t, k, name: `${LABEL[m]}, ${modelName(M[m], t)}: ${(pars(m, t)[k] || [L('value.n', k + 1)])[0]}`, now: S.now.type[m] === t } : null : null; };
async function readMidi() { const p = pedal; if (!p) return; const b = await p.again(() => p.part(4, USER_CC, 150)); if (p === pedal && !same(b, S.um)) { S.um = b; draw(); } }
function setUserCc(i, bytes) {
  if (S.lock) return; if (!canWrite() || pedal && S.data.fw !== '40') return say(L('midi.fw'));
  const d = Uint8Array.from(bytes), done = () => { S.um.set(d, i*3); draw(); const u = userCc(i); say(u ? L('midi.set', i + 50, u.name) : L('midi.cleared', i + 50)); };
  if (!pedal) return done();
  return job(L('midi'), async () => { await pedal.write(4, USER_CC + i*3, d); const got = await pedal.again(() => pedal.part(4, USER_CC + i*3, 3)); if (!same(got, d)) throw new Error(L('midi.refused')); done(); });
}
/* What the pedal always listens to. */
const FIXED = [['PC 0–119', 'midi.pc'], ['CC 1–10', 'midi.blocks'], ['CC 11', 'midi.c11'], ['CC 12, 13', 'midi.c12'], ['CC 14', 'midi.c14'], ['CC 15, 16, 17', 'midi.c15'], ['CC 18, 19', 'midi.c18'], ['CC 20', 'midi.c20'], ['CC 22', 'midi.c22'], ['CC 23, 24', 'midi.c23'], ['CC 29', 'midi.c29'], ['CC 30', 'midi.c30'], ['CC 31, 32, 33', 'midi.c31'], ['CC 35, 36', 'midi.c35'], ['CC 37–42', 'midi.c37'], ['CC 119', 'midi.c119']];

/* ---------- A MIDI controller on this computer ---------- */
/* CTL is kept on this computer: the name of the controller, whether its program changes choose presets, and the links
   { from: 'cc:channel:number', 'note:...' or 'pc:...', to: what it does }. Nothing is passed on unless it is linked. */
let CTL = { name: '', pc: true, links: [] }, ctlPort = null, ctlLast = '', ctlWant = null, ctlBusy = false, ctlRun = 0, ctlTimer = 0; const ctlWas = new Map(), ctlWait = new Map(), ctlHist = new Map();
const TURN = /^(vol|bpm|drumvol|par:\d:\d+)$/, PRESS = /^(next|prev|tap|tuner|drumon|drumoff|patnext|patprev|looprec|loopstop|sw:\d|preset:\d+)$/;
function goodCtl(o) {
  const l = o && Array.isArray(o.links) ? o.links.filter(x => x && /^(cc|note|pc):\d+:\d+$/.test(x.from) && (TURN.test(x.to) || PRESS.test(x.to))).map(x => ({ from: x.from, to: x.to })) : [];
  return { name: o && typeof o.name === 'string' ? o.name : '', pc: !o || o.pc !== false, links: l.slice(0, 200) };
}
(async () => { try { const t = window.tankApp ? await tankApp.kept('midi') : localStorage.getItem('tank-pro-midi'); if (t) CTL = goodCtl(JSON.parse(t)); } catch (e) { /* start empty */ } })();
async function keepCtl() { const t = JSON.stringify(CTL); try { if (window.tankApp) await tankApp.keep(t, 'midi'); else localStorage.setItem('tank-pro-midi', t); } catch (e) { say(L('keep.failed')); } }
const ctlPorts = () => access ? [...access.inputs.values()].filter(p => p.state !== 'disconnected' && !(pedal && p.id === pedal.in.id) && !/^USB Composite Device/.test(p.name || '')) : [];
async function findCtl() { try { access = access || await navigator.requestMIDIAccess({ sysex: true }); watchPorts(); } catch (e) { return say(L('link.denied')); } attachCtl(); if (S.data) draw(); }
function attachCtl() {
  const p = CTL.name ? ctlPorts().find(p => portName(p) === CTL.name) || null : null; if (p === ctlPort) return;
  if (ctlPort) ctlPort.onmidimessage = null; ctlPort = p; if (!p) return;
  p.onmidimessage = (e) => ctlHear([...e.data]); p.open?.()?.catch?.((e) => say(e.message));
}
const watchPorts = () => { access.onstatechange = (e) => { if (pedal && e.port.state === 'disconnected' && (e.port.id === pedal.out.id || e.port.id === pedal.in.id)) lose(L('lost.unplugged')); attachCtl(); if (S.data && S.tab === 'midi') drawSafe(); }; };
const fromName = (f) => { const [k, ch, n] = f.split(':'); return L('ctl.' + (k === 'pc' ? 'program' : k), n, +ch + 1); };
function toName(t) {
  const [k, a, b] = t.split(':'); if (k === 'sw') return L('ctl.to.sw', LABEL[a]); if (k === 'preset') return num(+a) + ' ' + S.data.presets[a].name;
  if (k === 'par') { const p = pars(+a, S.now.type[a])[b]; return `${LABEL[a]}, ${p ? p[0] : L('value.n', +b + 1)}`; } return L('ctl.to.' + k);
}
function ctlHear(d) {
  const kind = { 0x80: 'note', 0x90: 'note', 0xB0: 'cc', 0xC0: 'pc' }[d[0] & 0xF0]; if (!kind || !S.data) return;
  const from = `${kind}:${d[0] & 15}:${d[1]}`, v = kind === 'pc' ? 127 : kind === 'note' ? (d[0] & 0xF0) === 0x90 && d[2] ? 127 : 0 : d[2];
  ctlLast = fromName(from) + (kind === 'cc' ? ', ' + v : ''); if ($('ctllast')) $('ctllast').textContent = ctlLast;
  if (S.learn) { if (kind === 'note' && !v) return; const to = S.learn; S.learn = ''; CTL.links = CTL.links.filter(x => x.from !== from).concat({ from, to }); ctlWas.set(from, v); keepCtl(); draw(); return say(L('ctl.linked', fromName(from), toName(to))); }
  const link = CTL.links.find(x => x.from === from), was = ctlWas.get(from); ctlWas.set(from, v);
  if (!link) { if (kind === 'pc' && CTL.pc && d[1] < COUNT) ctlPreset(d[1]); return; }
  if (TURN.test(link.to)) { ctlWait.set(link.to, v); return ctlTurn(); }
  if (v >= 64 && (kind === 'pc' || !(was >= 64) || was === v)) ctlPress(link.to);
}
/* A knob sends many positions; only the latest one counts. */
function ctlTurn() {
  const now = performance.now(); clearTimeout(ctlTimer); if (S.lock || now - ctlRun < 30) { ctlTimer = setTimeout(ctlTurn, 30); return; } ctlRun = now;
  for (const [to, v] of ctlWait) {
    const [k, a, b] = to.split(':'), keep = now - (ctlHist.get(to) || -1e4) < 1500, at = (x, z) => Math.round(x + (z - x) * v / 127); ctlHist.set(to, now);
    if (k === 'vol') TOP.vol[3](at(0, 100), keep); else if (k === 'bpm') setBpm(at(40, 240), keep); else if (k === 'drumvol') drumSetting(DRUM_VOL, at(0, 100));
    else { const p = pars(+a, S.now.type[a])[b]; if (p) setVal(+a, +b, at(p[1], p[2]), keep); }
  }
  ctlWait.clear(); draw();
}
/* Choosing a preset with your foot does not ask about unsaved changes, just like the pedal itself. */
async function ctlPreset(i) {
  ctlWant = i; if (ctlBusy) return; ctlBusy = true; let since = performance.now();
  try {
    while (ctlWant != null) {
      const n = ctlWant; if (S.lock) { if (performance.now() - since > 3000) ctlWant = null; await sleep(30); continue; }
      if (n !== S.i || S.cmp) { const lost = S.cmp || dirty(); await job(L('job.go', num(n)), () => load(n)); if (S.i === n) say(L('moved', num(n)) + (lost ? ' ' + L('moved.lost') : '')); }
      if (ctlWant === n) ctlWant = null; since = performance.now();
    }
  } finally { ctlBusy = false; ctlWant = null; }
}
function ctlPress(to) {
  const [k, a] = to.split(':'), step = (n) => ctlPreset(((ctlWant ?? S.i) + n + COUNT) % COUNT), pat = (n) => control(11, (S.gl[14] + n + 100) % 100);
  if (k === 'next') return step(1); if (k === 'prev') return step(-1); if (k === 'preset') return ctlPreset(+a); if (S.lock) return;
  if (k === 'sw') toggle(+a); else if (k === 'tap') return tap(); else if (k === 'tuner') S.tab = S.tab === 'tuner' ? 'sound' : 'tuner';
  else if (k === 'drumon') control(12, 127); else if (k === 'drumoff') control(12, 0); else if (k === 'patnext') pat(1); else if (k === 'patprev') pat(-1); else if (k === 'looprec') control(15, 127); else if (k === 'loopstop') control(16, 127);
  draw();
}
function ctlView(d) {
  const ports = ctlPorts().map(p => [portName(p), portName(p)]), names = [['', L('ctl.nothing')], ...ports, ...(CTL.name && !ports.some(x => x[0] === CTL.name) ? [[CTL.name, L('ctl.away', CTL.name)]] : [])];
  const group = (t, l) => `<optgroup label="${H(t)}">${l.map(x => `<option value="${x}"${x === S.learnTo ? ' selected' : ''}>${esc(toName(x))}</option>`).join('')}</optgroup>`;
  return `<div class="play midi"><section class="panel"><h3>${H('ctl.which')}</h3><div class="row"><select id="ctlport" aria-label="${H('ctl.which')}" style="flex:1 1 200px;width:auto">${opts(names, CTL.name)}</select><button data-act="ctlfind">${H('ctl.find')}</button></div>
<p>${H('ctl.heard')} <b id="ctllast">${esc(ctlLast || '–')}</b></p><div class="set"><span>${H('ctl.pc')}</span><button data-act="ctlpc" aria-pressed="${CTL.pc}">${CTL.pc ? H('on') : H('off')}</button></div>
<h3>${H('ctl.new')}</h3><label class="f">${H('ctl.does')}<select id="learnto">${group('presets', ['next', 'prev'])}${group('ctl.blocks', M.map((_, m) => 'sw:' + m))}${group('ctl.turns', ['vol', 'bpm', 'drumvol'])}${group('ctl.play', ['tap', 'tuner', 'drumon', 'drumoff', 'patprev', 'patnext', 'looprec', 'loopstop'])}${M.map((_, m) => pars(m, d.type[m]).length ? `<optgroup label="${LABEL[m]}">${pars(m, d.type[m]).map((_, k) => `par:${m}:${k}`).map(x => `<option value="${x}"${x === S.learnTo ? ' selected' : ''}>${esc(toName(x))}</option>`).join('')}</optgroup>` : '').join('')}${group('ctl.presets', S.data.presets.map((_, i) => 'preset:' + i))}</select></label>
<div class="row"><button class="${S.learn ? '' : 'go'}" data-act="learn">${S.learn ? H('ctl.cancel') : H('ctl.learn')}</button><p>${S.learn ? H('ctl.now') : ''}</p></div></section>
<section class="panel"><h3>${H('ctl.links')}</h3><div class="list" id="links">${CTL.links.map((x, i) => `<div class="set"><span><span class="mono">${esc(fromName(x.from))}</span><br>${esc(toName(x.to))}</span><button data-unlink="${i}">${H('ctl.remove')}</button></div>`).join('') || `<p class="quiet">${H('ctl.empty')}</p>`}</div></section></div><p class="quiet">${H('ctl.help')}</p>`;
}

/* ---------- Tuner ---------- */
/* The pedal does the measuring: the tuner opens on its screen, and this page shows the same note and needle.
   Status bytes: 3 tuner open, 4 note (A = 0, 255 = no signal), 5 deviation (128 = in tune, higher = sharp). The pedal itself calls 6 steps in tune. */
const STATUS = 0x70100000, NOTES = ['A','A♯','B','C','C♯','D','D♯','E','F','F♯','G','G♯'];
/* A drum or looper screen that was opened from here closes again when you leave that page. */
function screenCheck() { if (!pedal) S.screen = 0; else if (S.screen && S.tab !== (S.screen === 40 ? 'drums' : 'looper') && control(S.screen, 0)) S.screen = 0; }
function tunerCheck() {
  if (S.tab === 'tuner' && !S.tuner && pedal && canWrite()) { S.tuner = { note: 255, off: 128, open: true, at: performance.now() }; control(42, 127); tunerLoop(S.tuner); }
  else if (S.tab !== 'tuner' && S.tuner) { S.tuner = null; if (pedal) control(42, 0); }
}
async function tunerLoop(t) {
  let miss = 0;
  while (S.tuner === t && pedal) {
    try { const b = await pedal.part(4, STATUS, 6); miss = 0; if (S.tuner !== t) return; t.open = b[3] === 1 || performance.now() - t.at < 1500; t.note = b[3] === 1 && b[4] < 12 ? b[4] : 255; t.off = b[5]; if ($('tuner')) paint($('tuner'), tunerView()); }
    catch (e) { if (++miss > 4) return; }
    await sleep(document.hidden ? 500 : 60);
  }
}
function tunerView() {
  const t = S.tuner, on = !!t && t.note < 12, d = on ? t.off - 128 : 0, ok = on && Math.abs(d) <= 6, x = 200 + Math.max(-1, Math.min(1, d / 128)) * 180;
  const marks = Array.from({ length: 21 }, (_, i) => `<path d="M${20 + i*18} ${i === 10 ? 14 : i % 5 ? 34 : 24}V60" stroke="${i === 10 ? '#3ecf7a' : '#5a5f67'}" stroke-width="${i % 5 ? 1.5 : 2.5}"/>`).join('');
  return `<div class="note${ok ? ' ok' : ''}">${on ? NOTES[t.note] : "&nbsp;"}</div><svg viewBox="0 0 400 70" aria-hidden="true" stroke-linecap="round">${marks}<g class="needle" style="transform:translateX(${x.toFixed(1)}px);opacity:${on ? 1 : 0}"><path d="M0 6V64" stroke="${ok ? '#3ecf7a' : '#ff7a45'}" stroke-width="5"/></g></svg>
<p class="hint">${H(!pedal ? 'play.demo' : t && !t.open ? 'tuner.closed' : !on ? 'tuner.play' : ok ? 'tuner.ok' : d < 0 ? 'tuner.low' : 'tuner.high')}</p>${pedal && (!t || !t.open) ? `<button class="go" data-cc="42:127">${H('tuner.open')}</button>` : ''}`;
}
function openPlay() { S.clear = false; S.listed = null; readPlay().catch(() => {}); if (S.tab === 'drums') readPatterns(); }
function openMidi() { readMidi().catch((e) => say(e.message)); }

/* ---------- Loading your own models ---------- */
async function chooseModel(f) {
  try {
    let buf, note = '';
    if (/\.json$/i.test(f.name)) { const o = JSON.parse(await f.text()); if (o.format !== 'tank-pro-editor-model') throw new Error(L('file.notModel')); if (o.kind !== S.kind) throw new Error(L('file.otherKind')); buf = un64(o.data); if (FILES[tag(buf)] !== buf.length || (tag(buf) === 'CAB') !== (S.kind === 'CAB')) throw new Error(L('file.broken')); }
    else if (S.kind === 'CAB') { const w = wavSamples(await f.arrayBuffer()); buf = cabBuffer(to44(w.x, w.rate)); if (w.stereo) note = L('wav.stereo'); }
    else { let o; try { o = JSON.parse(await f.text()); } catch (e) { throw new Error(L('nam.no')); } buf = namBuffer(o); }
    S.imp = { buf, name: /\.json$/i.test(f.name) ? text(buf.slice(4, 18)) : clean(f.name.replace(/\.[^.]+$/, ''), 13) || L('model.own'), bare: false, slot: S.slot, kind: S.kind }; draw(); say(L('model.confirm') + note);
  } catch (e) { say(e instanceof SyntaxError ? L('file.unreadable') : e.message); }
}
function loadModel() {
  const x = S.imp, s = SLOTS[x.kind]; if (!allowed()) return; const nm = x.name.trim(); if (!nm) return say(L('model.needName'));
  if (dirty()) return say(L('dirty.in', num(S.i)));
  return job(L('job.load'), async (step) => {
    const at = 0x70000000 + s.base + x.slot*s.step, code = x.kind;
    if (!x.bare) {
      let old = null; try { old = await pedal.readAt(5, at, s.step, (f) => step(f * .3, L('job.keepOld'))); } catch (e) { if (pedal.closed) throw e; }
      const n = old && FILES[tag(old)];
      if (n) await download({ format: 'tank-pro-editor-model', version: 1, kind: code, slot: x.slot, name: text(old.slice(4, 18)), data: b64(old.slice(0, n)) }, `tank-pro-${code}-${x.slot + 1}-original.json`);
      else if (!old || old.slice(0, 4).some(c => c !== 255 && c !== 0)) { x.bare = true; throw new Error(L('model.noCopy')); }
    }
    const buf = putName(x.buf.slice(), nm), up = async (from) => { for (let o = 0; o < buf.length; o += CHUNK) { await pedal.write(5, o, buf.slice(o, o + CHUNK)); step(from + o / buf.length * .2, L('job.send')); } };
    await up(.3); await pedal.write(5, 0xA0000000, Uint8Array.of(s.hear), 5000); await up(.5);
    await pedal.write(5, 0xF0000000 + s.bank*256 + x.slot, Uint8Array.of(0), 8000);
    let ok = false; for (let n = 0; n < 12 && !ok; n++) { await sleep(400); step(.7 + n * .025, L('job.check')); try { ok = same(await pedal.readAt(5, at, buf.length), buf); } catch (e) { if (pedal.closed) throw e; } }
    S.data.raw[code] = await pedal.read(code); S.data.names[code] = names(S.data.raw[code]); S.imp = null; await load(S.i);
    if (!ok) throw new Error(L('model.unsure', x.slot + 1));
    say(L('model.loaded', nm, x.slot + 1));
  });
}

/* ---------- Language ---------- */
/* The fixed texts in shell.html are written as {{key}}; they are filled in here, so the language can change without reloading. */
const fixed = [];
{ const w = document.createTreeWalker(document.documentElement, NodeFilter.SHOW_ELEMENT | NodeFilter.SHOW_TEXT); for (let n = w.currentNode; n; n = w.nextNode()) {
  if (n.nodeType === 3) { if (!['SCRIPT', 'STYLE'].includes(n.parentNode.nodeName) && n.data.includes('{{')) fixed.push([n, n.data]); } else for (const a of n.attributes) if (a.value.includes('{{')) fixed.push([a, a.value]);
} }
function fixedTexts() { for (const f of fixed) { const [n, t, was] = f, now = t.replace(/\{\{([\w.]+)\}\}/g, (_, k) => L(k)), at = n.nodeType === 2 ? 'value' : 'data'; if (was === undefined || n[at] === was) { n[at] = now; f[2] = now; } } }
fixedTexts(); document.body.style.visibility = '';
/* Every file in lang/ is in the list, under its own name. */
const languages = () => Object.keys(TEXTS).map(n => `<option value="${n}" lang="${n}"${n === lang ? ' selected' : ''}>${esc(TEXTS[n]['language'])}</option>`).join('');
async function setLanguage(n) {
  if (!Object.hasOwn(TEXTS, n) || n === lang) return; lang = n; let kept = true;
  try { if (window.tankApp) await tankApp.language(lang); else localStorage.setItem('tank-pro-language', lang); } catch (e) { kept = false; }
  labels(); fixedTexts(); drawLanguage(); draw(); say(!kept ? L('keep.failed') : S.data ? '' : L('idle'));
}
const drawLanguage = () => { document.querySelector('#start select.lang').innerHTML = languages(); };
document.addEventListener('change', (e) => { if (e.target.matches('select.lang')) setLanguage(e.target.value); });
drawLanguage();

/* ---------- Drawing ---------- */
/* Updates what is on screen piece by piece. Replacing everything at once makes the window flicker while you turn a knob. */
const styled = new WeakMap(), kind = (n) => n.nodeType !== 1 ? n.nodeName : n.nodeName + '#' + n.id + '.' + (n.getAttribute('class') || '').split(' ').slice(0, 2).filter((c, i) => !i || /^b\d$/.test(c)).join('.');
function paint(el, html) { const t = document.createElement('template'); t.innerHTML = html; sync(el, t.content); }
function sync(a, b) {
  const skip = (n) => { while (n && n.nodeType === 1 && n.hasAttribute('data-keep')) n = n.nextSibling; return n; };
  let x = skip(a.firstChild);
  for (const y of [...b.childNodes]) {
    if (!x) { a.append(y); continue; }
    const next = skip(x.nextSibling);
    if (kind(x) !== kind(y)) x.replaceWith(y);
    else if (x.nodeType !== 1) { if (x.data !== y.data) x.data = y.data; }
    else {
      const pick = y.nodeName === 'SELECT' ? y.selectedIndex : -1;
      if (!x.isEqualNode(y)) {
        /* wire() and fitSheet() set styles of their own; only a different style in the HTML replaces those. */
        const st = y.getAttribute('style') || ''; if (styled.get(x) !== st) { if (x.getAttribute('style') !== st) st ? x.setAttribute('style', st) : x.removeAttribute('style'); styled.set(x, st); }
        for (const n of x.getAttributeNames()) if (n !== 'style' && !y.hasAttribute(n)) x.removeAttribute(n);
        for (const n of y.getAttributeNames()) if (n !== 'style' && x.getAttribute(n) !== y.getAttribute(n)) x.setAttribute(n, y.getAttribute(n));
        sync(x, y);
      }
      if (y.nodeName === 'INPUT' && y.hasAttribute('value') && x.value !== y.getAttribute('value')) x.value = y.getAttribute('value');
      if (pick >= 0 && x.selectedIndex !== pick) x.selectedIndex = pick;
    }
    x = next;
  }
  while (x) { const n = skip(x.nextSibling); x.remove(); x = n; }
}
/* A dial: a is the angle from -135 to 135. The orange mark shows where zero is when a value can go both ways. */
const mark = (a, long, c) => { const at = (r) => { const t = (a - 90) * Math.PI / 180; return (38 + r*Math.cos(t)).toFixed(1) + ' ' + (38 + r*Math.sin(t)).toFixed(1); }; return `<path d="M${at(long ? 29 : 30.5)}L${at(long ? 35.5 : 34.5)}" stroke="${c}" stroke-width="${long ? 2.6 : 1.5}"/>`; };
const scale = Array.from({ length: 11 }, (_, i) => mark(-135 + 27*i, i % 5 === 0, i % 5 ? '#7b7f86' : '#f1dfb4')).join('');
const ring = (a, zero) => `<svg viewBox="0 0 76 76" aria-hidden="true" fill="none" stroke-linecap="round">${scale}${zero == null ? '' : mark(zero, true, '#ff7a45')}<circle cx="38" cy="40" r="23" fill="#000" opacity=".45"/><g transform="rotate(${a.toFixed(1)} 38 38)"><path d="M38 10.5C40.5 10.5 41.8 13 42.6 17L45.5 24A19.5 19.5 0 1 1 30.5 24L33.4 17C34.2 13 35.5 10.5 38 10.5Z" fill="#f1dfb4" stroke="#0b0b0c" stroke-width="1.6"/><path d="M33.6 23L32.4 52Q38 56.5 43.6 52L42.4 23Q41.4 14.5 38 13.4Q34.6 14.5 33.6 23Z" fill="#fff4d6" stroke="#b9a676"/><path d="M38 15v11" stroke="#c4301d" stroke-width="2.8"/></g></svg>`;
function dial(m, p, k, v) {
  const a = (x) => -135 + 270 * frac(p, x), zero = p[1] < 0 && p[2] > 0 ? a(0) : null, label = p[0] + (isEq(m, p) ? ' Hz' : '');
  const under = `<b>${esc(show(m,p,v))}</b><span>${esc(label)}</span></div>`;
  if (p[2] - p[1] === 1) return `<div class="dial"><div class="hold flip"><button data-flip="${k}" data-m="${m}" aria-pressed="${v === p[2]}" aria-label="${esc(label)}">${H('flip')}</button></div>${under}`;
  return `<div class="dial"><div class="hold"><input type="range" data-knob="${k}" data-m="${m}" min="${p[1]}" max="${p[2]}" value="${v}" aria-label="${esc(label)}" aria-valuetext="${esc(show(m,p,v))}">${ring(a(v), zero)}</div>${under}`;
}
/* Volume and tempo of the preset: turn the dial or type the number. */
const TOP = { vol: ['volume', 0, 100, (v, keep) => change([[VOL, le16(v)]], keep), () => S.now.vol], bpm: ['tempo', 40, 240, (v, keep) => setBpm(v, keep), () => S.now.bpm],
  loopplay: ['loop.play', 0, 100, (v) => control(18, Math.ceil(v * 1.27)), () => S.gl[0]], looprec: ['loop.rec', 0, 100, (v) => control(19, Math.ceil(v * 1.27)), () => S.gl[4]],
  drumvol: ['volume', 0, 100, (v) => drumSetting(DRUM_VOL, v), () => S.gl[8]], drumbpm: ['tempo', 40, 240, drumTempo, () => S.gl[15] ? S.now.bpm : S.gl[10] | S.gl[11] << 8] };
const turn = (id) => { const [n, a, z, , get] = TOP[id], v = get(); return `<div class="dial"><div class="hold"><input type="range" data-top="${id}" min="${a}" max="${z}" value="${v}" aria-label="${H(n)}">${ring(-135 + 270 * frac(['', a, z], v))}</div><b>${v}</b><span>${H(n)}</span></div>`; };
const topDial = (id, v) => { const [n, a, z] = TOP[id], t = L(n); return `<div class="top"><div class="hold"><input type="range" data-top="${id}" min="${a}" max="${z}" value="${v}" aria-label="${t}">${ring(-135 + 270 * frac(['', a, z], v))}</div><div><input type="number" id="${id}" min="${a}" max="${z}" value="${v}" aria-label="${esc(L('as.number', t))}"><label for="${id}">${t}</label></div></div>`; };
/* The range of the expression pedal: a dial and a number for the lowest and for the highest value. */
const reach = (i) => { const x = S.now.exp[i]; return x.to === 243 ? [0,40,240] : x.to > 9 ? [0,0,100] : (pars(x.to, S.now.type[x.to]) || [])[x.set] || [0,0,100]; };
for (const i of [0, 1]) for (const [end, at] of [['min', 4], ['max', 6]]) Object.defineProperty(TOP, end + i, { get: () => { const p = reach(i); return ['exp.' + end, p[1], p[2], (v, keep) => change([[EXP + i*8 + at, le16(v)]], keep), () => S.now.exp[i][end]]; } });
const limit = (i, end) => { const [n, a, z, , get] = TOP[end + i], v = get(), t = H(n); return `<div class="dial"><div class="hold"><input type="range" data-top="${end}${i}" min="${a}" max="${z}" value="${v}" aria-label="${t}">${ring(-135 + 270 * Math.max(0, Math.min(1, frac(['', a, z], v))), a < 0 && z > 0 ? -135 + 270 * frac(['', a, z], 0) : null)}</div><input type="number" data-${end}="${i}" value="${v}" aria-label="${t}"><span>${t}</span></div>`; };
/* The drawings. Small ones are a fixed picture; on the board the knobs show the real values. */
$('defs').innerHTML = `<svg width="0" height="0">${DEFS}${UNIT.map(([w, t], m) => `<symbol id="u${m}" viewBox="0 0 ${w} 168">${t.replace(/\{[KE]\d:([^}]*)\}/g, '$1')}</symbol>`).join('')}</svg>`;
const mini = (m) => `<svg viewBox="0 0 ${UNIT[m][0]} 168" style="--w:${UNIT[m][0]}"><title>${LABEL[m]}</title><use href="#u${m}"/></svg>`;
const minis = (d) => `<span class="minis">${d.order.filter(m => d.on[m]).map(mini).join('')}</span>`;
function unit(d, m) {
  const p = pars(m, d.type[m]), f = (k) => p[k] ? frac(p[k], d.vals[m][k]) : .5;
  return `<svg viewBox="0 0 ${UNIT[m][0]} 168" aria-hidden="true">${UNIT[m][1].replace(/\{([KE])(\d):[^}]*\}/g, (_, c, k) => c === 'K' ? Math.round(-135 + 270 * f(+k)) : Math.round(62 - 62 * f(+k)))}</svg>`;
}
/* A footswitch with a ring of light in three parts, as on the pedal: orange for the preset in use, cream for the others. */
const RING = 'M93.6 173.7A74 74 0 0 1 32.9 68.7 M39.4 57.6A74 74 0 0 1 160.6 57.6 M167.1 68.7A74 74 0 0 1 106.4 173.7';
const footswitch = `<svg class="fsw" viewBox="0 0 200 200" aria-hidden="true"><circle cx="100" cy="100" r="92" fill="#0b0c0d" stroke="#33373d" stroke-width="3"/><path class="led" d="${RING}"/><path class="hot" d="${RING}"/><polygon points="148.3,112.9 112.9,148.3 64.6,135.4 51.7,87.1 87.1,51.7 135.4,64.6" fill="#8b9097" stroke="#0b0c0d" stroke-width="6" stroke-linejoin="round"/><circle cx="100" cy="100" r="35" fill="#cfd1d3" stroke="#0b0c0d" stroke-width="6"/><path d="M121 76A32 32 0 0 1 76 121A36 36 0 0 0 121 76" fill="#8f949b"/><path d="M80 90a23 23 0 0 1 22-13" fill="none" stroke="#fff" stroke-width="6" stroke-linecap="round"/></svg>`;
function drawList() {
  if (S.seen !== S.i) { S.seen = S.i; S.bank = S.i >> 2; }
  const q = S.q.trim().toLowerCase(), d = dirty() || S.cmp;
  $('banks').hidden = !!q; $('bankno').textContent = q ? '' : L('bank.n', S.bank + 1); paint($('banks'), Array.from({ length: COUNT / 4 }, (_, i) => `<button data-bk="${i}" aria-pressed="${i === S.bank}" aria-label="${esc(L('bank.n', i + 1))}">${i + 1}</button>`).join(''));
  paint($('list'), S.data.presets.map((_, i) => i).filter(i => q ? preset(i).name.toLowerCase().includes(q) || num(i).toLowerCase().startsWith(q) : i >> 2 === S.bank)
    .map(i => `<button class="item" data-preset="${i}" aria-pressed="${i === S.i}"><span class="mono">${num(i)}</span><span class="nm">${esc(preset(i).name || L('noname'))}</span><span class="lamp">${i === S.i && d ? `<span class="dot" title="${H('state.dirty')}"></span>` : ''}${footswitch}</span>${minis(preset(i))}</button>`).join('') || `<p class="quiet">${H('list.none')}</p>`);
}
const opts = (list, v) => list.map(([x, t]) => `<option value="${esc(x)}"${String(x) === String(v) ? ' selected' : ''}>${esc(t)}</option>`).join('') + (list.some(x => String(x[0]) === String(v)) ? '' : `<option value="${esc(v)}" selected>${esc(L('unknown.n', v))}</option>`);
const slotOpts = (v) => opts(S.data.presets.map((p, i) => [i, num(i) + ' ' + p.name]), v);
const parOpts = (v) => opts(M.flatMap((c, m) => pars(m, S.now.type[m]).map((p, k) => [m + ':' + k, c + ', ' + p[0]])), v);
/* A block on the board; the switch lies over the footswitch in the drawing. */
function box(d, m, at) {
  const on = d.on[m], name = esc(modelName(M[m], d.type[m]));
  return `<div class="modbox b${m} ${on ? 'on' : 'off'}${m === S.block ? ' sel' : ''}" data-at="${at}" style="--w:${UNIT[m][0]}"><button draggable="true" class="mod" data-block="${m}" aria-pressed="${m === S.block}" aria-label="${LABEL[m]}, ${name}" title="${name}">${unit(d, m)}</button><button class="sw" data-sw="${m}" aria-pressed="${on}" aria-label="${esc(L('onoff', LABEL[m]))}" title="${on ? H('turn.off') : H('turn.on')}"></button></div>`;
}
/* Scales the whole app with the window. Designed at 1400 by 760; narrow windows get a normal page. */
function fit() {
  const w = innerWidth, h = innerHeight, full = w >= 760, z = full ? Math.max(.75, Math.min(w / 1400, h / 760)) : 1;
  document.body.classList.toggle('full', full); document.documentElement.style.zoom = z; document.body.style.setProperty('--high', h / z + 'px'); wire(); fitSheet();
}
/* Puts the pedals in rows on the board and draws the cables: input, pedal to pedal, output. */
const INK = '#17120f', CORD = ['#eeb544', '#e2603f', '#5fa8b5', '#f0dfb8'];
function wire() {
  const rig = $('rig'); if (!rig || !rig.offsetParent) return;
  const H = 154, G = 44, SIDE = 98, TOP = 20, LINE = 188, full = document.body.classList.contains('full'), room = $('flow').clientWidth, items = [...rig.querySelectorAll('.modbox')].map(el => ({ el, w: el.offsetWidth }));
  const pack = (max) => { const rows = [[]]; let w = 0; for (const it of items) { if (w && w + G + it.w > max) { rows.push([]); w = 0; } w += (w ? G : 0) + it.w; rows.at(-1).push(it); } return rows; };
  const total = items.reduce((s, it) => s + it.w + G, 2*SIDE - G + 1), high = (n) => 2*TOP + H + (n - 1)*LINE;
  /* One row, unless more rows give clearly larger pedals in a tall window. */
  let z = Math.min(1.1, room / total);
  if (!full) z = Math.max(z, .62); else { const most = document.querySelector('main').clientHeight * .42; for (let t = 1.1; t > z * 1.35; t -= .02) if (high(pack(room / t - 2*SIDE).length) * t <= most) { z = t; break; } if (z < .5) z = .5; }
  const W = room / z; let rows = pack(W - 2*SIDE); const n = rows.length, h = high(n);
  for (let max = W - 2*SIDE - 10; max > 180; max -= 10) { const t = pack(max); if (t.length > n) break; rows = t; }
  const y = (r) => TOP + r*LINE + H*.42, cord = (d, c, w = 5.5) => `<path d="${d}" stroke="${INK}" stroke-width="${w + 4}"/><path d="${d}" stroke="${c}" stroke-width="${w}"/>`;
  const plug = (x, y) => `<rect x="${x - 6}" y="${y - 6}" width="12" height="12" rx="2.5" fill="#c9c8c3" stroke="${INK}" stroke-width="2.2"/>`;
  let cords = '', plugs = '', hue = 0, last = 58;
  const link = (a, b, y) => { const m = (a + b) / 2, g = b - a - 12, c = CORD[hue++ % CORD.length]; a += 6; b -= 6;
    cords += cord(g < 60 ? `M${a} ${y}C${a + 9} ${y + 2} ${a + 1} ${y + 34} ${m} ${y + 34}S${b - 9} ${y + 2} ${b} ${y}` : `M${a} ${y}C${a + g*.3} ${y} ${a + g*.2} ${y + 26} ${m} ${y + 26}S${b - g*.3} ${y} ${b} ${y}`, c); plugs += plug(a, y) + plug(b, y); };
  rows.forEach((row, r) => {
    let x = (W - row.reduce((s, it) => s + it.w, 0) - G*(row.length - 1)) / 2;
    row.forEach((it, i) => {
      it.el.style.left = x + 'px'; it.el.style.top = TOP + r*LINE + 'px';
      if (i || !r) link(last, x, y(r));
      else { const a = last + 6, b = x - 6, m = TOP + r*LINE - 17, c = 14; cords += cord(`M${a} ${y(r - 1)}h6q${c} 0 ${c} ${c}V${m - c}q0 ${c} ${-c} ${c}H${b + c - 6}q${-c} 0 ${-c} ${c}V${y(r) - c}q0 ${c} ${c} ${c}H${b}`, CORD[hue++ % CORD.length]); plugs += plug(a, y(r - 1)) + plug(b, y(r)); }
      x += it.w; last = x; x += G;
    });
  });
  link(last, W - 58, y(n - 1));
  const slats = Array.from({ length: n*3 }, (_, i) => { const t = 11 + i*(h - 22) / (n*3); return `<rect x="11" y="${t + 3}" width="${W - 22}" height="${(h - 22) / (n*3) - 6}" rx="5" fill="#5d6168" stroke="${INK}" stroke-width="2"/><path d="M20 ${t + 8}H${W - 20}" stroke="#777b83" stroke-width="2"/>`; }).join('');
  /* A plate at the edge of the board, with the guitar cable plugged in. */
  const io = (x, r, t, out) => { const cx = x + 23, cy = y(r), side = out ? 1 : -1; return `<g transform="translate(${x} ${cy - 40}) scale(.8)">${PLATES[t]}</g>` + cord(`M${cx} ${cy + 14}C${cx} ${cy + 46} ${cx + side*8} ${cy + 58} ${cx + side*48} ${cy + 62}`, '#33353a', 6.5) + `<rect x="${cx - 6}" y="${cy - 6}" width="12" height="23" rx="4" fill="#c9c8c3" stroke="${INK}" stroke-width="2.2"/><path d="M${cx - 6} ${cy + 6}h12" stroke="${INK}" stroke-width="2"/>`; };
  rig.style.width = W + 'px'; rig.style.height = h + 'px'; rig.style.transform = `scale(${z})`; $('flow').style.height = h*z + 'px';
  const art = `<svg data-keep width="${W}" height="${h}" aria-hidden="true" fill="none" stroke-linecap="round"><rect x="3" y="3" width="${W - 6}" height="${h - 6}" rx="13" fill="#2f3237" stroke="${INK}" stroke-width="3"/>${slats}${cords}${plugs}${io(12, 0, 0)}${io(W - 58, n - 1, 1, true)}</svg>`;
  if (rig.art !== art || !rig.querySelector(':scope > svg')) { rig.querySelector(':scope > svg')?.remove(); rig.insertAdjacentHTML('beforeend', art); rig.art = art; }
  /* The largest dials that still fit the panel. */
  const box = document.querySelector('.dials'); if (!box) return; const count = box.children.length; let k = 66, across = 0;
  if (full) for (k = 100; k > 52; k -= 2) { const cols = Math.min(count, Math.floor((box.clientWidth + 4) / (k*1.4 + 4))), rows = Math.ceil(count / cols); across = Math.ceil(count / rows); if (rows * (k + 34) + (rows - 1)*12 <= box.clientHeight) break; }
  // Full rows: 4 + 4 rather than 7 + 1
  box.style.gridTemplateColumns = across ? `repeat(${across},minmax(0,${Math.round(k*1.75)}px))` : '';
  box.style.setProperty('--k', k + 'px');
}
/* A page that is slightly too tall shrinks a little, so you do not have to scroll. */
function fitSheet() { const e = document.querySelector('.sheet'); if (!e || !document.body.classList.contains('full')) return; const p = e.parentNode; for (let z = 1; z >= .7; z -= .02) { e.style.zoom = z; if (p.scrollHeight <= p.clientHeight) break; } }
const page = (title, body, extra = '') => `<div class="page"><section class="sheet" aria-label="${esc(title)}"><div class="row"><h2 style="margin-right:auto">${esc(title)}</h2>${extra}<button data-tab="sound" class="dicht" title="${H('close.hint')}">${H('close')}</button></div>${body}</section></div>`;
const icon = (d) => `<svg width="16" height="16" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="${d}"/></svg>`;
function titleRow(d) {
  const chg = !!S.cmp || dirty(), [t, c] = S.cmp ? [L('state.saved'), 1] : chg ? [L('state.dirty'), 1] : pedal ? [L('state.linked'), 0] : [S.data.label, 0];
  return `<div class="title row"><div class="plate"><span class="id">${num(S.i)}</span><input type="text" id="name" maxlength="16" value="${esc(d.name)}" aria-label="${H('name.label')}" title="${H('name.hint')}"></div>
<div class="row tools"><p${c ? ' class="chg"' : ''}>${c ? '<span class="dot"></span>' : ''}${esc(t)}</p>${topDial('vol', d.vol)}${topDial('bpm', d.bpm)}<button data-act="tap">${H('tap')}</button><button data-act="undo">${H('undo')}</button><button data-act="compare" aria-pressed="${!!S.cmp}">${S.cmp ? H('mine') : H('compare')}</button><button data-act="discard">${H('discard')}</button><button${chg ? ' class="go"' : ''} data-act="save">${H('save')}</button></div></div>`;
}
function rigBox(d) {
  const b = S.block;
  return `<section class="panel stagebox" aria-label="${H('chain')}">${d.good ? '' : `<p>${H('preset.readonly')}</p>`}<div class="row what"><span class="mono">${esc(modelName(M[b], d.type[b]))}</span><span class="quiet">${LABEL[b]}</span>${b === 4 || b === 5 ? `<button data-own="${b}">${H('own.load')}</button>` : ''}${seen().length < 10 ? `<button class="plus" data-tab="pedals">${H('pedal.add')}</button>` : ''}<button class="pow" data-sw="${b}" aria-pressed="${d.on[b]}" aria-label="${esc(L('onoff', LABEL[b]))}">${d.on[b] ? H('on') : H('off')}</button><button class="ic" data-act="left" aria-label="${H('left')}" title="${H('left')}">${icon('M10 3 5 8l5 5')}</button><button class="ic" data-act="right" aria-label="${H('right')}" title="${H('right')}">${icon('M6 3l5 5-5 5')}</button><button class="ic" data-act="reset" aria-label="${H('defaults')}" title="${H('defaults')}">${icon('M3 8a5 5 0 1 0 1.6-3.7M3 2.5v3h3')}</button><button class="ic" data-act="hide" aria-label="${H('pedal.hide')}" title="${H('pedal.hide')}">${icon('M4 4l8 8M12 4l-8 8')}</button></div>
<div id="flow"><div id="rig">${d.order.map((m, at) => visible(m) ? box(d, m, at) : '').join('')}</div></div></section>`;
}
const views = {
  sound(d) {
    const b = S.block, t = d.type[b];
    return `<section class="panel blok" aria-label="${H('chosen')}"><div class="edit"><div class="pickm"><input type="search" id="mq" value="${esc(S.mq)}" aria-label="${H('model.search')}" placeholder="${esc(L('model.searchIn', C[M[b]].length))}"><div class="list" id="models">${modelList()}</div></div>
<div class="knobs"><div class="dials">${pars(b, t).map((p,k) => dial(b, p, k, d.vals[b][k])).join('')}</div></div></div></section>`;
  },
  pedals(d) {
    return page(L('pedals.title', num(S.i), d.name), `<div class="kies">${d.order.map(m => { const v = visible(m); return `<button data-vis="${m}" aria-pressed="${v}" class="${v ? 'on' : 'off'}" style="--w:${UNIT[m][0]}"><span class="pic">${unit(d, m)}</span><span>${LABEL[m]}<small>${v ? d.on[m] ? H('on') : H('off') : H('hidden')}</small></span></button>`; }).join('')}</div>
<p class="quiet">${H('pedals.help')}</p>`, `<button data-act="viewon">${H('pedals.on')}</button><button data-act="viewall">${H('pedals.all')}</button>`);
  },
  feet(d) {
    const sel = (list, v, k) => `<select data-foot="${k}">${opts(list.map((t, i) => [i, t]), v)}</select>`;
    return page(L('feet.title', num(S.i), d.name), `<div class="feet">${['A','B','C','D'].map((l,x) => `<section class="panel foot${x === S.i % 4 ? ' on' : ''}"><div class="l">${footswitch}<b>${l}</b></div><label class="f">${H('feet.short')}${sel(SHORT, d.s[x], x)}</label><label class="f">${H('feet.long')}${sel(LONG, d.g[x], x + 4)}</label></section>`).join('')}</div>
<div class="edit"><section class="panel" style="flex:1.3 1 340px"><h3>${H('feet.knobs')}</h3><div class="trio">${d.knobs.map((k, i) => { const p = pars(k[0], d.type[k[0]] ?? 0)[k[2]]; return `<div>${p ? dial(k[0], p, k[2], d.vals[k[0]][k[2]]) : `<div class="dial"><div class="hold">${ring(-135)}</div><b>–</b><span>&nbsp;</span></div>`}<label class="f">${esc(L('knob.n', i + 1))}<select data-kn="${i}">${parOpts(k[0] + ':' + k[2])}</select></label></div>`; }).join('')}</div></section>
${d.exp.map((x, i) => `<section class="panel" style="flex:1 1 250px"><h3>${esc(L('exp.title', i + 1))}</h3><div class="ends">${limit(i, 'min')}${limit(i, 'max')}</div><label class="f">${H('exp.to')}<select data-exp="${i}">${opts([['241',L('exp.presetVol')],['242',L('exp.master')],['243',L('tempo')],...M.flatMap((c, m) => pars(m, d.type[m]).map((p, k) => [m + ':' + k, c + ', ' + p[0]]))], x.to > 9 ? x.to : x.to + ':' + x.set)}</select></label></section>`).join('')}</div>
<p class="quiet">${H('feet.help')}</p>`, `<button data-act="bankfeet">${H('feet.bank')}</button>`);
  },
  setup() {
    const f = pedal && S.data.fw, state = !f ? 'fwinfo.none' : f === '40' ? 'fwinfo.full' : f === '38' ? 'fwinfo.part' : 'fwinfo.read';
    return page(L('setup'), `<div class="play"><section class="panel" style="flex-basis:100%"><div class="plate brand"><b>Pedal Editor</b><span>by Mr.Tee</span></div><p>${H('about.app')}</p></section><section class="panel"><h3>${H('fwinfo')}</h3><div class="now"><b>${f ? esc(L('fw', f)) : '–'}</b></div><p id="fwstate">${esc(L(state))}</p>
<p class="quiet">${H('fwinfo.how')}</p><div class="row"><a class="btn" href="https://www.m-vave.com/download" target="_blank" rel="noopener noreferrer">${H('fwinfo.link')}</a></div></section>
<section class="panel setup"><label class="f">${H('language.label')}<select class="lang">${languages()}</select></label><p class="quiet">${H('language.kept')}</p></section></div>`);
  },
  midi(d) {
    const parts = [['pedal', 'midi.onPedal'], ['mac', 'midi.onMac']].map(([v, t]) => `<button data-part="${v}" aria-pressed="${S.part === v}">${H(t)}</button>`).join('');
    if (S.part === 'mac') return page(L('midi'), ctlView(d), parts);
    const u = userCc(S.cc), here = u && u.now && pars(u.m, u.t)[u.k] ? u.m + ':' + u.k : u ? 'other' : '';
    const list = [['', L('midi.none')], ...(here === 'other' ? [['other', u.name]] : []), ...M.flatMap((c, m) => d.type[m] < C[c].length ? pars(m, d.type[m]).map((p, k) => [m + ':' + k, `${LABEL[m]}, ${modelName(c, d.type[m])}: ${p[0]}`]) : [])].filter(([v]) => v !== '0:0' || d.type[0]);
    return page(L('midi'), `<div class="play midi"><section class="panel"><h3>${H('midi.own')}</h3><label class="f">CC ${S.cc + 50}<select id="usercc">${opts(list, here)}</select></label><p class="quiet">${u ? esc(L(u.now ? 'midi.active' : 'midi.inactive', LABEL[u.m], modelName(M[u.m], u.t))) : H('midi.choose')}</p>
<div class="list" id="ccs">${Array.from({ length: 50 }, (_, i) => { const x = userCc(i); return `<button class="item" data-ucc="${i}" aria-pressed="${i === S.cc}"><span class="mono">${i + 50}</span><span class="nm${x ? '' : ' quiet'}">${x ? esc(x.name) : H('midi.none')}</span></button>`; }).join('')}</div></section>
<section class="panel"><h3>${H('midi.fixed')}</h3><p>${esc(L('midi.this', num(S.i), S.i))}</p><dl>${FIXED.map(([c, k]) => `<dt class="mono">${c}</dt><dd>${H(k)}</dd>`).join('')}</dl><p class="quiet">${H('midi.channel')}</p></section></div><p class="quiet">${H('play.save')}</p>`, parts);
  },
  tuner() { return page(L('tuner'), `<div id="tuner">${tunerView()}</div><p class="quiet">${H('tuner.help')}</p>`); },
  drums() {
    const g = S.gl, sync = !!g[15];
    return page(L('drums'), `<div class="play"><section class="panel"><input type="search" id="dq" value="${esc(S.dq)}" aria-label="${H('drums.search')}" placeholder="${H('drums.search')}"><div class="list" id="pats">${patternList()}</div></section>
<section class="panel"><div class="plate"><span class="id">${g[14] + 1}</span><h2>${esc(pattern(g[14]))}</h2></div><div class="row"><button class="big go" data-cc="12:127">${H('drums.start')}</button><button class="big" data-cc="12:0">${H('drums.stop')}</button><button class="big" data-cc="11:${(g[14] + 99) % 100}" aria-label="${H('drums.prev')}" title="${H('drums.prev')}">${icon('M10 3 5 8l5 5')}</button><button class="big" data-cc="11:${(g[14] + 1) % 100}" aria-label="${H('drums.next')}" title="${H('drums.next')}">${icon('M6 3l5 5-5 5')}</button></div>
<div class="dials three">${turn('drumvol')}${turn('drumbpm')}<div class="dial"><div class="hold flip"><button data-cc="13:${sync ? 0 : 127}" aria-pressed="${sync}" aria-label="${H('drums.sync')}">${sync ? H('on') : H('off')}</button></div><b>&nbsp;</b><span>${H('drums.sync')}</span></div></div>
<p>${H(sync ? 'drums.follows' : 'drums.own')}</p><p class="quiet">${H('play.save')}</p></section></div>`, `<button data-cc="40:127">${H('play.show')}</button>`);
  },
  looper() {
    const g = S.gl;
    const row = (t, list) => `<div class="set"><span>${H(t)}</span><span class="row">${list.map(([k, on, cc]) => `<button data-cc="${cc}" aria-pressed="${on}">${H(k)}</button>`).join('')}</span></div>`;
    return page(L('looper'), `<div class="play loop"><section class="panel"><div class="row"><button class="big go" data-cc="15:127">${H('loop.go')}</button><button class="big" data-cc="16:127">${H('loop.stop')}</button>${S.clear ? `<button class="big danger" data-cc="17:127">${H('loop.sure')}</button><button class="big" data-act="keeploop">${H('loop.keep')}</button>` : `<button class="big" data-act="clearloop">${H('loop.clear')}</button>`}</div><p>${H('loop.help')}</p><div class="dials">${turn('loopplay')}${turn('looprec')}</div></section>
<section class="panel">${row('loop.place', [['loop.head', !g[2], '22:0'], ['loop.tail', !!g[2], '22:127']])}${row('loop.auto', AUTO.map(([v, cc]) => ['loop.auto' + v, g[3] === v, '20:' + cc]))}${row('loop.drums', [['off', !g[5], g[5] === 2 ? '24:0' : '23:0'], ['loop.on1', g[5] === 1, '23:127'], ['loop.on2', g[5] === 2, '24:127']])}
<p class="quiet">${H('loop.drumsHelp')}</p><p class="quiet">${H('play.save')}</p></section></div>`, `<button data-cc="41:127">${H('play.show')}</button>`);
  },
  lib() {
    return page(L('lib.title'), `<div class="row">${[['AMP',L('lib.amps')],['CAB',L('lib.cabs')],['DS',L('lib.drives')]].map(x => `<button data-kind="${x[0]}" aria-pressed="${S.kind === x[0]}">${x[1]}</button>`).join('')}<input type="search" id="lq" aria-label="${H('model.search')}" placeholder="${H('model.search')}" value="${esc(S.lq)}" style="flex:1 1 200px;width:auto"></div><div id="slots"></div>`);
  },
  stage() {
    const a = S.i >> 2 << 2, d = S.now;
    return `<div class="live" role="dialog" aria-modal="true" aria-label="${H('stage')}"><div class="row"><div class="plate"><span class="id">${num(S.i)}</span><h2>${esc(d.name)}</h2></div><span class="mono">${d.bpm} BPM</span><button data-bank="-4">${H('bank.prev')}</button><button data-bank="4">${H('bank.next')}</button><button data-tab="sound">${H('close')}</button></div><div class="pads">${[0,1,2,3].map(x => { const i = a + x, d = preset(i); return `<button class="pad" data-preset="${i}" aria-pressed="${i === S.i}"><span class="n">${num(i)}</span><span class="t">${esc(d.name)}</span><span class="stomp">${footswitch}<b aria-hidden="true">${'ABCD'[x]}</b></span><span>${d.bpm} BPM</span>${minis(d)}</button>`; }).join('')}</div></div>`;
  },
  files(d) {
    const r = S.restore, off = r ? r.diff : [];
    return page(L('files.title'), `<div class="edit"><section class="panel" style="flex:1 1 320px"><h3>${esc(L('files.copyTitle', num(S.i), d.name))}</h3><label class="f">${H('files.to')}<select id="to">${slotOpts(S.to)}</select></label><div class="row"><button data-act="copy">${H('copy')}</button><button data-act="swap">${H('swap')}</button></div><p class="quiet">${H('files.copyHelp')}</p></section>
<section class="panel" style="flex:1 1 320px"><h3>${H('files.single')}</h3><div class="row"><button data-act="export">${esc(L('files.export', num(S.i)))}</button><button data-act="import">${H('files.import')}</button></div><p class="quiet">${esc(L('files.importHelp', num(S.i)))}</p></section>
<section class="panel" style="flex:1 1 320px"><h3>${H('files.backup')}</h3><div class="row"><button data-act="backup">${H('files.saveAll')}</button><button data-act="restore">${H('files.restore')}</button></div>${pedal ? `<div class="row"><button data-act="reread">${H('files.reread')}</button></div>` : ''}<p class="quiet">${H('files.backupHelp')}</p>
${r ? `<h3>${esc(L('backup.of', r.date))}</h3>${off.length ? `<p>${esc(L(off.length === 1 ? 'files.diff1' : 'files.diff', off.length))}</p><label class="f">${H('files.one')}<select id="one">${opts(off.map(i => [i, num(i) + ' ' + text(r.presets.slice(i*SIZE, i*SIZE + 16))]), off[0])}</select></label><div class="row"><button data-act="one">${esc(L('files.loadOne', num(S.i)))}</button>${S.sure ? `<button class="go" data-act="all">${esc(L('files.yes', off.length))}</button><button data-act="notall">${H('cancel')}</button>` : `<button data-act="sure">${H('files.all')}</button>`}</div>` : `<p>${H('files.same')}</p>`}` : ''}</section></div><div class="row"><p class="quiet" style="flex:1 1 300px">${H('about')}</p><button data-act="home">${H('source')}</button></div>`);
  }
};
function modelList() { const b = S.block, q = S.mq.trim().toLowerCase(), t = S.now.type[b]; return C[M[b]].map((_, i) => i).filter(i => !q || modelName(M[b], i).toLowerCase().includes(q)).map(i => `<button class="item" data-model="${i}" aria-pressed="${i === t}"><span class="nm">${esc(modelName(M[b], i))}</span></button>`).join('') || `<p class="quiet" style="padding:12px">${H('model.none')}</p>`; }
function drawSlots() {
  const m = M.indexOf(S.kind), n = S.kind === 'DS' ? 42 : 90, q = S.lq.trim().toLowerCase(), x = S.imp;
  const count = Array.from({ length: 256 }, () => []); S.data.presets.forEach((_, i) => { const p = preset(i); if (p.on[m]) count[p.type[m]].push(i); });
  const u = count[S.slot], put = S.kind === 'DS' ? `<p class="quiet">${H('own.noDrives')}</p>` : !pedal ? `<p class="quiet">${H('own.link')}</p>` : S.data.fw !== '40' ? `<p class="quiet">${H('own.fw')}</p>`
    : x ? `<label class="f">${H('own.name')}<input type="text" id="impname" maxlength="13" value="${esc(x.name)}"></label><p>${esc(L(u.length ? 'own.replaces2' : 'own.replaces', modelName(S.kind, S.slot), S.slot + 1))} ${x.bare ? L('own.noCopy') : L('own.copyFirst')}</p><div class="row"><button class="go" data-act="loadmodel">${x.bare ? L('replace.anyway') : L('replace')}</button><button data-act="noimp">${H('cancel')}</button></div>`
    : `<button data-act="pickmodel">${H('replace.file')}</button><p class="quiet">${S.kind === 'CAB' ? L('own.pickIr') : L('own.pickNam')}</p>`;
  paint($('slots'), `<div class="row" style="align-items:flex-start;gap:20px"><div class="list" style="flex:2 1 340px;height:440px">${Array.from({ length: n }, (_, t) => t).filter(t => !q || modelName(S.kind, t).toLowerCase().includes(q)).map(t => { const c = count[t].length; return `<button class="item" data-slot="${t}" aria-pressed="${t === S.slot}"><span class="mono">${t + 1}</span><span class="nm">${esc(modelName(S.kind, t))}</span><span>${c ? esc(L(c === 1 ? 'count.1' : 'count.n', c)) : ''}</span></button>`; }).join('') || `<p class="quiet" style="padding:12px">${H('model.none')}</p>`}</div><div class="panel" style="flex:1 1 260px"><h2>${esc(modelName(S.kind, S.slot))}</h2>${u.length ? `<p>${H('used.in')}</p><div class="row" style="max-height:160px;overflow-y:auto">` + u.map(i => `<button data-jump="${i}">${num(i)}</button>`).join('') + '</div>' : `<p>${H('used.none')}</p>`}<button data-act="useslot">${esc(L('use.in', num(S.i)))}</button>${put}</div></div>`);
}
function draw() {
  const has = !!S.data; $('start').hidden = has; $('work').hidden = $('nav').hidden = !has; $('banner').hidden = !has || !!pedal; $('again').hidden = !has || !!pedal || S.tab !== 'stage'; if (has) for (const b of [$('link'), $('again')]) b.textContent = S.data.lost ? L('link.again') : L('link');
  if (has) $('bannertext').textContent = S.data.demo ? L('banner.demo') : S.data.lost ? L('banner.lost') : L('banner.file', S.data.label);
  /* The pedal does not report free space in bytes; the number of named slots is known. */
  const room = (k) => { const l = S.data.names[k]; return `${l.filter(Boolean).length}/${l.length}`; }, known = has && S.data.names.AMP.length && S.data.names.CAB.length;
  $('mem').textContent = known ? L('mem', room('AMP'), room('CAB')) : ''; $('mem').title = known ? L('mem.hint') : ''; $('fw').textContent = has && S.data.fw ? L('fw', S.data.fw) : '';
  $('undoslot').hidden = !has || !S.slotUndo; if (!has) return;
  const tops = ['#list','#models','#pats','#ccs','#links','.midi dl','#slots .list','.page','.live'].map(q => { const e = document.querySelector(q); return [q, e && e.scrollTop, e && e.scrollLeft]; });
  const a = document.activeElement, mine = a && $('work').contains(a), key = mine && Object.keys(a.dataset)[0], home = mine && a.closest('.what') ? '.what' : '#work', find = mine && (a.id ? '#' + a.id : key ? `[data-${key}="${a.dataset[key]}"]` : null);
  if (S.tab !== 'midi') S.learn = ''; attachCtl(); screenCheck(); tunerCheck(); if (!visible(S.block)) S.block = visible(4) ? 4 : seen()[0];
  drawList(); const live = S.tab === 'stage', t = live ? 'sound' : S.tab, d = S.now;
  for (const b of $('nav').querySelectorAll('button')) b.setAttribute('aria-pressed', b.dataset.tab === S.tab);
  paint($('view'), `<div class="sound"${live ? ' inert' : ''}>${titleRow(d)}${t === 'sound' || t === 'pedals' ? rigBox(d) : ''}${views[t](d)}</div>` + (live ? views.stage() : ''));
  $('nav').inert = live; document.querySelector('aside').inert = live || S.lock; if (S.tab === 'lib') drawSlots(); wire(); fitSheet();
  for (const [q, t, l] of tops) { const e = document.querySelector(q); if (e && t != null) { e.scrollTop = t; e.scrollLeft = l; } }
  /* For another pedal or preset, bring the chosen model into view. */
  const list = $('models'), key2 = S.i + ':' + S.block; if (list && S.listed !== key2) { S.listed = key2; const on = list.querySelector('[aria-pressed=true]'); if (on) list.scrollTop = on.offsetTop - list.offsetTop - list.clientHeight / 2 + 14; }
  const pats = $('pats'); if (pats && S.patAt !== S.gl[14]) { S.patAt = S.gl[14]; const on = pats.querySelector('[aria-pressed=true]'); if (on) pats.scrollTop = on.offsetTop - pats.offsetTop - pats.clientHeight / 2 + 14; } else if (!pats) S.patAt = null;
  const g = $('guard'); g.hidden = S.next == null && !S.back;
  if (S.back) g.innerHTML = `<p style="flex:1 1 240px">${esc(L('back.text', num(S.back.i)))}</p><button class="go" data-act="back">${H('back.put')}</button><button data-act="forget">${H('back.drop')}</button>`;
  if (S.next != null) g.innerHTML = `<p style="flex:1 1 240px">${esc(L('guard.text', num(S.i)))}</p><button data-act="gosave">${esc(L('guard.save', num(S.next)))}</button><button data-act="godrop">${H('guard.drop')}</button><button data-act="stay">${H('guard.stay')}</button>`;
  if (find) (document.querySelector(home)?.querySelector(find) || document.querySelector(find))?.focus({ preventScroll: true });
}
const reveal = () => document.querySelector(`#list [data-preset="${S.i}"]`)?.scrollIntoView({ block: 'nearest' });
function use(raw, info) {
  S.data = { raw, presets: Array.from({ length: COUNT }, (_, i) => decode(raw.presets.slice(i*SIZE, (i+1)*SIZE))), names: { AMP: names(raw.AMP), CAB: names(raw.CAB), DS: names(raw.DS) }, ...info };
  S.i = raw.global.length && raw.global[0] < COUNT ? raw.global[0] : 0; S.cur = stored(S.i); S.over.clear(); S.hist = []; S.view = null; S.met = 0; S.tempo = false; S.back = null; S.data.views = goodViews(info.views); S.cmp = S.next = S.imp = S.restore = S.slotUndo = S.seen = null; S.tab = 'sound'; S.sure = S.backed = false; S.um = raw.global.length >= 0xD4 ? raw.global.slice(0x3E, 0xD4) : new Uint8Array(150); S.gl = raw.global.length >= 0x1E ? raw.global.slice(0x0E, 0x1E) : Uint8Array.of(50, 0, 1, 0, 100, 0, 0, 0, 50, 0, 120, 0, 0, 0, 0, 1); S.to = (S.i + 1) % COUNT; refresh();
}

/* ---------- Connecting ---------- */
const portName = (p) => [p.manufacturer, p.name].filter(Boolean).join(' ') || L('port.none');
function busy(t, v) { $('busy').hidden = t == null; if (t != null) { $('busytext').textContent = t; $('prog').value = v; } for (const id of ['connect','open','demo','useport']) $(id).disabled = t != null; }
let lastPort = null;
/* The data stays, so you can continue after "Reconnect". */
function lose(why) { stop(); S.data.lost = true; S.data.label = L('state.lost'); draw(); say(L('lost.next', why)); }
/* Connecting while data is already on screen. */
function reconnect() {
  if (pedal) return;
  if (S.data.mine && !S.sureLink) { S.sureLink = true; return say(L('link.mine')); }
  S.sureLink = false; return connect();
}
async function connect() {
  if (!navigator.requestMIDIAccess) return say(L('link.browser'));
  if (S.data && access) { access.onstatechange = null; access = null; }
  try { access = access || await navigator.requestMIDIAccess({ sysex: true }); } catch (e) { return say(L('link.denied')); }
  watchPorts();
  const outs = [...access.outputs.values()];
  if (!outs.length) return say(L('link.noDevice'));
  const known = outs.filter(p => portName(p) === lastPort); if (known.length === 1) return start(known[0]);
  const likely = outs.filter(p => /tank|usb composite|sinco|m-?vave/i.test(portName(p)));
  if (likely.length === 1) return start(likely[0]);
  if (S.data) return say(L('link.which2'));
  $('port').innerHTML = outs.map(p => `<option value="${esc(p.id)}">${esc(portName(p))}</option>`).join(''); $('ports').hidden = false;
  say(L('link.which'));
}
async function start(out) {
  const ins = [...access.inputs.values()], input = ins.find(p => p.name === out.name && p.manufacturer === out.manufacturer) || ins.find(p => p.name === out.name) || (ins.length === 1 ? ins[0] : null);
  if (!input) return say(L('link.noInput'));
  /* When reconnecting, everything stays until the pedal has been read completely. */
  const old = S.data && { ...S, over: new Map(S.over) }, bar = old ? (t, v) => { if (t != null) progress(t, v); } : busy;
  const back = old && S.data.lost && (S.cmp || dirty()) ? { i: S.i, ...(S.cmp || { b: shown(), view: S.view }) } : null;
  stop(); S.lock = !!old; bar(L('job.link', portName(out)), 0); let err = null;
  try {
    await Promise.all([input.open(), out.open()]); pedal = new Pedal(input, out);
    const id = await pedal.identify();
    if (!/^TANK PRO/.test(id)) throw new Error(L('link.other', id.replace(/[^\x20-\x7e]/g, '?')));
    await readAll(id.replace(/^TANK PRO_?0*/, '') || L('fw.unknown'), bar); lastPort = portName(out);
    if (old && old.tab === 'stage') S.tab = 'stage';
    if (back && (S.i !== back.i || differs(shown(), back.b))) S.back = back;
  } catch (e) { err = e; stop(); if (old) Object.assign(S, old); else S.data = null; }
  if (old) { S.lock = false; $('jobbox').hidden = true; $('view').inert = document.querySelector('aside').inert = false; }
  draw(); if (err) say(L('link.failed', err.message)); else { reveal(); poll(); }
  busy(null);
}
async function readAll(fw, bar) {
  const raw = {}, step = (t, a, w) => (f) => bar(t, a + f * w);
  raw.presets = await pedal.read('presets', step(L('job.read'), 0, .85)); raw.global = await pedal.read('global');
  for (const [k, a] of [['AMP',.85],['CAB',.9],['DS',.95]]) raw[k] = await pedal.read(k, step(L('job.names'), a, .05)).catch((e) => { if (pedal.closed) throw e; return new Uint8Array(0); });
  const at = new Date(), views = await keptViews();
  use(raw, { fw, views, at: at.toISOString(), label: L('label.pedal', fw) }); await resync();
  const odd = S.data.presets.filter(p => !p.good).length;
  say(L('read.done', COUNT) + (odd ? ' ' + L('read.odd', odd) : '') + (canWrite() ? '' : ' ' + L('read.fw', fw)));
}
function stop() { clearTimeout(timer); if (S.tuner) { S.tuner = null; try { if (pedal && !pedal.closed) pedal.out.send([0xB0, 42, 0]); } catch (e) { /* already gone */ } } pend.clear(); if (pedal) pedal.close(); pedal = null; }
const typing = () => { const a = document.activeElement; return a && $('view').contains(a) && (a.tagName === 'SELECT' || (a.tagName === 'INPUT' && !['range','search'].includes(a.type))); };
let held = false, pressing = false, late = false;
/* Do not redraw during a click, or the click loses its button. */
addEventListener('pointerdown', () => { pressing = true; }, true);
for (const n of ['pointerup','pointercancel']) addEventListener(n, () => setTimeout(() => { pressing = false; if (late) { late = false; if (S.data) draw(); } }, 0), true);
const drawSafe = () => { if (pressing) late = true; else draw(); };
/* Look every second for changes made on the pedal. */
async function poll() {
  const p = pedal; if (!p) return; clearTimeout(timer);
  if (!S.lock && !pend.size && !pumping && !held && !pressing && dragFrom == null && !typing() && !document.hidden) try {
    const rev = S.rev, g = await p.part(4, READS.global[1], 1), b = await p.part(4, EDIT, SIZE), i = g[0], s = i < COUNT ? await p.part(4, i*SIZE, SIZE) : null, g2 = await p.part(4, READS.global[1], 1);
    if (p === pedal && s && g2[0] === i && rev === S.rev && !S.lock && !pressing && dragFrom == null && !typing()) {
      const moved = i !== S.i, fresh = !same(s, stored(i)), other = !same(b, S.cur) && !(performance.now() - S.touched < 2500); // the pedal may need a moment to report your own change
      if (moved) { const lost = S.over.size || S.cmp; S.i = i; S.over.clear(); S.hist = []; S.cmp = S.next = S.view = null; S.met = 0; S.tempo = false; say(L('moved', num(i)) + (lost ? ' ' + L('moved.lost') : '')); }
      if (fresh) put(i, s);
      if (!moved) settle(b);
      if (moved || fresh || other) { S.cur = b; refresh(); draw(); if (moved) reveal(); }
    }
    if (playing() && p === pedal && !held && !ccs.size) await readPlay();
    p.miss = 0;
  } catch (e) { if (p === pedal && (p.miss = (p.miss || 0) + 1) === 3) return lose(L('lost.silent')); }
  if (p === pedal) timer = setTimeout(poll, 1000);
}

/* ---------- Backup, files and sample data ---------- */
const b64 = (b) => { let s = ''; for (const x of b) s += String.fromCharCode(x); return btoa(s); };
const un64 = (s) => Uint8Array.from(atob(s), (c) => c.charCodeAt(0));
/* In the Mac app the app writes the file and reports the result; in a browser it is a normal download. */
async function download(o, name) { if (window.tankApp) return tankApp.save(name, JSON.stringify(o)); const a = document.createElement('a'); a.href = URL.createObjectURL(new Blob([JSON.stringify(o)], { type: 'application/json' })); a.download = name; a.click(); setTimeout(() => URL.revokeObjectURL(a.href), 10000); }
function backup() {
  const r = S.data.raw, now = new Date().toISOString(), o = { format: 'tank-pro-editor-backup', version: 1, firmware: S.data.fw || '', readAt: now, pedals: S.data.views }; for (const k of ['presets','global','AMP','CAB','DS']) o[k] = b64(r[k]);
  return download(o, 'tank-pro-backup-' + now.slice(0, 16).replace(/[T:]/g, '-') + '.json');
}
function readBackup(t) {
  const o = JSON.parse(t); if (o.format !== 'tank-pro-editor-backup' || o.version !== 1) throw 0;
  const raw = {}; for (const k of ['presets','global','AMP','CAB','DS']) raw[k] = un64(o[k]); const at = new Date(o.readAt); if (raw.presets.length !== SIZE*COUNT || isNaN(at)) throw 0;
  return { raw, views: o.pedals ? goodViews(o.pedals) : null, fw: String(o.firmware), date: at.toLocaleDateString(L('locale'), { day: 'numeric', month: 'long', year: 'numeric' }) };
}
async function openFile(f) { try { const b = readBackup(await f.text()); stop(); use(b.raw, { fw: b.fw, views: b.views, label: L('backup.of', b.date) }); draw(); reveal(); say(L('backup.opened')); } catch (e) { say(L('backup.bad')); } }
async function openRestore(f) { try { const b = readBackup(await f.text()); S.restore = { presets: b.raw.presets, views: b.views, date: b.date }; diffRestore(); draw(); say(L('backup.ready')); } catch (e) { say(L('backup.bad')); } }
function diffRestore() { const r = S.restore; S.sure = false; if (r) r.diff = S.data.presets.map((_, i) => i).filter(i => !same(r.presets.slice(i*SIZE, (i+1)*SIZE), stored(i))); }
const fromBackup = (i) => S.restore.views && S.restore.views[i];
const intoEditor = (rec, t, v) => { const bad = recordProblem(rec); if (bad) return say(bad); if (!allowed()) return; remember(); return job(L('job.preset'), async () => { await apply(rec, v ? v.m : onBits(decode(rec)) || 1 << 4); S.tab = 'sound'; say(L('preset.in', t, num(S.i))); }); };
async function openPreset(f) { let r, v; try { const o = JSON.parse(await f.text()); if (o.format !== 'tank-pro-editor-preset') throw 0; r = un64(o.data); v = goodViews([o.pedals])[0]; } catch (e) { return say(L('preset.bad')); } return intoEditor(r, text(r.slice(0, 16)), v); }
function restoreAll() {
  if (!allowed()) return; if (dirty()) return say(L('dirty.in', num(S.i)));
  const list = S.restore.diff.map(i => [i, S.restore.presets.slice(i*SIZE, (i+1)*SIZE), fromBackup(i)]), n = list.length;
  return job(L('job.restore'), async (step) => { try { await store(list, step); await load(S.i); say(L(n === 1 ? 'restored.1' : 'restored.n', n) + local()); } finally { diffRestore(); } });
}
function demo() {
  const D = [[L('demo.1'),[1,4,5,7,9],[0,4,5,0,0,0,0,17,0,10],96],[L('demo.2'),[1,3,4,5,9],[0,4,0,30,5,13,0,14,0,2],112],[L('demo.3'),[1,3,4,5,6,8,9],[0,1,8,31,33,27,0,14,3,2],120],[L('demo.4'),[4,5,7,8,9],[4,0,5,0,6,54,0,15,25,13],72],[L('demo.5'),[1,3,4,5,6],[0,4,0,38,3,50,0,0,0,0],140]];
  const all = new Uint8Array(SIZE*COUNT);
  for (let i = 0; i < COUNT; i++) {
    const [n, on, type, bpm] = D[i] || ['USER PRESET ' + (i+1), [4,5], [0,4,0,0,0,0,0,0,0,0], 80], b = all.subarray(i*SIZE, (i+1)*SIZE), v = view(b);
    [...n].forEach((c,k) => { b[k] = c.charCodeAt(0); }); v.setUint16(VOL, 60, true); v.setUint16(BPM, bpm, true);
    for (let m = 0; m < 10; m++) { b[ORDER+m] = m; b[ON+m] = on.includes(m) ? 1 : 0; b[TYPE+m] = type[m]; pars(m, type[m]).forEach((p,k) => v.setInt16(VALS+m*24+k*2, p[0] === 'S-Bpm' ? bpm : p[3], true)); }
    [5,4,9,8,7,6,1,18].forEach((f,k) => v.setUint32(FEET+k*4, f, true)); [0,1,3].forEach((s,k) => b.set([4, type[4], s], KNOB+k*3)); b.set([0xF1,0,0,0,0,0,100,0], EXP); b.set([0,type[0],0,0,0,0,100,0], EXP+8); b[TAIL] = 12; b.set([78,71,68,52], 0x16C);
  }
  stop(); const none = new Uint8Array(0); use({ presets: all, global: none, AMP: none, CAB: none, DS: none }, { demo: true, label: L('demo.label') }); draw(); say(L('demo.open'));
}

/* ---------- Controls ---------- */
let pickFor = null;
const pick = (accept, fn) => { pickFor = fn; $('pick').accept = accept; $('pick').value = ''; $('pick').click(); };
$('pick').onchange = (e) => { if (e.target.files[0] && pickFor) pickFor(e.target.files[0]); };
$('connect').onclick = connect; $('useport').onclick = () => start(access.outputs.get($('port').value)); $('open').onclick = () => pick('.json', openFile); $('demo').onclick = demo; $('undoslot').onclick = undoSlot;
const home = () => { if ((pedal || S.data.lost) && (S.cmp || dirty()) && !S.leaving) { S.leaving = true; return say(L('leave')); } S.leaving = false; stop(); S.data = null; $('ports').hidden = true; draw(); say(L('idle')); };
const act = {
  home, link: reconnect, forget: () => { S.back = null; draw(); },
  back: () => {
    const w = S.back; if (!allowed()) return; if (S.i !== w.i && dirty()) return say(L('dirty.in', num(S.i)));
    return job(L('job.back'), async () => { if (S.i !== w.i) await load(w.i); remember(); await apply(w.b, w.view); S.back = null; say(L('back.done', num(w.i))); });
  },
  undo, compare, tap, discard, save: () => save(), loadmodel: loadModel, bankfeet: feetToBank, copy: () => organise('copy'), swap: () => organise('swap'), all: restoreAll,
  ctlfind: findCtl, ctlpc: () => { CTL.pc = !CTL.pc; keepCtl(); draw(); },
  learn: () => { if (S.learn) S.learn = ''; else { if (!ctlPort) return say(L('ctl.first')); S.learn = $('learnto').value; } draw(); },
  clearloop: () => { S.clear = true; draw(); }, keeploop: () => { S.clear = false; draw(); },
  left: () => beside(-1), right: () => beside(1),
  hide: () => { hide(S.block); draw(); }, viewall: () => { setView(1023); draw(); }, viewon: () => { S.met = 0; setView(onBits(S.now) || 1 << 4); draw(); },
  reset: () => { const b = S.block; if (change(pars(b, S.now.type[b]).map((p, k) => [VALS + b*24 + k*2, le16(p[0] === 'S-Bpm' ? S.now.bpm : p[3])]))) { draw(); say(L('defaults.done', LABEL[b])); } },
  gosave: () => { if (S.cmp) { S.next = null; draw(); return say(L('cmp.click')); } const n = S.next; S.next = null; save(n); }, godrop: () => { const n = S.next; S.next = null; job(L('job.preset'), () => load(n)); }, stay: () => { S.next = null; draw(); },
  useslot: () => { const m = M.indexOf(S.kind); if (allowed()) reveals(m); return setType(m, S.slot); }, pickmodel: () => pick(S.kind === 'CAB' ? '.wav,.json' : '.nam,.json', chooseModel), noimp: () => { S.imp = null; draw(); },
  backup: async () => { try { await backup(); S.backed = true; say(L('backup.saved')); } catch (e) { say(e.message); } }, restore: () => pick('.json', openRestore), sure: () => { S.sure = true; draw(); }, notall: () => { S.sure = false; draw(); },
  one: () => { const i = +$('one').value; intoEditor(S.restore.presets.slice(i*SIZE, (i+1)*SIZE), L('backup.preset'), fromBackup(i)); },
  export: async () => { try { await download({ format: 'tank-pro-editor-preset', version: 1, data: b64(shown()), pedals: { n: S.now.name, m: inView() } }, 'tank-pro-' + num(S.i) + '-' + (S.now.name.replace(/[^\w-]+/g, '-') || 'preset') + '.json'); say(L('preset.exported')); } catch (e) { say(e.message); } }, import: () => pick('.json', openPreset),
  reread: () => { if (dirty() || S.cmp) return say(L('dirty.any')); const b = S.backed; job(L('job.reread'), async (step) => { await readAll(S.data.fw, (t, f) => step(f, t)); S.backed = b; }); }
};
document.addEventListener('click', (e) => {
  const b = e.target.closest('button'); if (!b || !S.data || S.lock) return; const d = b.dataset; if (d.act !== 'home') S.leaving = false;
  if (d.act) return act[d.act]();
  if (d.bk) { S.bank = +d.bk; return drawList(); }
  if (d.cc) { const [n, v] = d.cc.split(':').map(Number); if (control(n, v)) { if (n === 40 || n === 41) S.screen = n; if (n === 17) S.clear = false; draw(); if (!pedal && ![11, 13].includes(n) && n < 18 || !pedal && n > 24) say(L('play.demo')); } return; }
  if (d.part) { S.part = d.part; S.learn = ''; if (S.part === 'mac') findCtl(); return draw(); }
  if (d.unlink) { CTL.links.splice(+d.unlink, 1); keepCtl(); return draw(); }
  if (d.ucc) { S.cc = +d.ucc; return draw(); }
  if (d.own) { S.kind = M[d.own]; S.slot = Math.min(89, S.now.type[d.own]); S.lq = ''; S.imp = null; S.tab = 'lib'; return draw(); }
  if (d.tab) { S.tab = d.tab; S.listed = null; } else if (d.preset) return go(+d.preset); else if (d.block) { S.block = +d.block; S.mq = ''; showOnPedal(S.block); } else if (d.sw) toggle(+d.sw); else if (d.vis) { if (visible(+d.vis)) hide(+d.vis); else if (S.cmp) return say(L('cmp.first')); else { reveals(+d.vis); showOnPedal(+d.vis); say(L('show.done', LABEL[d.vis])); } } else if (d.model) return setType(S.block, +d.model);
  else if (d.flip) { const m = +d.m, p = pars(m, S.now.type[m])[d.flip]; setVal(m, +d.flip, S.now.vals[m][d.flip] === p[2] ? p[1] : p[2]); }
  else if (d.kind) { S.kind = d.kind; S.slot = 0; S.lq = ''; S.imp = null; } else if (d.slot) { if (S.slot !== +d.slot) S.imp = null; S.slot = +d.slot; } else if (d.jump) { S.block = M.indexOf(S.kind); S.tab = 'sound'; draw(); return go(+d.jump); } else if (d.bank) return go((S.i + +d.bank + COUNT) % COUNT); else return;
  if (d.tab === 'files') diffRestore(); if (d.tab && playing()) openPlay(); if (d.tab === 'midi') openMidi(); draw(); if (d.tab && (d.tab === 'stage' || !$('nav').contains(b))) focusTab(d.tab);
});
/* The stage view covers everything: focus goes to "Close", and back to the menu afterwards. */
function focusTab(t) { if (t === 'stage') document.querySelector('.live [data-tab=sound]')?.focus({ preventScroll: true }); else $('nav').querySelector(`[data-tab=${t}]`)?.focus({ preventScroll: true }); }
const closeSheet = () => { if (!S.data || S.lock || S.tab === 'sound') return; S.tab = 'sound'; draw(); focusTab('sound'); };
addEventListener('keydown', (e) => { if (e.key === 'Escape') closeSheet(); });
addEventListener('resize', fit); $('hello').innerHTML = [3, 4, 5, 8, 9].map(mini).join(''); fit();
$('q').oninput = (e) => { S.q = e.target.value; drawList(); };
const V = $('view'), numIn = (el, a, z) => Math.max(a, Math.min(z, Math.round(+el.value) || 0));
let typed = null;
V.addEventListener('input', (e) => {
  const t = e.target, d = t.dataset;
  if (t.id === 'dq') { S.dq = t.value; paint($('pats'), patternList()); } else if (t.id === 'lq') { S.lq = t.value; drawSlots(); } else if (t.id === 'mq') { S.mq = t.value; paint($('models'), modelList()); } else if (t.id === 'impname') S.imp.name = t.value = clean(t.value, 13);
  else if (t.id === 'name') { const n = t.value = clean(t.value, 16), b = Array.from({ length: 17 }, (_, i) => i < n.length ? n.charCodeAt(i) : 0); change([[0, b]], typed === S.i); typed = S.i; drawList(); }
  else if (d.top) { TOP[d.top][3](+t.value, held); draw(); }
  else if (d.knob) { setVal(+d.m, +d.knob, +t.value, held); draw(); }
});
V.addEventListener('change', (e) => {
  const t = e.target, d = t.dataset;
  if (t.id === 'name') { typed = null; return; }
  if (t.id === 'ctlport') { CTL.name = t.value; attachCtl(); keepCtl(); return draw(); }
  if (t.id === 'learnto') { S.learnTo = t.value; if (S.learn) S.learn = t.value; return; }
  if (t.id === 'usercc') { if (t.value === 'other') return; const [m, k] = t.value.split(':').map(Number); return setUserCc(S.cc, t.value ? [m, S.now.type[m], k] : [0, 0, 0]); }
  if (t.id === 'to') { S.to = +t.value; return; }
  if (t.id === 'vol') change([[VOL, le16(numIn(t, 0, 100))]]); else if (t.id === 'bpm') setBpm(numIn(t, 40, 240));
  else if (d.foot) change([[FEET + d.foot*4, [+t.value, 0, 0, 0]]]);
  else if (d.kn) { const [m, k] = t.value.split(':').map(Number); if (k !== undefined) change([[KNOB + d.kn*3, [m, S.now.type[m], k]]]); }
  else if (d.exp) { const [m, k] = t.value.split(':').map(Number), p = k === undefined ? (m === 243 ? [0,40,240] : [0,0,100]) : pars(m, S.now.type[m])[k]; change([[EXP + d.exp*8, [m, k === undefined ? 0 : S.now.type[m], k || 0, 0, ...le16(p[1]), ...le16(p[2])]]]); }
  else if (d.min || d.max) { const i = +(d.min || d.max), p = reach(i); change([[EXP + i*8 + (d.min ? 4 : 6), le16(numIn(t, p[1], p[2]))]]); }
  else return;
  drawSafe();
});
V.addEventListener('pointerdown', (e) => {
  const t = e.target.closest('input[data-knob],input[data-top]'); if (!t || e.button) return; e.preventDefault(); t.focus();
  const m = +t.dataset.m, k = +t.dataset.knob, own = TOP[t.dataset.top], p = own || pars(m, S.now.type[m])[k], v = own ? own[4]() : S.now.vals[m][k], set = own ? own[3] : (n, keep) => setVal(m, k, n, keep), y = e.clientY, x = e.clientX; let last = v, first = true; held = true; document.body.classList.add('turning');
  const mv = (ev) => { if (!ev.buttons) return up(); const n = Math.max(p[1], Math.min(p[2], Math.round(v + (y - ev.clientY + ev.clientX - x) * (p[2] - p[1]) / (ev.shiftKey ? 600 : 160)))); if (n !== last) { if (!set(n, !first)) return up(); last = n; first = false; draw(); } };
  const up = () => { held = false; document.body.classList.remove('turning'); removeEventListener('pointermove', mv); removeEventListener('pointerup', up); removeEventListener('pointercancel', up); };
  addEventListener('pointermove', mv); addEventListener('pointerup', up); addEventListener('pointercancel', up);
});
V.addEventListener('dblclick', (e) => { const t = e.target.closest('input[data-knob]'); if (t) { const m = +t.dataset.m, k = +t.dataset.knob; setVal(m, k, pars(m, S.now.type[m])[k][3]); draw(); } });
let dragFrom = null;
V.addEventListener('dragstart', (e) => { const b = e.target.closest('.modbox'); if (b) { dragFrom = +b.dataset.at; e.dataTransfer.effectAllowed = 'move'; e.dataTransfer.setData('text/plain', ''); } });
V.addEventListener('dragover', (e) => { if (dragFrom != null && e.target.closest('.modbox')) e.preventDefault(); });
V.addEventListener('drop', (e) => { const b = e.target.closest('.modbox'); if (b && dragFrom != null) { e.preventDefault(); move(dragFrom, +b.dataset.at); } dragFrom = null; });
V.addEventListener('dragend', () => { dragFrom = null; });
/* The Mac app asks this before the window closes. */
function closeState() { return S.lock ? 'busy' : S.data && !S.data.demo && (S.cmp || dirty()) ? 'changed' : ''; }
if (window.tankApp) { document.body.classList.add('app'); document.querySelector('#start li:last-child').textContent = L('start.link'); }
addEventListener('beforeunload', (e) => { if (S.lock || (pedal && S.data && (S.cmp || dirty()))) e.preventDefault(); });
