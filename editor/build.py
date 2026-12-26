"""Joins the page, fonts, model list, drawings, texts and app into one file.

python3 build.py       starts in English
python3 build.py nl    starts in another language; every file in lang/ is included, and the Settings page lists them all
"""
import base64, json, re, sys
from pathlib import Path
import units
H = Path(__file__).resolve().parent
lang = sys.argv[1] if len(sys.argv) > 1 else 'en'
load = lambda n: json.loads((H / 'lang' / f'{n}.json').read_text(encoding='utf-8'))
base, texts = load('en'), {}
for n in ['en'] + sorted(p.stem for p in (H / 'lang').glob('*.json') if p.stem != 'en'):
    other = load(n)
    for k in sorted(set(base) - set(other)): print(f'{n}: not translated, stays English:', k)
    for k, v in other.items():
        if k not in base: raise SystemExit(f'unknown key in {n}.json: {k}')
        if set(re.findall(r'\{\d\}', v)) != set(re.findall(r'\{\d\}', base[k])): raise SystemExit(f'{n}.json: {k} needs the same {{0}}, {{1}} as in en.json')
    texts[n] = {**base, **other}
if lang not in texts: raise SystemExit(f'there is no lang/{lang}.json')
font = lambda n: base64.b64encode((H / 'fonts' / n).read_bytes()).decode()
shell = (H / 'shell.html').read_text(encoding='utf-8').replace('@GEIST@', font('geist.woff2')).replace('@MONO@', font('geist-mono.woff2')).replace('@PLATE@', font('londrina.woff2'))
for k in re.findall(r'\{\{([\w.]+)\}\}', shell):
    if k not in base: raise SystemExit(f'shell.html uses an unknown text: {k}')
page = {n: {k: v for k, v in t.items() if not k.startswith('mac.')} for n, t in texts.items()}
script = 'const TEXTS = ' + json.dumps(page, ensure_ascii=False).replace('<', '\\u003c') + f', FIRST = {lang!r};\n' + (H / 'cat.js').read_text(encoding='utf-8').strip() + '\n' + units.script() + (H / 'app.js').read_text(encoding='utf-8')
out = shell + "'use strict';\n" + script + '</script>\n</body>\n</html>\n'
(H / 'tank-pro-editor.html').write_text(out, encoding='utf-8'); (H / 'mac' / 'tank-pro-editor.html').write_text(out, encoding='utf-8')
(H / 'mac' / 'lang.json').write_text(json.dumps({n: {k: v for k, v in t.items() if k.startswith('mac.')} for n, t in texts.items()}, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
