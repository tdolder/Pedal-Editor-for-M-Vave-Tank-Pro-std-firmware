// Simulated pedal for the test: presets in RAM and flash, edit buffer and model memory.
window.sent = []; window.mode = 'ok'; window.fwid = 'TANK PRO_040'; window.pn = 'USB Composite Device'; window.drop = 0;
window.pars0 = (m, t) => P[C[M[m]][t][1]];
window.mk = () => {
  demo();
  const m = S.data.raw.presets.slice(), g = new Uint8Array(0xEE), usr = new Uint8Array(0x21C000), ds = new Uint8Array(420);
  g[0] = g[1] = 8;
  C.DS.slice(0, 30).forEach((x, i) => [...x[0]].slice(0, 13).forEach((c, k) => { ds[i*14+k] = c.charCodeAt(0); }));
  for (const [k, s] of Object.entries(SLOTS)) for (let i = 0; i < 90; i++) {
    const o = s.base + i*s.step;
    [...(k === 'AMP' ? 'AM4' : 'CAB')].forEach((c, j) => { usr[o+j] = c.charCodeAt(0); });
    [...((C[k][i] || ['Slot ' + i])[0])].slice(0, 13).forEach((c, j) => { usr[o+4+j] = c.charCodeAt(0); });
    for (let j = 24; j < 6000; j++) usr[o+j] = (j*7+i) & 255;
  }
  window.dev = { ram: m, flash: m.slice(), edit: m.slice(8*SIZE, 9*SIZE), g, usr, ds, stage: new Uint8Array(0x4000) };
  const st = dev.style = new Uint8Array(0x8000).fill(255), sv = view(st); [...'drumd'].forEach((c, i) => { st[i] = c.charCodeAt(0); }); st.fill(0, 5, 8); for (let i = 0; i < 100; i++) { const at = 0x328 + i*40; sv.setUint32(8 + i*8, at, true); sv.setUint32(12 + i*8, 40, true); st.fill(0, at, at + 18); [...(i + 1 + 'Rock_' + (60 + i))].forEach((c, k) => { st[at + k] = c.charCodeAt(0); }); }
  g.set([53, 0, 0, 1, 100, 0, 0, 0, 50, 0, 49, 0, 0, 0, 14, 0], 0x0E);
  act.home();
};
window.devList = (k) => { const s = SLOTS[k], b = new Uint8Array(1260); for (let i = 0; i < 90; i++) b.set(dev.usr.slice(s.base+i*s.step+4, s.base+i*s.step+17), i*14); return b; };
window.devLoad = (i) => { dev.g[0] = dev.g[1] = i; dev.edit = dev.ram.slice(i*SIZE, (i+1)*SIZE); };
function answer(r) {
  const ack = (x) => frame(0, [x]);
  if (r.cmd === 0x11) return frame(0x11, [...fwid].map(c => c.charCodeAt(0)).concat(Array(27 - fwid.length).fill(0)));
  const a = r.p[0], off = (r.p[1] | r.p[2]<<8 | r.p[3]<<16 | r.p[4]<<24) >>> 0, n = r.p[5] | r.p[6]<<8, sel = off >>> 28, lo = off & 0xfffffff;
  if (r.cmd === 0x23) {
    if (a === 4 && sel === 7 && lo === 0x100000 && n === 6) return frame(0x23, [...r.p, 50, 0, 0, window.tun ? 1 : 0, ...(window.tun ? window.tune || [255, 0] : [0, 0])]);
    const src = { '4:0': dev.ram, '4:1': dev.edit, '4:2': dev.g, '6:0': dev.style, '5:7': dev.usr, '5:8': devList('CAB'), '5:9': devList('AMP'), '5:10': dev.ds }[a + ':' + sel];
    return src && lo + n <= src.length && n <= 1024 ? frame(0x23, [...r.p, ...src.slice(lo, lo+n)]) : ack(1);
  }
  if (r.cmd !== 0x22 || mode === 'nack') return ack(1);
  const x = r.p.slice(8), key = a + ':' + sel;
  if (key === '4:0') dev.ram.set(x, lo);
  else if (key === '4:1') { dev.edit.set(x, lo); if (lo >= TYPE && lo < TYPE+10) { const m = lo - TYPE; setTimeout(() => pars0(m, x[0]).forEach((p, k) => dev.edit.set(le16(p[3]), VALS+m*24+k*2)), 60); } }
  else if (key === '4:2') { dev.g.set(x, lo); if (lo === 0x18 && dev.g[0x1D]) dev.edit.set([x[0], 0], BPM); }
  else if (key === '4:14') devLoad(lo);
  else if (key === '4:15') dev.flash = dev.ram.slice();
  else if (key === '5:0') dev.stage.set(x, lo);
  else if (key === '5:10') dev.edit[TYPE + (x[0] === 1 ? 4 : 5)] = 255;
  else if (key === '5:15') { const k = lo >> 8 ? 'CAB' : 'AMP', sl = lo & 255, s = SLOTS[k]; setTimeout(() => { dev.usr.set(dev.stage.slice(0, FILES[tag(dev.stage)]), s.base+sl*s.step); dev.edit[TYPE+M.indexOf(k)] = sl; }, 500); }
  else return ack(1);
  return ack(0);
}
{
  const inp = { id: 'i', manufacturer: '', state: 'connected', open: async () => {} };
  const out = { id: 'o', manufacturer: '', state: 'connected', open: async () => {}, send(d) {
    if (d[0] === 0xB0) { const [, n, v] = d, g = dev.g; (window.ccSent = window.ccSent || []).push([n, v]); if (n === 42) window.tun = v > 0; else if (n === 11) g[0x1C] = v; else if (n === 13) g[0x1D] = v ? 1 : 0; else if (n === 18) g[0x0E] = v*100/127|0; else if (n === 19) g[0x12] = v*100/127|0; else if (n === 20) g[0x11] = [0,3,2,1][v >> 5]; else if (n === 22) g[0x10] = v ? 1 : 0; else if (n === 23) g[0x13] = v ? 1 : 0; else if (n === 24) g[0x13] = v ? 2 : 0; return; }
    const r = parse(unpack(d)); sent.push(r); if (mode === 'dead') return;
    const rep = answer(r); if (drop > 0) { drop--; return; }
    setTimeout(() => inp.onmidimessage && inp.onmidimessage({ data: Uint8Array.from(pack(rep)) }), 1);
  } };
  navigator.requestMIDIAccess = async () => {
    inp.name = out.name = pn; const o = [['o', out]]; if (window.extra) o.push(['z', { id: 'z', name: 'Keyboard', manufacturer: '' }]);
    window.ctl = window.ctl || { id: 'c', name: 'Voetpedaal', manufacturer: '', state: 'connected', open: async () => {} }; window.hear = (...d) => ctl.onmidimessage && ctl.onmidimessage({ data: Uint8Array.from(d) });
    return window.acc = { inputs: new Map([['i', inp], ['c', ctl]]), outputs: new Map(o) };
  };
}
