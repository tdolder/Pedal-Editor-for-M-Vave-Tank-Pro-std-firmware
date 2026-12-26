// Tests the built editor (../tank-pro-editor.html) in Chromium with a simulated pedal (mock.js). No real device is involved.
// The tests follow the Dutch texts, so changes to lang/nl.json can require changes here.
const { chromium } = require('playwright');
const assert = require('assert'), fs = require('fs'), os = require('os'), path = require('path'), { pathToFileURL } = require('url');
const TMP = fs.mkdtempSync(path.join(os.tmpdir(), 'pedal-editor-'));   // screenshots and test files

/* A made-up NAM model and impulse response, in the shape the editor accepts */
const D = [1, 3, 7, 17, 41, 101, 239];
const nam = JSON.stringify({ architecture: 'SlimmableContainer', config: { submodels: [{ model: { config: { layers: [
  { kernel_sizes: [...Array(14).fill(6), 15, 15, ...Array(7).fill(6)], dilations: [...D, ...D, 1, 13, ...D], channels: 3, head: { kernel_size: 16 } }] },
  weights: Array.from({ length: 1871 }, (_, i) => Math.sin(i * 12.9898) / 2) } }] } });
function wav(rate) {
  const n = 3000, b = Buffer.alloc(44 + n * 3);
  b.write('RIFF', 0); b.writeUInt32LE(36 + n * 3, 4); b.write('WAVEfmt ', 8); b.writeUInt32LE(16, 16); b.writeUInt16LE(1, 20); b.writeUInt16LE(1, 22);
  b.writeUInt32LE(rate, 24); b.writeUInt32LE(rate * 3, 28); b.writeUInt16LE(3, 32); b.writeUInt16LE(24, 34); b.write('data', 36); b.writeUInt32LE(n * 3, 40);
  for (let i = 0; i < n; i++) b.writeIntLE(Math.round(8e6 * Math.sin(i * 78.233) * Math.exp(-i / 200)), 44 + i * 3, 3);
  return b;
}
fs.writeFileSync(path.join(TMP, 't.nam'), nam); fs.writeFileSync(path.join(TMP, 't48000.wav'), wav(48000));

const throwLater = []; let step = ''; const T = async (n, f) => { step = n; await f(); console.log('ok', n); };
(async () => {
  const b = await chromium.launch({ args: process.env.CI ? ['--no-sandbox'] : [] });
  const ctx = await b.newContext({ viewport: { width: 1360, height: 1000 }, acceptDownloads: true });
  const p = await ctx.newPage(); p.setDefaultTimeout(8000); const errs = [], dls = [];
  p.on('pageerror', e => errs.push(e.message)); p.on('console', m => m.type() === 'error' && errs.push(m.text())); p.on('download', d => dls.push(d));
  await p.addInitScript(() => { window.tankLanguage = localStorage.getItem('tank-pro-language') || 'nl'; });
  await p.goto(pathToFileURL(path.join(__dirname, '..', 'tank-pro-editor.html')).href);
  const E = (f, a) => p.evaluate(f, a), msg = () => p.textContent('#msg');
  const idle = () => p.waitForFunction(() => !S.lock && !pumping && !pend.size);
  const says = async (t) => { try { await p.waitForFunction(t => document.getElementById('msg').textContent.includes(t), t); } catch (e) { throw new Error('verwachtte "' + t + '", kreeg "' + await msg() + '"'); } await idle(); };
  const choose = async (sel, file) => { const [f] = await Promise.all([p.waitForEvent('filechooser'), p.click(sel)]); await f.setFiles(file); };
  const tab = async (t) => { if (await p.locator('.live').count()) await p.locator('.live [data-tab=sound]').click(); await p.click(`#nav [data-tab=${t}]`); };
  const home = async () => { await tab('files'); await p.click('.sheet [data-act=home]'); };
  const all = () => E(() => { S.data.views = S.data.presets.map(p => ({ n: p.name, m: 1023 })); keepViews(); draw(); });
  const flow = () => p.$$eval('.modbox .mod', l => l.map(e => +e.dataset.block).join());
  const pre = async (i) => { await p.click(`[data-bk="${i >> 2}"]`); await p.click(`#list [data-preset="${i}"]`); };
  const hx = a => a.map(x => x.toString(16).padStart(2, '0')).join(' ');

  await T('frames gelijk aan referentie', async () => {
    assert.equal(hx(await E(() => pack(frame(0x23, [4,0,0,0,0x20,4,0,0])))), 'f0 00 32 0d 41 00 00 00 02 00 00 00 00 42 00 00 00 57 01 f7');
    assert.equal(hx(await E(() => [...frame(0x22, [...Pedal.head(4, EDIT+VALS+96, 2), ...le16(30)])])), '00 59 22 0a 00 00 04 a0 00 00 10 02 00 00 1e 00 2b');
    assert.equal(hx(await E(() => [...frame(0x22, Pedal.head(4, COMMIT, 0))])), '00 59 22 08 00 00 04 00 00 00 f0 00 00 00 0b');
    assert.equal(hx(await E(() => [...frame(0x22, [...Pedal.head(4, SELECT+118, 1), 1])])), '00 59 22 09 00 00 04 76 00 00 e0 01 00 00 01 a3');
  });
  await p.addScriptTag({ path: __dirname + '/mock.js' });
  await T('voorbeelddata bewerken zonder pedaal', async () => {
    await p.click('#demo'); await p.screenshot({ path: path.join(TMP, 'sound.png') }); assert.equal(await flow(), '1,4,5,7,9'); await all(); await p.click('[data-sw="0"]'); await p.fill('#name', 'Nieuwe naam'); await p.click('[data-act=save]'); await says('is opgeslagen');
    assert.deepEqual(await E(() => [S.data.presets[0].name, S.data.presets[0].on[0]]), ['Nieuwe naam', true]);
  });
  await T('schakelaars blijven liggen onder de muis en werken zonder eerst te kiezen', async () => {
    await tab('pedals'); await p.click('[data-act=viewall]'); await p.click('.sheet .dicht');
    for (let m = 0; m < 10; m++) for (const [fx, fy] of [[.5, .5], [.08, .1], [.92, .1]]) {
      await p.click(`.modbox.b${m === 6 ? 7 : 6} .mod`, { position: { x: 12, y: 12 } }); await p.mouse.move(2, 2);
      const q = `.modbox.b${m} .sw`, a = await p.locator(q).boundingBox(), was = await E(m => S.now.on[m], m), x = a.x + a.width*fx, y = a.y + a.height*fy; await p.mouse.move(x, y); await p.waitForTimeout(30);
      assert.deepEqual(await p.locator(q).boundingBox(), a, 'schakelaar ' + m + ' springt'); assert.ok(a.width >= 30 && a.height >= 20, 'te klein ' + m + ' ' + a.width);
      await p.mouse.down(); await p.mouse.up(); assert.equal(await E(m => S.now.on[m], m), !was, 'schakelaar ' + m); await p.mouse.down(); await p.mouse.up(); assert.equal(await E(m => S.now.on[m], m), was, 'terug ' + m);
    }
  });
  await T('tap-tempo, verwerpen, Escape en alle lagen', async () => {
    const was = await E(() => S.now.bpm); for (let i = 0; i < 4; i++) { await p.click('[data-act=tap]'); await p.waitForTimeout(400); }
    assert.notEqual(await E(() => S.now.bpm), was); await p.click('[data-act=discard]'); await says('geannuleerd'); assert.deepEqual(await E(() => [S.now.bpm, dirty()]), [was, false]);
    await tab('feet'); await p.keyboard.press('Escape'); assert.equal(await E(() => S.tab), 'sound');
    for (const t of ['pedals', 'lib', 'feet', 'files']) { await tab(t); await p.click('.sheet .dicht'); assert.equal(await E(() => S.tab), 'sound'); assert.equal(await p.locator('.sheet').count(), 0); }
    assert.ok(await E(() => { const b = [...document.querySelectorAll('.modbox')].map(e => e.getBoundingClientRect()); return b.every((x, i) => b.every((y, j) => i === j || x.right <= y.left || y.right <= x.left || x.bottom <= y.top || y.bottom <= x.top)); }), 'pedalen overlappen');
    await p.dragAndDrop('.modbox[data-at="0"]', '.modbox[data-at="2"]'); assert.equal(await E(() => S.now.order.slice(0, 3).join()), '1,2,0'); await p.click('[data-act=undo]'); await idle();
  });
  if (process.argv[2] !== '--skip-sizes') await T('keten en knoppen passen samen in beeld, bij elk model', async () => {
    for (const [width, height] of [[960, 560], [1280, 680], [1440, 770], [1512, 945], [1920, 1080], [2560, 1300], [3440, 1300], [1000, 1300]]) {
      await p.setViewportSize({ width, height }); await p.waitForTimeout(150);
      const r = await E(() => { const keep = S.now, block = S.block, bad = []; const q = (s) => document.querySelector(s), z = +document.documentElement.style.zoom; let small = 999;
        for (let m = 0; m < 10; m++) for (let t = 0; t < C[M[m]].length; t++) { S.block = m; S.now = { ...keep, type: keep.type.map((x, i) => i === m ? t : x) }; draw(); const d = q('.dials'); small = Math.min(small, parseFloat(d.style.getPropertyValue('--k')) * z); if (d.scrollHeight > d.clientHeight + 1) bad.push(M[m] + ' ' + modelName(M[m], t)); }
        S.block = block; S.now = keep; draw(); S.now = { ...keep, name: 'WWWW PRESET 119M' }; draw(); const naam = q('#name').scrollWidth - q('#name').clientWidth; S.now = keep; draw(); const g = (s) => q(s).getBoundingClientRect();
        return { naam, zoom: z.toFixed(2), bad: bad.length + ' ' + bad.slice(0, 3), rows: new Set([...document.querySelectorAll('.modbox')].map(e => e.style.top)).size, pedaal: Math.round(g('.modbox').width), knop: Math.round(small), scroll: q('main').scrollHeight - q('main').clientHeight, page: document.documentElement.scrollHeight - document.documentElement.clientHeight, rand: Math.round(innerWidth - g('.blok').right), gat: Math.round(g('footer').top - g('.blok').bottom), voet: Math.round(innerHeight - g('footer').bottom) }; });
      console.log('  ', width, height, JSON.stringify(r)); await p.screenshot({ path: path.join(TMP, `${width}.png`) }); if (!r.bad.startsWith('0') || r.scroll > 1 || r.page > 1 || r.gat > 25 || r.gat < 0 || Math.abs(r.voet) > 1) throwLater.push([width, height]);
    }
    assert.deepEqual(throwLater, []);
    for (const [width, height] of [[960, 560], [1280, 680], [1920, 1080]]) { await p.setViewportSize({ width, height }); for (const x of ['pedals', 'feet', 'files', 'lib', 'stage']) { await tab(x); await p.waitForTimeout(100); assert.ok(await E(() => { const e = document.querySelector('.page,.live'); return e.scrollHeight - e.clientHeight; }) <= 1, 'venster ' + x + ' scrolt bij ' + width); } await tab('sound'); }
    await p.setViewportSize({ width: 1360, height: 1000 });
  });
  await E(() => mk());
  await T('verbinden met gemiste antwoorden, zonder iets te schrijven', async () => {
    await E(() => { drop = 2; }); await p.click('#connect'); await p.waitForSelector('#work:not([hidden])', { timeout: 15000 });
    assert.deepEqual(await E(() => [num(S.i), sent.some(r => r.cmd === 0x22), dirty()]), ['3A', false, false]);
  });
  await T('pedalen in beeld per preset', async () => {
    const on = await E(() => S.now.order.filter(m => S.now.on[m]).join()); assert.equal(await flow(), on); assert.equal(await E(() => sent.some(r => r.cmd === 0x22)), false);
    await p.click('.plus'); await p.screenshot({ path: path.join(TMP, 'pedals.png') }); const was = await E(() => [...dev.edit]); await p.click('[data-vis="8"]'); await tab('sound'); await idle(); assert.equal(await flow(), on + ',8');
    // alleen de eigen waarde van dat pedaal gaat erheen, zodat het pedaal die pagina toont; er verandert niets
    assert.deepEqual(await E(() => [sent.filter(r => r.cmd === 0x22).length, dirty()]), [1, false]); assert.deepEqual(await E(() => [...dev.edit]), was);
    // verborgen pedaal gaat op het pedaal zelf aan: komt in beeld, en blijft als het weer uitgaat
    await E(() => { dev.edit[ON] = 1; }); await p.waitForSelector('[data-block="0"]'); await E(() => { dev.edit[ON] = 0; }); await p.waitForFunction(() => !S.now.on[0]); assert.ok((await flow()).startsWith('0,'));
    await p.click('[data-block="0"]'); await p.click('[data-act=hide]'); assert.equal(await flow(), on + ',8'); assert.equal(await E(() => dirty()), false);
    // een pedaal dat aanstaat verbergen zet het uit; ongedaan maken brengt het terug
    await p.click('[data-block="5"]'); await p.click('[data-act=hide]'); await idle(); assert.equal(await E(() => dev.edit[ON+5]), 0); assert.ok(!(await flow()).split(',').includes('5')); await p.click('[data-act=undo]'); await idle(); assert.ok((await flow()).split(',').includes('5')); assert.equal(await E(() => dirty()), false);
    // pijltjes slaan verborgen pedalen over
    await p.click('[data-block="8"]'); await p.click('[data-act=left]'); await idle(); assert.equal(await flow(), '4,8,5'); await p.click('[data-act=undo]'); await idle();
    // terug naar deze preset, kopieren en omwisselen, nieuwe naam, vorige versie, en opnieuw verbinden
    await pre(9); await p.waitForFunction(() => S.i === 9); await idle(); assert.equal(await flow(), '4,5'); await pre(8); await p.waitForFunction(() => S.i === 8); await idle(); assert.equal(await flow(), '4,5,8');
    await tab('files'); await p.selectOption('#to', '10'); await p.click('[data-act=copy]'); await says('ook op 3C'); assert.equal(await E(() => viewOf(10)), 304); await p.click('#undoslot'); await says('vorige versie'); assert.equal(await E(() => viewOf(10)), null);
    await tab('files'); await p.selectOption('#to', '11'); await p.click('[data-act=swap]'); await says('gewisseld'); assert.deepEqual(await E(() => [viewOf(8), viewOf(11)]), [null, 304]); await p.click('#undoslot'); await says('vorige versie'); assert.deepEqual(await E(() => [viewOf(8), viewOf(11)]), [304, null]);
    await tab('sound'); await p.fill('#name', 'Anders'); await p.click('[data-act=save]'); await says('is opgeslagen'); assert.equal(await flow(), '4,5,8'); await p.click('#undoslot'); await says('vorige versie'); assert.equal(await flow(), '4,5,8');
    // uit een bestand: eigen keuze mee, en na verwerpen de oude weer
    const [d] = await Promise.all([p.waitForEvent('download'), tab('files').then(() => p.click('.sheet [data-act=export]'))]); await tab('sound'); await d.saveAs(path.join(TMP, 'v.json')); await pre(9); await p.waitForFunction(() => S.i === 9); await idle();
    await p.fill('#name', 'X'); await p.click('[data-act=undo]'); await idle(); await tab('files'); await choose('.sheet [data-act=import]', path.join(TMP, 'v.json')); await says('nog niet opgeslagen'); assert.equal(await flow(), '4,5,8');
    if (await E(() => dirty())) { await p.click('[data-act=discard]'); await says('geannuleerd'); } else await E(() => load(9).then(draw)); assert.equal(await flow(), '4,5'); await pre(8); await p.waitForFunction(() => S.i === 8); await idle();
    await home(); await p.click('#connect'); await p.waitForSelector('#work:not([hidden])', { timeout: 15000 }); await idle(); assert.equal(await flow(), '4,5,8');
    await E(() => { S.data.presets.forEach((_, i) => { S.data.views[i] = null; }); keepViews(); }); await all(); dls.length = 0;
  });
  await T('knop slepen gaat live naar het pedaal', async () => {
    await p.click('[data-block="4"]'); const old = await E(() => S.now.vals[4].slice(0, 2)), k = await p.locator('[data-knob="0"]').boundingBox();
    await p.mouse.move(k.x+38, k.y+38); await p.mouse.down(); for (let i = 1; i <= 20; i++) await p.mouse.move(k.x+38, k.y+38-i*2); await p.mouse.up(); await idle();
    await p.locator('[data-knob="1"]').focus(); await p.keyboard.press('ArrowUp'); await p.keyboard.press('ArrowUp'); await idle();
    const r = await E(() => ({ e: decode(dev.edit).vals[4].slice(0, 2), s: S.now.vals[4].slice(0, 2), ram: decode(dev.ram.slice(8*SIZE, 9*SIZE)).vals[4].slice(0, 2), h: S.hist.length, d: dirty() }));
    assert.ok(r.e[0] > old[0]); assert.equal(r.e[1], old[1] + 2); assert.deepEqual(r.s, r.e); assert.deepEqual(r.ram, old); assert.ok(r.d); assert.equal(r.h, 3);
  });
  await T('volume en tempo draaien, onderregel en TONE3000', async () => {
    const was = await E(() => [S.now.vol, S.now.bpm, S.hist.length]);
    for (const [id, dy] of [['vol', 30], ['bpm', -20]]) { const k = await p.locator(`[data-top=${id}]`).boundingBox(), x = k.x + k.width/2, y = k.y + k.height/2; await p.mouse.move(x, y); await p.mouse.down(); for (let i = 1; i <= 10; i++) await p.mouse.move(x, y + dy*i/10); await p.mouse.up(); await idle(); }
    await p.locator('[data-top=vol]').focus(); await p.keyboard.press('ArrowDown'); await idle();
    const now = await E(() => { const d = decode(dev.edit); return [d.vol, S.now.vol, S.now.bpm, S.hist.length, $('vol').value, $('bpm').value]; });
    assert.ok(now[0] < was[0] && now[0] === now[1] && now[2] > was[1], JSON.stringify([was, now])); assert.equal(now[3], was[2] + 3); assert.deepEqual([+now[4], +now[5]], [now[1], now[2]]);
    for (let i = 0; i < 3; i++) { await p.click('[data-act=undo]'); await idle(); } assert.deepEqual(await E(() => [S.now.vol, S.now.bpm, S.hist.length]), was);
    assert.equal(await p.textContent('#fw'), 'Firmware 40'); assert.match(await p.textContent('#mem'), /^Geheugen: \d+\/90 captures, \d+\/90 IR's$/); console.log('  ', await p.textContent('#mem'), await E(() => $('mem').parentNode.offsetHeight));
    assert.equal(await p.getAttribute('#nav a', 'href'), 'https://www.tone3000.com/'); assert.deepEqual(await E(() => [...document.querySelectorAll('#rig > svg')].length), 1);
    assert.equal(await E(() => [...document.querySelectorAll('.mod')].filter(b => !b.querySelector('svg')).length), 0);
  });
  await T('vergelijken en ongedaan maken', async () => {
    const mine = await E(() => decode(dev.edit).vals[4][0]), old = await E(() => decode(stored(S.i)).vals[4][0]);
    await p.click('[data-act=compare]'); await says('opgeslagen versie'); assert.equal(await E(() => decode(dev.edit).vals[4][0]), old);
    await p.click('[data-act=compare]'); await says('gewijzigde versie'); assert.equal(await E(() => decode(dev.edit).vals[4][0]), mine);
    for (let i = 0; i < 3; i++) { await p.click('[data-act=undo]'); await idle(); }
    assert.deepEqual(await E(() => [decode(dev.edit).vals[4][0], dirty(), S.hist.length]), [old, false, 0]);
  });
  await T('model wisselen en terug met eigen waarden', async () => {
    await p.click('[data-block="7"]'); await p.locator('[data-knob="1"]').focus(); await p.keyboard.press('ArrowUp'); await idle();
    const v = await E(() => S.now.vals[7].slice(0, 6)); await p.click('[data-model="18"]'); await idle(); await p.waitForTimeout(1300);
    assert.deepEqual(await E(() => [S.now.type[7], dev.edit[TYPE+7], same(S.cur, dev.edit)]), [18, 18, true]);
    await p.click('[data-act=undo]'); await idle(); assert.deepEqual(await E(() => [dev.edit[TYPE+7], ...decode(dev.edit).vals[7].slice(0, 6)]), [0, ...v]);
    await p.click('[data-act=undo]'); await idle(); assert.equal(await E(() => dirty()), false);
  });
  await T('naam, tempo en volgorde opslaan, met back-up vooraf', async () => {
    await p.fill('#name', 'Mijn klank'); await p.fill('#bpm', '133'); await p.click('[data-act=right]'); await p.click('[data-act=save]'); await says('is opgeslagen');
    assert.deepEqual(await E(() => { const d = decode(dev.flash.slice(8*SIZE, 9*SIZE)); return [d.name, d.bpm, d.order.join(''), num(dev.g[0])]; }), ['Mijn klank', 133, '0123456879', '3A']);
    assert.equal(dls.length, 1); await dls[0].saveAs(path.join(TMP, 'bk.json'));
    const old = Buffer.from(JSON.parse(fs.readFileSync(path.join(TMP, 'bk.json'))).presets, 'base64'), now = Buffer.from(await E(() => [...dev.flash]));
    assert.equal(old.slice(8*388, 8*388+13).toString(), 'USER PRESET 9'); assert.ok(now.every((x, i) => (i >= 8*388 && i < 9*388) || x === old[i]), 'andere presets gewijzigd');
  });
  await T('vorige versie terugzetten', async () => { await p.click('#undoslot'); await says('vorige versie staat weer'); assert.equal(await E(() => decode(dev.flash.slice(8*SIZE, 9*SIZE)).name), 'USER PRESET 9'); });
  await T('waarschuwing bij wisselen', async () => {
    const was = await E(() => dev.flash[2*SIZE+ON]);
    await p.click('[data-sw="0"]'); await idle(); await pre(2); assert.ok(await p.isVisible('#guard')); await p.click('[data-act=stay]'); assert.equal(await E(() => S.i), 8);
    await pre(2); await p.click('[data-act=gosave]'); await says('is opgeslagen'); assert.deepEqual(await E(() => [dev.g[0], dev.flash[8*SIZE+ON]]), [2, 1]);
    await p.click('[data-sw="0"]'); await idle(); await pre(3); await p.click('[data-act=godrop]'); await p.waitForFunction(() => S.i === 3); await idle();
    assert.equal(await E(() => dev.flash[2*SIZE+ON]), was);
  });
  await T('wijzigingen op het pedaal zelf verschijnen', async () => {
    await E(() => devLoad(1)); await says('staat nu op 1B'); await E(() => { dev.edit[0xA0] = 12; }); await p.waitForFunction(() => S.now.vals[4][0] === 12);
    await E(() => dev.ram.set(dev.edit, SIZE)); await p.waitForFunction(() => !dirty());
  });
  await T('kopieren en omwisselen', async () => {
    await tab('files'); await p.selectOption('#to', '119'); await p.click('[data-act=copy]'); await says('ook op 30D'); assert.equal(await E(() => decode(dev.flash.slice(119*SIZE)).name), 'Rand van crunch');
    await p.selectOption('#to', '0'); await p.click('[data-act=swap]'); await says('gewisseld'); assert.deepEqual(await E(() => [decode(dev.flash).name, decode(dev.edit).name]), ['Rand van crunch', 'Helder Clean']);
    await p.screenshot({ path: path.join(TMP, 'files.png') });
  });
  await T('voetschakelaars, knoppen en expressiepedaal', async () => {
    await tab('feet'); await p.screenshot({ path: path.join(TMP, 'feet.png') });
    await p.selectOption('[data-foot="0"]', '16'); await p.selectOption('[data-kn="1"]', '8:0'); await p.selectOption('[data-exp="0"]', '4:0'); await p.fill('[data-max="0"]', '70');
    { const was = await E(() => [S.block, S.now.vals[8][0], S.now.vals[4][0]]), sleep = async (q) => { const b = await p.locator(q).boundingBox(); await p.mouse.move(b.x + b.width/2, b.y + b.height/2); await p.mouse.down(); await p.mouse.move(b.x + b.width/2, b.y + b.height/2 - 20, { steps: 4 }); await p.mouse.up(); };
      await sleep('.trio [data-m="8"][data-knob="0"]'); await sleep('.ends [data-top="min0"]'); await idle(); const d = await E(() => { const d = decode(dev.edit); return [S.block, d.vals[8][0], d.vals[4][0], d.exp[0].min, d.exp[0].max, S.now.exp[0].min]; });
      assert.equal(d[0], was[0]); assert.ok(d[1] > was[1]); assert.equal(d[2], was[2]); assert.ok(d[5] > 0 && d[3] === 0, 'expressiepedaal pas na opslaan'); }
    await p.click('[data-act=save]'); await says('is opgeslagen');
    assert.deepEqual(await E(() => { const d = decode(dev.flash.slice(SIZE, 2*SIZE)); return [d.s[0], d.knobs[1][0], d.exp[0].to, d.exp[0].max, d.exp[0].min === S.now.exp[0].min && d.exp[0].min > 0]; }), [16, 8, 4, 70, true]);
    await p.click('[data-act=bankfeet]'); await says('dezelfde voetschakelaars'); assert.equal(await E(() => dev.flash[2*SIZE+FEET]), 16);
  });
  await T('preset als bestand en hele back-up terugzetten', async () => {
    await tab('files'); const [d] = await Promise.all([p.waitForEvent('download'), p.click('.sheet [data-act=export]')]); await d.saveAs(path.join(TMP, 'p.json'));
    await choose('.sheet [data-act=import]', path.join(TMP, 'p.json')); await says('nog niet opgeslagen');
    await tab('files'); await choose('[data-act=restore]', path.join(TMP, 'bk.json')); await says('nog niets teruggezet'); await p.click('[data-act=sure]'); await p.click('[data-act=all]'); await says('teruggezet en gecontroleerd');
    assert.ok(Buffer.from(await E(() => [...dev.flash])).equals(Buffer.from(JSON.parse(fs.readFileSync(path.join(TMP, 'bk.json'))).presets, 'base64')));
  });
  const slot = () => E(() => [...dev.usr.slice(0x5A000+88*0x3000, 0x5A000+88*0x3000+0x1F00)]);
  await T('NAM laden, origineel bewaren en terugzetten', async () => {
    await tab('lib'); await p.click('[data-slot="88"]'); const n = dls.length, before = await slot();
    await choose('[data-act=pickmodel]', path.join(TMP, 't.nam')); await p.waitForSelector('#impname'); await p.fill('#impname', 'Test amp'); await p.screenshot({ path: path.join(TMP, 'lib.png') });
    await p.click('[data-act=loadmodel]'); await says('staat nu op plaats 89');
    assert.ok(Buffer.from((await slot()).slice(0, 7836)).equals(Buffer.from(await E(j => [...putName(namBuffer(JSON.parse(j)), 'Test amp')], nam)))); assert.deepEqual(await E(() => [modelName('AMP', 88), dirty()]), ['Test amp', false]);
    await dls[n].saveAs(path.join(TMP, 'slot.json')); await choose('[data-act=pickmodel]', path.join(TMP, 'slot.json')); await p.waitForSelector('#impname'); await p.click('[data-act=loadmodel]');
    await p.waitForFunction(() => modelName('AMP', 88) !== 'Test amp'); await idle(); assert.deepEqual(await slot(), before);
  });
  await T('A1 geweigerd, IR geladen', async () => {
    fs.writeFileSync(path.join(TMP, 'a1.nam'), '{"architecture":"WaveNet"}'); await choose('[data-act=pickmodel]', path.join(TMP, 'a1.nam')); await says('geen A1');
    await p.click('[data-kind=CAB]'); await p.click('[data-slot="57"]'); await choose('[data-act=pickmodel]', path.join(TMP, 't48000.wav')); await p.waitForSelector('#impname'); await p.click('[data-act=loadmodel]'); await says('staat nu op plaats 58');
    assert.equal(await E(() => text(dev.usr.slice(0x168000+57*0x2000+4, 0x168000+57*0x2000+18))), 't48000');
  });
  await T('geweigerd opslaan wordt gemeld en niets gaat verloren', async () => {
    await tab('sound'); await p.click('[data-sw="0"]'); await idle();
    await E(() => { window.keep = pedal.out.send; pedal.out.send = function (d) { const r = parse(unpack(d)); mode = r.cmd === 0x22 && r.p[0] === 4 && (r.p[4] >> 4) === 0 ? 'nack' : 'ok'; keep.call(this, d); }; });
    await p.click('[data-act=save]'); await says('niet bevestigd'); assert.ok(await E(() => dirty())); await E(() => { pedal.out.send = keep; mode = 'ok'; }); await p.click('[data-act=undo]'); await idle();
  });
  await T('tempo gaat meteen naar het pedaal, zonder het beeld opnieuw op te bouwen', async () => {
    await idle(); if (await E(() => dirty())) { await p.click('[data-act=discard]'); await idle(); }
    const was = await E(() => { const q = document.querySelector('[data-top=bpm]'); window.marks = [q, document.querySelector('.modbox'), document.querySelector('.mod svg'), document.querySelector('#rig > svg'), document.querySelector('#list').firstElementChild]; window.gone = 0; window.mo = new MutationObserver(l => l.forEach(r => { for (const n of r.removedNodes) if (n.nodeType === 1) gone++; })); mo.observe(document.body, { childList: true, subtree: true }); return S.now.bpm; });
    const k = await p.locator('[data-top=bpm]').boundingBox(), x = k.x + k.width/2, y = k.y + k.height/2, up = was < 200 ? -1 : 1;
    await p.mouse.move(x, y); await p.mouse.down(); for (let i = 1; i <= 10; i++) { await p.mouse.move(x, y + up*2*i); if (i === 1) await E(() => { mo.takeRecords(); gone = 0; }); } await p.mouse.up(); await idle(); // the first change may bring up the Save button
    const r = await E(() => { mo.disconnect(); return [decode(dev.edit).bpm, S.now.bpm, gone, marks.every(n => n.isConnected)]; });
    assert.notEqual(r[0], was); assert.equal(r[0], r[1]); assert.deepEqual(r.slice(2), [0, true]);
    await p.waitForTimeout(3600); assert.deepEqual(await E(() => [S.now.bpm, S.over.has(BPM)]), [r[0], false]);
    await E(() => dev.edit.set([99, 0], BPM)); await p.waitForTimeout(3600); assert.equal(await E(() => S.now.bpm), 99);
    await p.click('[data-act=discard]'); await idle(); assert.deepEqual(await E(() => [S.now.bpm, decode(dev.edit).bpm, dirty()]), [was, was, false]);
  });
  await T('tempo laat het scherm van het pedaal niet heen en weer springen', async () => {
    const off = (m, n) => E(([m, n]) => VALS + m*24 + pars(m, S.now.type[m]).findIndex(q => q[0] === n)*2, [m, n]);
    const m = await E(() => M.findIndex((_, m) => beats(m) >= 0 && pars(m, S.now.type[m]).some(q => q[0] === 'Sync'))); assert.ok(m >= 0);
    const sync = await off(m, 'Sync'), sb = await off(m, 'S-Bpm');
    await E(([m, sync]) => change([[ON + m, [1]], [sync, [1, 0]]]), [m, sync]); await idle(); const was = await E(() => { sent.length = 0; return S.now.bpm; });
    const k = await p.locator('[data-top=bpm]').boundingBox(), x = k.x + k.width/2, y = k.y + k.height/2, up = was < 200 ? -1 : 1;
    const writes = () => E(() => sent.filter(r => r.cmd === 0x22).map(r => (r.p[1] | r.p[2] << 8)));
    await p.mouse.move(x, y); await p.mouse.down(); for (let i = 1; i <= 10; i++) { await p.mouse.move(x, y + up*2*i); await p.waitForTimeout(30); }
    await p.waitForTimeout(900); assert.deepEqual([...new Set(await writes())], [0x16]); await p.mouse.up(); await p.waitForTimeout(1500); await idle();
    const w = (await writes()).filter((o, i, l) => o !== l[i-1]); assert.equal(w[0], 0x16); assert.equal(w.at(-1), 0x16); assert.equal(new Set(w).size, w.length - 1); assert.ok(w.includes(sb));
    const now = await E((sb) => [S.now.bpm, dev.edit[sb] | dev.edit[sb+1] << 8], sb); assert.notEqual(now[0], was); assert.equal(now[1], now[0]);
    await E(() => { sent.length = 0; }); await p.waitForTimeout(1500); assert.deepEqual(await writes(), []);
    await p.click('[data-act=save]'); await says('is opgeslagen'); assert.ok(await E(() => { const b = stored(S.i), d = decode(b); return d.type.every((t, m) => { const k = pars(m, t).findIndex(q => q[0] === 'S-Bpm'); return k < 0 || d.vals[m][k] === d.bpm; }); }));
  });
  await T('gekozen pedaal verschijnt op het scherm van het pedaal, zonder iets te wijzigen', async () => {
    await tab('sound'); await idle(); const m = await E(() => { sent.length = 0; window.voor = dev.edit.slice(); return seen().map(m => [m, S.block]).filter(x => x[0] !== x[1])[0][0]; }), h = await E(() => S.hist.length);
    await p.click(`[data-block="${m}"]`); await idle();
    const w = await E(() => sent.filter(r => r.cmd === 0x22).map(r => r.p[1] | r.p[2] << 8)); assert.ok(w[0] >= 64 + m*24 && w[0] < 88 + m*24, String(w)); assert.equal(w.length, 1);
    assert.deepEqual(await E(() => [same(voor, dev.edit), dirty(), S.hist.length]), [true, false, h]); await p.screenshot({ path: path.join(TMP, 'home.png') });
  });
  await T('drums en looper bedienen', async () => {
    await tab('drums'); await p.waitForFunction(() => S.data.pats && S.data.pats.length === 100 && document.querySelector('#pats').textContent.includes('Rock_74')); assert.match(await p.textContent('.play .plate'), /15.*Rock_74/);
    await p.click('[data-cc="12:127"]'); await p.click('[data-cc="12:0"]'); await p.fill('#dq', 'Rock_99'); await p.click('#pats button'); await p.click('[data-cc="13:127"]'); await p.waitForTimeout(300);
    assert.deepEqual(await E(() => ccSent), [[12,127],[12,0],[11,39],[13,127]]); assert.match(await p.textContent('.play'), /Sync staat aan/); await E(() => { ccSent.length = 0; });
    const turnTo = async (id, dy) => { const k = await p.locator(`[data-top=${id}]`).boundingBox(), x = k.x + k.width/2, y = k.y + k.height/2; await p.mouse.move(x, y); await p.mouse.down(); for (let i = 1; i <= 8; i++) await p.mouse.move(x, y + dy*i/8); await p.mouse.up(); await p.waitForTimeout(2600); };
    const now = () => E(() => [dev.g[0x16], dev.g[0x18], decode(dev.edit).bpm, S.now.bpm, +document.querySelector('[data-top=drumvol]').value, +document.querySelector('[data-top=drumbpm]').value]);
    await turnTo('drumbpm', 20); let n = await now(); assert.ok(n[1] === n[2] && n[2] === n[3] && n[3] === n[5], 'samen ' + n); const preset = n[2];
    await p.click('[data-cc="13:0"]'); await p.waitForTimeout(200); await turnTo('drumbpm', -16); await turnTo('drumvol', 24); n = await now(); assert.ok(n[0] < 50 && n[0] === n[4], 'volume ' + n); assert.ok(n[1] !== preset && n[1] === n[5] && n[2] === preset && n[3] === preset, 'los ' + n);
    await p.click('[data-act=discard]'); await says('geannuleerd'); await E(() => { ccSent.length = 0; });
    await E(() => { dev.g[0x1C] = 4; }); await p.waitForTimeout(3000); assert.match(await p.textContent('.play .plate'), /5.*Rock_64/);
    await tab('looper'); for (const c of ['15:127', '16:127', '22:127', '20:64', '24:127']) await p.click(`[data-cc="${c}"]`); await p.click('[data-act=clearloop]'); await p.click('[data-act=keeploop]'); await p.waitForTimeout(300);
    assert.deepEqual(await E(() => ccSent), [[15,127],[16,127],[22,127],[20,64],[24,127]]);
    const k = await p.locator('[data-top=loopplay]').boundingBox(), x = k.x + k.width/2, y = k.y + k.height/2; await p.mouse.move(x, y); await p.mouse.down(); for (let i = 1; i <= 10; i++) await p.mouse.move(x, y + 2*i); await p.mouse.up(); await p.waitForTimeout(2800);
    const g = await E(() => [...dev.g.slice(0x0E, 0x1E), S.gl[0], S.now.vol]); assert.equal(g[0], g[16]); assert.ok(g[0] < 53); assert.deepEqual(g.slice(2, 6), [1, 2, 100, 2]);
    await p.click('[data-act=clearloop]'); await p.click('[data-cc="17:127"]'); await p.waitForTimeout(200); assert.deepEqual(await E(() => ccSent.at(-1)), [17, 127]); assert.equal(await p.locator('[data-act=clearloop]').count(), 1);
    assert.deepEqual(await E(async () => { const n = ccSent.length, o = []; for (const c of [[11,100],[12,1],[30,5],[119,0],[17,0],[20,5]]) o.push(await pedal.cc(...c).then(() => 1, () => 0)); return [o.join(''), ccSent.length - n]; }), ['000000', 0]); await tab('sound');
  });
  await T('tuner toont de noot van het pedaal en sluit weer', async () => {
    await E(() => { ccSent.length = 0; window.tune = [7, 128]; }); await tab('tuner'); await p.waitForFunction(() => document.querySelector('#tuner .note.ok')?.textContent === 'E'); assert.match(await p.textContent('#tuner'), /Zuiver/);
    await E(() => { tune = [0, 60]; }); await p.waitForFunction(() => document.querySelector('#tuner .note').textContent === 'A' && document.querySelector('#tuner').textContent.includes('Te laag')); await E(() => { tune = [0, 200]; }); await p.waitForFunction(() => document.querySelector('#tuner').textContent.includes('Te hoog')); await E(() => { tune = [255, 0]; }); await p.waitForFunction(() => document.querySelector('#tuner').textContent.includes('Speel'));
    await p.waitForTimeout(1500); await E(() => { tun = false; }); await p.click('#tuner [data-cc="42:127"]'); await p.waitForFunction(() => document.querySelector('#tuner').textContent.includes('Speel')); await p.click('.sheet .dicht'); await p.waitForTimeout(200);
    assert.deepEqual(await E(() => [ccSent, tun, S.tuner]), [[[42,127],[42,127],[42,0]], false, null]);
  });
  await T('eigen MIDI-controllers instellen', async () => {
    await tab('midi'); assert.equal(await p.locator('#ccs button').count(), 50); await p.click('[data-ucc="3"]'); const want = await E(() => [4, S.now.type[4], 1]);
    await p.selectOption('#usercc', '4:1'); await idle(); await p.waitForFunction(() => S.um[9] === 4); assert.deepEqual(await E(() => [...dev.g.slice(0x3E + 9, 0x3E + 12)]), want); assert.match(await p.textContent('.midi'), /Werkt in deze preset/);
    await E(() => { S.um = S.um.slice(); S.um[10] = (S.um[10] + 1) % 20; draw(); }); assert.match(await p.textContent('.midi'), /Werkt alleen in presets/); assert.equal(await p.inputValue('#usercc'), 'other');
    await p.selectOption('#usercc', ''); await idle(); await p.waitForFunction(() => S.um[9] === 0); assert.equal(await E(() => dev.g.slice(0x3E, 0xD4).some(x => x)), false);
    const r = await E(async () => { const o = []; for (const [a, d] of [[1, [0,0,0]], [0, [10,0,0]], [0, [4,200,0]], [0, [4,0,30]], [150, [0,0,0]], [0, [0,0]]]) o.push(await pedal.write(4, USER_CC + a, Uint8Array.from(d)).then(() => 1, () => 0)); return o.join(''); }); assert.equal(r, '000000'); await tab('sound');
  });
  await T('MIDI-controller op de computer', async () => {
    await tab('midi'); await p.click('[data-part=mac]'); await p.click('[data-act=learn]'); await says('Kies eerst'); await p.selectOption('#ctlport', 'Voetpedaal');
    const link = async (to, ...d) => { await p.selectOption('#learnto', to); await p.click('[data-act=learn]'); assert.equal(await E(() => !!S.learn), true); await E((d) => hear(...d), d); await says('is gekoppeld aan'); };
    await link('vol', 0xB2, 20, 5); await link('sw:4', 0xB0, 21, 127); await link('next', 0x90, 60, 100); await link('par:4:0', 0xB0, 22, 1); await link('looprec', 0xB0, 23, 127); assert.equal(await p.locator('#links [data-unlink]').count(), 5);
    const was = await E(() => [S.i, S.now.on[4], S.hist.length]); await E(() => { ccSent.length = 0; for (let v = 0; v < 128; v++) hear(0xB2, 20, v); hear(0xB0, 21, 0); hear(0xB0, 21, 127); hear(0xB0, 23, 0); hear(0xB0, 23, 127); hear(0xB0, 22, 127); hear(0xB0, 99, 127); }); await p.waitForTimeout(400); await idle();
    const n = await E(() => { const d = decode(dev.edit), q = pars(4, S.now.type[4])[0]; return [S.now.vol, d.vol, d.on[4], d.vals[4][0] === q[2], S.hist.length]; }); assert.deepEqual(n, [100, 100, !was[1], true, was[2] + 3]); assert.deepEqual(await E(() => ccSent), [[15, 127]]);
    await E(() => { hear(0x90, 60, 90); hear(0x80, 60, 0); hear(0x90, 60, 90); hear(0x90, 60, 0); }); await p.waitForFunction((i) => S.i === i && !S.lock, was[0] + 2); assert.equal(await E(() => dev.g[0]), was[0] + 2);
    await E((i) => { S.lock = true; hear(0xC0, i + 1); setTimeout(() => S.lock = false, 200); }, was[0]); await p.waitForFunction((i) => S.i === i && !S.lock, was[0] + 1);
    await E((i) => hear(0xC0, i), was[0]); await p.waitForFunction((i) => S.i === i && !S.lock, was[0]); assert.equal(await E(() => dirty()), false);
    await p.click('[data-act=ctlpc]'); await E(() => hear(0xC0, 50)); await p.waitForTimeout(300); assert.equal(await E(() => S.i), was[0]);
    await p.click('[data-unlink="0"]'); assert.deepEqual(await E(() => { const o = JSON.parse(localStorage.getItem('tank-pro-midi')); return [o.name, o.pc, o.links.length, goodCtl({ links: [{ from: 'x', to: 'vol' }, { from: 'cc:0:1', to: 'wis alles' }] }).links.length]; }), ['Voetpedaal', false, 4, 0]); await p.screenshot({ path: path.join(TMP, 'ctl.png') });
    assert.deepEqual(await E(() => { ctl.state = 'disconnected'; acc.onstatechange({ port: ctl }); const x = !ctlPort && !!pedal; ctl.state = 'connected'; acc.onstatechange({ port: ctl }); return [x, ctlPort === ctl]; }), [true, true]);
    await E(() => { CTL.links = []; CTL.pc = true; CTL.name = ''; keepCtl(); S.part = 'pedal'; S.tab = 'sound'; draw(); });
  });
  await T('drum- en looperscherm sluiten mee', async () => {
    await E(() => { ccSent.length = 0; }); await tab('drums'); await p.click('[data-cc="40:127"]'); await tab('looper'); await p.click('[data-cc="41:127"]'); await p.waitForTimeout(150); await p.keyboard.press('Escape'); await tab('drums'); await tab('sound'); await p.waitForTimeout(300);
    assert.deepEqual(await E(() => ccSent), [[40,127],[40,0],[41,127],[41,0]]);
  });
  await T('taal wisselen zonder iets kwijt te raken', async () => {
    const was = await E(() => [S.now.bpm, S.i]); await tab('setup'); assert.deepEqual(await E(() => { const o = [], f = S.data.fw; for (const v of ['40', '38', '35']) { S.data.fw = v; draw(); o.push($('fwstate').textContent.slice(0, 22)); } S.data.fw = f; draw(); return o; }), ['Deze versie wordt voll', 'Met deze versie kun je', 'Deze app kent deze ver']); assert.equal(await p.getAttribute('.setup .btn, .btn', 'href'), 'https://www.m-vave.com/download'); assert.deepEqual(await p.locator('.setup .lang option').allTextContents(), ['English', 'Nederlands']); await p.screenshot({ path: path.join(TMP, 'setup.png') }); await p.selectOption('.setup .lang', 'en'); await p.waitForFunction(() => lang === 'en'); assert.equal(await p.textContent('#nav [data-tab=pedals]'), 'Pedals'); assert.equal(await p.textContent('.sheet h2'), 'Settings');
    assert.deepEqual(await E(() => [document.documentElement.lang, !!pedal, S.now.bpm, S.i, [...document.body.querySelectorAll('*')].some(n => n.nodeName !== 'SCRIPT' && [...n.childNodes].some(c => c.nodeType === 3 && c.data.includes('{{')))]), ['en', true, ...was, false]); assert.match(await p.textContent('.tools'), /Save/);
    await p.selectOption('.setup .lang', 'nl'); await p.waitForFunction(() => lang === 'nl'); assert.equal(await p.textContent('#nav [data-tab=pedals]'), 'Pedalen'); assert.match(await p.textContent('.tools'), /Opslaan/); assert.equal(await E(() => localStorage.getItem('tank-pro-language')), 'nl'); await p.keyboard.press('Escape'); await tab('sound');
  });
  await T('de app verstuurt niets buiten haar eigen lijst', async () => {
    const r = await E(async () => { const o = [], n = sent.filter(r => r.cmd === 0x22).length; for (const a of [[4,0x20000000,[1]],[5,0x70000000,[0]],[6,0,[0]],[4,10,[1]],[4,EDIT+TYPE,[200]],[5,0xF0000200,[0]]]) o.push(await pedal.write(a[0], a[1], Uint8Array.from(a[2])).then(() => 'verstuurd', () => 'tegengehouden')); return [new Set(o).size, o[0], sent.filter(r => r.cmd === 0x22).length - n]; });
    assert.deepEqual(r, [1, 'tegengehouden', 0]);
  });
  await T('podium schakelt het pedaal', async () => { await tab('stage'); await p.screenshot({ path: path.join(TMP, 'stage.png') }); const i = await E(() => S.i ^ 1); await p.click(`.pad[data-preset="${i}"]`); await p.waitForFunction(i => dev.g[0] === i, i); await idle(); });
  await T('opnieuw verbinden vanuit de melding', async () => {
    const cut = () => E(() => acc.onstatechange({ port: { id: 'o', state: 'disconnected' } })), linked = async () => { await p.waitForFunction(() => pedal && !S.lock, null, { timeout: 15000 }); await idle(); };
    // in het podium: knop onderin, en je blijft in het podium
    await cut(); await p.screenshot({ path: path.join(TMP, 'lost.png') }); await p.click('#again'); await linked(); assert.equal(await E(() => S.tab), 'stage'); assert.equal(await p.isVisible('#again'), false); await tab('sound');
    // zonder wijzigingen: gewoon verder, niets geschreven
    await E(() => { sent.length = 0; }); await cut(); assert.ok(await p.isVisible('#link')); assert.equal(await p.textContent('#link'), 'Verbind opnieuw'); await p.click('#link'); await linked();
    assert.equal(await p.isVisible('#banner'), false); assert.equal(await p.isVisible('#guard'), false); assert.equal(await E(() => sent.some(r => r.cmd === 0x22)), false);
    // niet-opgeslagen naam plus pedaal dat herstart op een andere preset
    const i = await E(() => S.i); await p.fill('#name', 'Bijna kwijt'); await cut(); await E(() => { devLoad(S.i === 20 ? 21 : 20); sent.length = 0; });
    // eerst mislukt: alles blijft staan
    await E(() => { mode = 'dead'; }); await p.click('#link'); await says('geen antwoord'); assert.deepEqual(await E(() => [S.now.name, dirty(), !!pedal, S.lock]), ['Bijna kwijt', true, false, false]); assert.ok(await p.isVisible('#link'));
    await E(() => { mode = 'ok'; }); await p.click('#link'); await linked(); assert.ok(await p.isVisible('#guard')); assert.equal(await E(() => sent.some(r => r.cmd === 0x22)), false); await p.screenshot({ path: path.join(TMP, 'back.png') });
    await p.click('[data-act=back]'); await says('staan er weer'); assert.deepEqual(await E(() => [S.i, dev.g[0], S.now.name, dirty()]), [i, i, 'Bijna kwijt', true]); assert.equal(await p.isVisible('#guard'), false); await p.click('[data-act=discard]'); await says('geannuleerd');
    // pedaal zwijgt na de slaapstand zonder dat de poort verdwijnt
    await E(() => { mode = 'dead'; }); await p.waitForFunction(() => S.data.lost, null, { timeout: 15000 }); await E(() => { mode = 'ok'; });
    // zonder verbinding opgeslagen: eerst waarschuwen
    await p.fill('#name', 'Alleen hier'); await p.click('[data-act=save]'); await says('alleen in deze app'); await p.click('#link'); await says('vervallen bij het verbinden'); assert.equal(await E(() => !!pedal), false); await p.click('#link'); await linked(); assert.notEqual(await E(() => S.now.name), 'Alleen hier'); await tab('stage');
  });
  await T('losgekoppeld, ander apparaat, onbekende firmware, geen antwoord', async () => {
    await E(() => acc.onstatechange({ port: { id: 'o', state: 'disconnected' } })); assert.ok((await msg()).includes('losgekoppeld')); await home();
    await E(() => { fwid = 'TANK-Gv2_099'; sent.length = 0; }); await p.click('#connect'); await says('niet als Tank Pro'); assert.equal(await E(() => sent.length), 1);
    await E(() => { fwid = 'TANK PRO_041'; }); await p.click('#connect'); await p.waitForSelector('#work:not([hidden])'); await tab('sound'); await p.click('[data-sw="1"]'); assert.ok((await msg()).includes('Aanpassen staat uit')); assert.equal(await E(() => sent.filter(r => r.cmd === 0x22).length), 0);
    await home(); await E(() => { mode = 'dead'; }); await p.click('#connect'); await says('geen antwoord'); assert.equal(await p.isDisabled('#connect'), false);
  });
  await T('poort zelf kiezen en telefoonbreedte', async () => {
    await E(() => { mode = 'ok'; fwid = 'TANK PRO_040'; pn = 'Iets'; window.extra = true; access = null; }); await p.click('#connect'); await p.waitForSelector('#ports:not([hidden])'); await p.click('#useport'); await p.waitForSelector('#work:not([hidden])');
    await p.setViewportSize({ width: 390, height: 844 }); await p.waitForTimeout(200); for (const t of ['sound','feet','lib','stage','files']) { await tab(t); assert.ok(await E(() => document.documentElement.scrollWidth) <= 390, t); }
  });
  console.log('fouten in de pagina:', errs); await b.close(); assert.equal(errs.length, 0); console.log('ALLES OK');
})().catch(e => { console.error('MISLUKT bij', step, e); process.exit(1); });
