"""Read-only evidence from the Windows this runs on, for every registry value in the catalogue:
 - admx: the Microsoft policy that defines it (C:/Windows/PolicyDefinitions)
 - binaries: Windows files that contain the name as text. No file at all is a strong hint of a placebo
   (or of a value from another Windows version, or a name built at run time). Presence alone proves nothing.
Output: data/evidence-<build>.json"""
import json, os, re, sys
import xml.etree.ElementTree as ET
from collections import defaultdict
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path
root = Path(__file__).resolve().parents[2]; win = Path(os.environ.get('SystemRoot', 'C:/Windows'))
W = re.compile(rb'(?:[\x20-\x7e]\x00){3,200}'); A = re.compile(rb'[\x21-\x7e]{6,120}')
names = set()
def init(n): global names; names = n
def look(files):
    hit = []
    for f in files:
        try: b = open(f, 'rb').read()
        except OSError: continue
        found = {m.group().decode('utf-16-le').lower() for m in W.finditer(b)} | {m.group().decode().lower() for m in A.finditer(b)}
        hit += [(n, os.path.basename(f)) for n in found & names]
    return hit
def admx():
    out = defaultdict(list)
    for f in win.glob('PolicyDefinitions/*.admx'):
        b = f.read_bytes(); b = (b.decode('utf-16') if b[:2] in (b'\xff\xfe', b'\xfe\xff') else b.decode('utf-8-sig')); t = ET.fromstring(re.sub(r'^\s*<\?xml.*?\?>', '', b)); ns = t.tag.split('}')[0] + '}'
        for p in t.iter(ns + 'policy'):
            hive = {'Machine': ['HKLM'], 'User': ['HKCU'], 'Both': ['HKLM', 'HKCU']}[p.get('class')]
            sup = p.find(ns + 'supportedOn'); sup = sup.get('ref') if sup is not None else ''
            for el in [p] + list(p.iter()):
                if el.get('valueName'):
                    for h in hive:
                        s = f"{f.name}:{p.get('name')} [{sup}]"; k = f"reg|{h}\\{el.get('key') or p.get('key')}|{el.get('valueName')}".lower()
                        if s not in out[k]: out[k].append(s)
    return out
if __name__ == '__main__':
    facts = sorted({t for f in (root / 'catalog').glob('*.json') for d in [json.loads(f.read_text('utf8'))] for t in
                    [f"reg|{a['path']}|{a['name']}" for e in d['entries'] for a in e['actions'] if a.get('name') and a['type'] == 'registry'] + [t for r in d['rejected'] for t in r['targets'] if '*' not in t]})
    want = {f.rsplit('|', 1)[1].lower() for f in facts if f.startswith('reg|')}
    want = {n for n in want if len(n) >= 4}
    files = [str(p) for pat in ('*.dll', '*.exe', '*.sys') for p in (win / 'System32').glob(pat)] + [str(p) for p in (win / 'System32/drivers').glob('*.sys')]
    files += [str(win / 'explorer.exe')] + [str(p) for d in ('SystemApps', 'ImmersiveControlPanel', 'ShellComponents', 'ShellExperiences', 'System32/oobe', 'System32/wbem') for e in ('*.dll', '*.exe') for p in (win / d).rglob(e)]
    files.sort(key=lambda f: -os.path.getsize(f))
    n = 160; hits = defaultdict(set)
    with ProcessPoolExecutor(12, initializer=init, initargs=(want,)) as ex:
        for r in ex.map(look, [files[i::n] for i in range(n)]):
            for k, f in r: hits[k].add(f)
    pol = admx(); build = sys.getwindowsversion().build
    out = {f: {**({'admx': pol[f.lower()][:3]} if f.lower() in pol else {}), 'binaries': sorted(hits.get(f.rsplit('|', 1)[1].lower(), ()))[:6]} for f in facts if f.startswith('reg|') and len(f.rsplit('|', 1)[1]) >= 4}
    (root / f'data/evidence-{build}.json').write_text(json.dumps({'build': build, 'files': len(files), 'facts': out}, indent=0), 'utf8')
    print(build, len(files), 'files;', len(out), 'facts;', sum('admx' in v for v in out.values()), 'policy;', sum(not v['binaries'] and 'admx' not in v for v in out.values()), 'with no trace')
