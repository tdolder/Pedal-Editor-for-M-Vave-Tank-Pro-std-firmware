/* Gives the editor in the Mac app the same MIDI functions as Chrome, through CoreMIDI on the Swift side. */
(() => {
  const post = (m) => window.webkit.messageHandlers.app.postMessage(m);
  const enc = (b) => { let s = ''; for (const x of b) s += String.fromCharCode(x); return btoa(s); };
  const dec = (s) => Uint8Array.from(atob(s), (c) => c.charCodeAt(0));
  const access = { sysexEnabled: true, inputs: new Map(), outputs: new Map(), onstatechange: null };
  class Port {
    constructor(p) { this.id = p.id; this.name = p.name; this.manufacturer = p.manufacturer; this.type = p.type; this.state = 'connected'; this.onmidimessage = null; }
    async open() { if (this.type === 'input') await post({ kind: 'open', id: this.id }); return this; }
    send(data) { if (this.state !== 'connected') throw new Error(L('lost.unplugged')); post({ kind: 'send', id: this.id, data: enc(data) }).catch((e) => console.error(String(e))); }
  }
  function ports(list) {
    const gone = [], come = [];
    for (const [type, map] of [['input', access.inputs], ['output', access.outputs]]) {
      const now = list.filter((p) => p.type === type), ids = new Set(now.map((p) => p.id));
      for (const [id, p] of map) if (!ids.has(id)) { p.state = 'disconnected'; map.delete(id); gone.push(p); }
      for (const p of now) if (!map.has(p.id)) { map.set(p.id, new Port(p)); come.push(map.get(p.id)); }
    }
    for (const port of [...gone, ...come]) access.onstatechange?.({ port });
  }
  Object.defineProperty(navigator, 'requestMIDIAccess', { configurable: true, value: async () => { ports(await post({ kind: 'ports' })); return access; } });
  window.tankApp = {
    ports,
    receive(id, data) { access.inputs.get(id)?.onmidimessage?.({ data: dec(data) }); },
    kept: (key) => post({ kind: 'kept', key }),
    keep: (text, key) => post({ kind: 'keep', text, key }),
    language: (text) => post({ kind: 'language', text }),
    async save(name, text) { try { return await post({ kind: 'save', name, text }); } catch (e) { throw new Error(L('file.failed', e?.message || e)); } }
  };
})();
