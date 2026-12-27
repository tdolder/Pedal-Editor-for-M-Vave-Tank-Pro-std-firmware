// Lets the current editor (0.25) work with its simulated pedal and keeps what it sees, so the Swift core can be compared with it.
// node tools/fixtures.js <folder "editor"> <screenshot folder>
const { chromium } = require('playwright'), fs = require('fs'), path = require('path'), { pathToFileURL } = require('url');
const [E, SHOTS] = process.argv.slice(2);
(async () => {
  const b = await chromium.launch(), p = await b.newPage({ viewport: { width: 1400, height: 760 } });
  await p.addInitScript(() => { window.tankLanguage = 'en'; });
  await p.goto(pathToFileURL(path.join(E, 'tank-pro-editor.html')).href);
  await p.addScriptTag({ path: path.join(E, 'tests', 'mock.js') });
  const out = await p.evaluate(async () => {
    const hex = (b) => [...b].map(x => x.toString(16).padStart(2, '0')).join(''), o = {};
    o.messages = [[], [0], [255, 1, 128, 7], Array.from({ length: 1023 }, (_, i) => i * 37 & 255)].map(d => ({ data: hex(d), packed: hex(pack(frame(0x23, d))) }));
    mk(); // sample data in a simulated pedal
    // Awkward presets too: other order, negative values, unknown models, strange names, unknown format
    for (let i = 5; i < COUNT; i++) { const at = i * SIZE; for (let k = VALS; k < EXP; k++) dev.ram[at + k] = (i * 31 + k * 17) & 255; for (let m = 0; m < 10; m++) { dev.ram[at + ORDER + m] = (m * 3 + i) % 10; dev.ram[at + ON + m] = (i >> m % 7) & 1; dev.ram[at + TYPE + m] = (i * 7 + m * 13) & 255; } if (i % 9 === 0) dev.ram[at + 3] = 200; if (i === 50) dev.ram[at + ORDER] = 9; if (i === 51) dev.ram[at + 0x16C] = 0; }
    dev.edit = dev.ram.slice(8 * SIZE, 9 * SIZE); dev.edit[VOL] = 77; dev.g[0] = 8;
    await connect(); for (let n = 0; n < 200 && !pedal; n++) await sleep(50); await sleep(300);
    o.pedal = { ram: b64(dev.ram), edit: b64(dev.edit), global: b64(dev.g), CAB: b64(devList('CAB')), AMP: b64(devList('AMP')), DS: b64(dev.ds), firmware: fwid };
    o.asked = sent.slice(0, 60).map(r => hex([r.cmd, ...r.p])).slice(0, 55);
    o.sounding = { index: S.i, volume: S.now.vol, name: S.now.name };
    o.presets = S.data.presets.map((d, i) => ({ name: d.name, good: d.good, volume: d.vol, tempo: d.bpm, order: d.order, on: d.on, label: num(i), blocks: d.type.map((t, m) => ({ model: modelName(M[m], t), values: pars(m, t).map((q, k) => [q[0] + (isEq(m, q) ? ' Hz' : ''), String(show(m, q, d.vals[m][k])), frac(q, d.vals[m][k])]) })) }));
    // The same work in both editors: after every step the preset on screen and the one in the pedal are kept.
    stop(); mk(); dev.ram[40 * SIZE + ON + 6] = 1; dev.flash = dev.ram.slice(); await connect(); for (let n = 0; n < 200 && !pedal; n++) await sleep(50); await sleep(100);
    o.work = { ram: b64(dev.ram), index: S.i, steps: [] }; const from = sent.length;
    const quiet = async () => { for (let n = 0; n < 400 && (S.lock || pumping || pend.size); n++) await sleep(5); }, step = async (name, f) => { await f(); await quiet(); o.work.steps.push({ name, index: S.i, on: dev.g[0], shown: b64(shown()), edit: b64(dev.edit), dirty: dirty(), seen: seen() }); };
    await step('go 2', () => go(2)); await step('value', () => { setVal(4, 1, 73); setVal(4, 1, 75, true); }); await step('toggle', () => toggle(8)); await step('model', () => setType(4, 7));
    await step('tempo', async () => { setVal(8, pars(8, S.now.type[8]).findIndex(p => p[0] === 'Sync'), 1); toggle(8); setBpm(133); await sleep(1500); });
    await step('order', () => move(1, 4)); await step('beside', () => { S.block = 5; beside(-1); }); await step('volume', () => change([[VOL, le16(41)]])); await step('name', () => change([[0, Array.from({ length: 17 }, (_, i) => 'Nieuw geluid'.charCodeAt(i) || 0)]]));
    await step('undo', () => undo()); await step('undo 2', () => undo()); await step('compare', () => compare()); await step('refused', () => { setVal(4, 0, 1); }); await step('mine', () => compare()); await step('reset', () => { S.block = 9; act.reset(); });
    await step('hide', () => hide(9)); await step('rename', () => change([[0, Array.from({ length: 17 }, (_, i) => 'Klaar'.charCodeAt(i) || 0)]])); await step('save', () => save()); await step('value 2', () => setVal(4, 0, 5)); await step('discard', () => discard());
    await step('negative', () => setVal(6, 0, -7)); await step('guard', () => go(40)); await step('drop', () => act.godrop()); await step('own', () => { setVal(4, 2, 9); go(3); }); await step('save and go', () => act.gosave());
    o.work.writes = sent.slice(from).filter(r => r.cmd === 0x22).map(r => hex(r.p)); o.work.ramAfter = b64(dev.ram); o.work.flashAfter = b64(dev.flash); o.work.views = JSON.stringify(S.data.views); stop();
    // Drums, looper and tuner: what the screen shows, what the pedal has and what was sent.
    mk(); window.ccSent = []; await connect(); for (let n = 0; n < 200 && !pedal; n++) await sleep(50); await sleep(100); sent.length = 0;
    const tab = (t) => document.querySelector(`#nav [data-tab=${t}]`).click(), click = (c) => document.querySelector(`[data-cc="${c}"]`).click();
    o.play = { steps: [] }; const play = async (name, f, ms = 60) => { await f(); await sleep(ms); for (let n = 0; n < 400 && (S.lock || pumping || pend.size || ccBusy); n++) await sleep(5);
      o.play.steps.push({ name, shown: b64(S.gl), pedal: b64(dev.g.slice(0x0E, 0x1E)), tempo: S.now.bpm, edit: dev.edit[BPM], controls: ccSent.splice(0), writes: sent.splice(0).filter(r => r.cmd === 0x22 && r.p[4] === 0x20).map(r => hex(r.p)), tuner: !!window.tun }); };
    await play('drums', async () => { tab('drums'); for (let n = 0; n < 400 && S.data.pats?.length !== 100; n++) await sleep(10); }); o.play.patterns = Array.from({ length: 100 }, (_, i) => pattern(i));
    await play('pattern', () => click('11:20')); await play('start', () => click('12:127')); await play('volume', () => TOP.drumvol[3](37)); await play('own tempo', () => TOP.drumbpm[3](88)); await play('sync', () => click('13:127'));
    await play('shared tempo', () => TOP.drumbpm[3](133), 1500); await play('preset tempo', () => setBpm(140), 1500); await play('no sync', () => click('13:0')); await play('own again', () => TOP.drumbpm[3](70), 700); await play('stop', () => click('12:0')); await play('screen', () => click('40:127'));
    await play('looper', () => tab('looper')); await play('levels', () => { TOP.loopplay[3](60); TOP.looprec[3](33); }); await play('end', () => click('22:127')); await play('auto', () => click('20:64')); await play('drums on', () => click('23:127')); await play('drums stop', () => click('24:127')); await play('drums off', () => click('24:0'));
    await play('record', () => click('15:127')); await play('stop loop', () => click('16:127')); await play('clear', () => { act.clearloop(); click('17:127'); }); await play('looper screen', () => click('41:127')); await play('tuner', () => tab('tuner'), 300); await play('sound', () => tab('sound'), 200); stop();
    // Footswitches, slots, files, controllers and own models. Files go to a list instead of the disk.
    const files = []; download = async (o, name) => { files.push([name, JSON.stringify(o)]); }; // eslint-disable-line no-func-assign
    const hash = (b) => { let h = 0x811c9dc5; for (const x of b) h = Math.imul(h ^ x, 0x01000193) >>> 0; return h.toString(16); }, file = (name, data) => ({ name, text: async () => typeof data === 'string' ? data : new TextDecoder().decode(data), arrayBuffer: async () => data.buffer });
    const D = [1, 3, 7, 17, 41, 101, 239], nam = JSON.stringify({ architecture: 'SlimmableContainer', config: { submodels: [{ model: { config: { layers: [{ kernel_sizes: [...Array(14).fill(6), 15, 15, ...Array(7).fill(6)], dilations: [...D, ...D, 1, 13, ...D], channels: 3, head: { kernel_size: 16 } }] }, weights: Array.from({ length: 1871 }, (_, i) => Math.sin(i * 12.9898) / 2) } }, { other: 'shape' }] } });
    const wav = (rate, bits, kind, channels, n = 3000) => { const w = bits / 8, b = new DataView(new ArrayBuffer(44 + n * w * channels)), put = (o, t) => [...t].forEach((c, i) => b.setUint8(o + i, c.charCodeAt(0)));
      put(0, 'RIFF'); b.setUint32(4, 36 + n * w * channels, true); put(8, 'WAVEfmt '); b.setUint32(16, 16, true); b.setUint16(20, kind, true); b.setUint16(22, channels, true); b.setUint32(24, rate, true); b.setUint32(28, rate * w * channels, true); b.setUint16(32, w * channels, true); b.setUint16(34, bits, true); put(36, 'data'); b.setUint32(40, n * w * channels, true);
      for (let i = 0; i < n * channels; i++) { const x = .9 * Math.sin(i * 78.233) * Math.exp(-i / 200 / channels), o = 44 + i * w; if (kind === 3) b.setFloat32(o, x, true); else if (bits === 16) b.setInt16(o, Math.round(x * 32767), true); else if (bits === 32) b.setInt32(o, Math.round(x * 2147483647), true); else { const v = Math.round(x * 8388607); b.setUint8(o, v & 255); b.setUint8(o + 1, v >> 8 & 255); b.setInt8(o + 2, v >> 16); } } return new Uint8Array(b.buffer); };
    const wavs = { '44100 24': wav(44100, 24, 1, 1), '48000 24': wav(48000, 24, 1, 1), '96000 16 stereo': wav(96000, 16, 1, 2, 6000), '22050 32': wav(22050, 32, 1, 1, 700), '48000 float': wav(48000, 32, 3, 1, 1500) };
    const silent = wav(44100, 16, 1, 1, 50).fill(0, 44), odd = wav(44100, 16, 1, 1, 50); odd[34] = 12; const slow = wav(44100, 16, 1, 1, 50); slow[24] = 1; slow[25] = 0;
    const no = (f) => { try { f(); return 'accepted'; } catch (e) { return e.message; } };
    o.manage = { nam, wavs: Object.fromEntries([...Object.entries(wavs), ['silent', silent], ['odd', odd], ['slow', slow]].map(([k, w]) => [k, b64(w)])), converted: { nam: b64(namBuffer(JSON.parse(nam))), ...Object.fromEntries(Object.entries(wavs).map(([k, w]) => { const x = wavSamples(w.buffer); return [k, b64(cabBuffer(to44(x.x, x.rate)))]; })) },
      refused: Object.fromEntries([['silent', silent], ['odd', odd], ['slow', slow]].map(([k, w]) => [k, no(() => { const x = wavSamples(w.buffer); cabBuffer(to44(x.x, x.rate)); })])), steps: [] };
    mk(); window.ccSent = []; await connect(); for (let n = 0; n < 200 && !pedal; n++) await sleep(50); await sleep(100); sent.length = 0; const usual = b64(S.data.raw.presets); o.manage.ram = usual;
    const manage = async (name, f, ms = 20) => { const had = files.length; await f(); await sleep(ms); for (let n = 0; n < 800 && (S.lock || pumping || pend.size || ccBusy || ctlBusy); n++) await sleep(5);
      const w = sent.splice(0).filter(r => r.cmd === 0x22), f1 = files.length > had && files.at(-1);
      o.manage.steps.push({ name, index: S.i, shown: b64(shown()), edit: b64(dev.edit), ram: hash(dev.ram), flash: hash(dev.flash), models: hash(dev.usr), controllers: b64(S.um), dirty: dirty(), seen: seen(), views: S.data.presets.map((_, i) => [i, viewOf(i)]).filter(x => x[1] != null), message: $('msg').textContent, writes: w.map(r => r.p.length > 30 ? hash(r.p) : hex(r.p)), controls: ccSent.splice(0), file: f1 ? f1[0] : null, content: f1 && !f1[0].includes('backup') ? f1[1] : null }); };
    const foot = (k, v) => change([[FEET + k * 4, [v, 0, 0, 0]]]), pickIn = (q, v) => { const e = document.querySelector(q); e.value = v; e.dispatchEvent(new Event('change', { bubbles: true })); };
    await manage('feet', () => { tab('feet'); pickIn('[data-foot="0"]', '16'); pickIn('[data-foot="6"]', '20'); }); await manage('knob', () => pickIn('[data-kn="1"]', '8:0')); await manage('pedal 1', () => { pickIn('[data-exp="0"]', '4:0'); pickIn('[data-max="0"]', '70'); }); await manage('pedal 2', () => { pickIn('[data-exp="1"]', '243'); TOP.min1[3](60); TOP.min1[3](75, true); }); await manage('undo range', () => undo()); await manage('beyond', () => pickIn('[data-max="1"]', '900'));
    await manage('dirty copy', () => { S.to = 10; organise('copy'); }); await manage('save feet', () => save()); await manage('bank feet', () => feetToBank()); await manage('feet back', () => undoSlot());
    await manage('same slot', () => { S.to = S.i; organise('copy'); }); await manage('view', () => { tab('sound'); reveals(9); }); await manage('copy', () => { S.to = 10; organise('copy'); }); await manage('copy back', () => undoSlot()); await manage('swap', () => { S.to = 11; organise('swap'); }); await manage('swap back', () => undoSlot()); await manage('swap again', () => { S.to = 12; organise('swap'); });
    await manage('export', () => { setVal(4, 0, 33); return act.export(); }); const preset = files.at(-1)[1]; await manage('drop', () => discard()); await manage('go', () => go(20)); await manage('import', () => openPreset(file('x.json', preset))); await manage('save import', () => save()); await manage('bad file', () => openPreset(file('x.json', '{"format":"tank-pro-editor-preset","data":"AAAA"}'))); await manage('no file', () => openPreset(file('x.json', 'nonsense')));
    const whole = JSON.stringify({ format: 'tank-pro-editor-backup', version: 1, firmware: '40', readAt: '2026-12-26T10:11:12.345Z', pedals: S.data.presets.map((p, i) => i === 12 ? { n: decode(un64(usual).slice(i * SIZE)).name, m: 0x3F } : null), presets: usual, global: b64(S.data.raw.global), AMP: '', CAB: '', DS: '' }); o.manage.backup = whole;
    await manage('open backup', () => openRestore(file('b.json', whole))); await manage('one', () => { tab('files'); return act.one(); }); await manage('dirty restore', () => restoreAll()); await manage('drop 2', () => discard()); await manage('restore', () => restoreAll()); await manage('undo restore', () => undoSlot()); await manage('bad backup', () => openRestore(file('b.json', preset)));
    await manage('reread', () => { dev.ram[40 * SIZE + VOL] = 11; act.reread(); });
    await manage('cc', () => setUserCc(3, [4, S.now.type[4], 1])); await manage('cc last', () => setUserCc(49, [8, S.now.type[8], 0])); await manage('cc off', () => setUserCc(3, [0, 0, 0]));
    S.kind = 'AMP'; S.slot = 88; await manage('nam chosen', () => chooseModel(file('A long name.for a capture.nam', nam))); await manage('nam', () => { S.imp.name = 'Test amp'; return loadModel(); }); const kept = files.at(-1)[1]; await manage('used', async () => { reveals(4); await setType(4, 88); }); await manage('dirty load', async () => { await chooseModel(file('k.json', kept)); return loadModel(); }); await manage('drop 3', () => discard()); await manage('old model', () => loadModel());
    await manage('a1', () => chooseModel(file('a.nam', '{"architecture":"WaveNet"}'))); await manage('no nam', () => chooseModel(file('a.nam', 'RIFF'))); await manage('other json', () => chooseModel(file('a.json', preset))); S.kind = 'CAB'; S.slot = 57; await manage('other kind', () => chooseModel(file('a.json', kept))); await manage('stereo', () => chooseModel(file('Room.wav', wavs['96000 16 stereo']))); await manage('ir', () => loadModel());
    // A controller on the computer
    const link = (to, d) => { S.learn = to; ctlHear(d); }; await manage('learn', () => { tab('midi'); link('vol', [0xB2, 20, 5]); link('sw:4', [0xB0, 21, 127]); link('next', [0x90, 60, 100]); link('par:4:0', [0xB0, 22, 1]); link('looprec', [0xB0, 23, 127]); link('patprev', [0xC1, 5]); });
    await manage('turn', async () => { for (let v = 0; v < 128; v++) ctlHear([0xB2, 20, v]); await sleep(100); }); await manage('switch', () => { ctlHear([0xB0, 21, 0]); ctlHear([0xB0, 21, 127]); }); await manage('hold', () => { ctlHear([0xB0, 23, 0]); ctlHear([0xB0, 23, 127]); ctlHear([0xB0, 23, 100]); }); await manage('value', async () => { ctlHear([0xB0, 22, 100]); await sleep(100); }); await manage('not linked', () => ctlHear([0xB0, 99, 127])); await manage('pattern', () => ctlHear([0xC1, 5]));
    await manage('two steps', () => { ctlHear([0x90, 60, 90]); ctlHear([0x80, 60, 0]); ctlHear([0x90, 60, 90]); ctlHear([0x90, 60, 0]); }); await manage('program', () => ctlHear([0xC0, 40])); await manage('last one', () => { for (const i of [1, 2, 3, 4]) ctlHear([0xC0, i]); }); await manage('undo turn', async () => { await sleep(1600); for (let v = 60; v < 90; v++) ctlHear([0xB2, 20, v]); await sleep(100); await undo(); });
    o.manage.links = JSON.stringify(CTL); CTL.links = []; stop();
    demo(); o.sample = b64(S.data.raw.presets);
    demo(); o.boards = [];
    return o;
  });
  // The board in different windows and with different pedals
  for (const [w, h] of [[1400, 760], [960, 600], [1700, 1200], [1000, 1000]]) {
    await p.setViewportSize({ width: w, height: h });
    for (const show of [0x3FF, 0x2B2, 0x010, 0x3F7]) {
      out.boards.push(await p.evaluate((show) => {
        S.data.views[S.i] = { n: S.data.presets[S.i].name, m: show }; draw(); wire();
        const rig = $('rig'), n = (x) => parseFloat(x);
        return { blocks: seen(), room: $('flow').clientWidth, most: document.querySelector('main').clientHeight * .42, scale: n(rig.style.transform.slice(6)), width: n(rig.style.width), height: n(rig.style.height), items: [...rig.querySelectorAll('.modbox')].map(e => [n(e.style.left), n(e.style.top)]) };
      }, show));
    }
  }
  fs.writeFileSync(path.join(__dirname, '..', 'Fixtures', 'editor-0.25.json'), JSON.stringify(out));
  if (SHOTS) { await p.setViewportSize({ width: 1400, height: 760 }); await p.evaluate(() => { demo(); }); await p.waitForTimeout(300); await p.screenshot({ path: path.join(SHOTS, 'huidig.png') }); await p.evaluate(() => { stop(); S.data = null; draw(); }); await p.waitForTimeout(200); await p.screenshot({ path: path.join(SHOTS, 'huidig-start.png') }); }
  await b.close();
})().catch(e => { console.error(e); process.exit(1); });
