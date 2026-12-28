"""Takes the model list, drawings, texts and fonts over from the browser editor. Needs Python with fonttools and brotli.

python3 native/tools/generate.py editor
"""
import json, sys
from pathlib import Path
H, E = Path(__file__).resolve().parent.parent, Path(sys.argv[1]).resolve()
sys.path.insert(0, str(E)); sys.dont_write_bytecode = True
import units
lines = (E / 'cat.js').read_text(encoding='utf-8').splitlines()
get = lambda name: json.loads(next(l for l in lines if l.startswith(f'const {name}='))[len(name) + 7:].rstrip().rstrip(';'))
models = get('C'); models['FX2'] = models['FX1']
drawings = {'defs': units.DEFS, 'units': [{'width': w, 'svg': s} for w, s in units.U.values()], 'plates': units.PLATES}
extra = json.loads((H / 'tools' / 'texts.json').read_text(encoding='utf-8'))
texts = {n: {**json.loads((E / 'lang' / f'{n}.json').read_text(encoding='utf-8')), **extra.get(n, {})} for n in sorted(p.stem for p in (E / 'lang').glob('*.json'))}
def swift(name, value):
    s = json.dumps(value, ensure_ascii=False, separators=(',', ':'))
    assert '"##' not in s
    return f'let {name} = ##"{s}"##\n'
out = '// Made by tools/generate.py from the current editor. Do not edit by hand.\n' + swift('generatedCatalog', {'parameters': get('P'), 'models': models}) + swift('generatedDrawings', drawings) + swift('generatedTexts', texts)
(H / 'Sources' / 'TankCore' / 'Generated.swift').write_text(out, encoding='utf-8')
from fontTools.ttLib import TTFont
for n in ('geist', 'geist-mono', 'londrina'):
    f = TTFont(E / 'fonts' / f'{n}.woff2'); f.flavor = None; f.save(H / 'Fonts' / f'{n}.ttf'); print(n, f['name'].getDebugName(1), f['name'].getDebugName(6), 'fvar' in f)
