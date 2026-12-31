"""Package only the Rust/Flutter app and the verified HTTP proxy runtime."""
import argparse, hashlib, io, json, lzma, re, shutil, subprocess, zipfile
from pathlib import Path
from proxy_runtime_policy import include_proxy_file, runtime_contents
from font_assets import verify_icons

ROOT=Path(__file__).resolve().parents[1]
# 版本只维护在 Cargo.toml；发布目录名与清单必须与单文件载荷前缀一致。
version=re.search(r'^version\s*=\s*"([^"]+)"',(ROOT/'backend/Cargo.toml').read_text('utf8'),re.M).group(1)
p=argparse.ArgumentParser()
p.add_argument('--output',type=Path,required=True)
p.add_argument('--proxy-runtime',type=Path,required=True)
p.add_argument('--solid-payload',type=Path,help='Write an XZ launcher payload containing the complete distribution')
p.add_argument('--encrypt',action='store_true',help='Encrypt the solid payload; the launcher must be built with CPV_PAYLOAD_ENCRYPTED=1')
p.add_argument('--channel',default='',help='Release channel written to the manifest, e.g. preview')
p.add_argument('--launcher-only',action='store_true',help='Prepare the launcher payload without generating distribution ZIP files')
p.add_argument('--flutter-build',type=Path,default=ROOT/'ui/build/windows/x64/runner/Release')
p.add_argument('--rust-build',type=Path,default=ROOT/'backend/target/release')
p.add_argument('--crt-runtime',type=Path,help='Directory containing the official Microsoft x64 CRT redistributable DLLs')
a=p.parse_args()
if a.launcher_only and not a.solid_payload:
    p.error('--launcher-only requires --solid-payload')
verify_icons(a.flutter_build)
if not (a.flutter_build/'url_launcher_windows_plugin.dll').is_file():
    p.error('Windows browser launcher plugin is missing from the Flutter build')

# Redistributable CRT files: no installer or development SDK in the package.
crt_names = ['msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll']
if a.crt_runtime:
    crt_runtime = a.crt_runtime
    missing = [name for name in crt_names if not (crt_runtime / name).is_file()]
    if missing:
        p.error('Missing Microsoft x64 CRT files: ' + ', '.join(missing))
else:
    redists = sorted(Path('C:/Program Files/Microsoft Visual Studio/2022/Community/VC/Redist/MSVC').glob('*/x64/Microsoft.VC143.CRT'))
    crt_runtime = redists[-1] if redists else None

out=a.output.resolve();release=out/('CPV_'+version)
if release.exists():p.error('Use a fresh package output directory')
release.mkdir(parents=True)
for file in a.flutter_build.rglob('*'):
    if not file.is_file() or file.suffix.lower() in {'.pdb','.lib','.exp','.ilk'}:continue
    relative=file.relative_to(a.flutter_build)
    if relative.as_posix()=='cpv.exe':relative=Path('自定义星球和变种.exe')
    dst=release/relative;dst.parent.mkdir(parents=True,exist_ok=True);shutil.copy2(file,dst)
for name in ['cpv-core.exe','cpv-steam-bridge.exe']:shutil.copy2(a.rust_build/name,release/name)
(release/'proxy').mkdir()
shutil.copy2(ROOT/'proxy/war_status_addon.py',release/'proxy/war_status_addon.py')

if crt_runtime:
    for name in crt_names:
        if (crt_runtime / name).is_file():
            shutil.copy2(crt_runtime / name, release / name)

metadata = json.loads((a.proxy_runtime / 'runtime.json').read_text('utf8'))
if metadata['core'] != 'mitmproxy' or metadata['version'] != '12.3.1':
    p.error('Expected mitmproxy 12.3.1')
kept = {name: digest for name, digest in metadata['files'].items() if include_proxy_file(name)}
for name, digest in kept.items():
    file = (a.proxy_runtime / name).resolve()
    if not file.is_relative_to(a.proxy_runtime.resolve()):
        p.error('Runtime path escapes source directory')
    raw = file.read_bytes()
    if hashlib.sha256(raw).hexdigest() != digest:
        p.error('Runtime hash mismatch: ' + name)
    body = runtime_contents(name, raw)
    dst = release / 'mitmproxy' / name
    dst.parent.mkdir(parents=True, exist_ok=True)
    dst.write_bytes(body)
    kept[name] = hashlib.sha256(body).hexdigest()
metadata['files'] = kept
metadata['capture_modes'] = ['regular', 'upstream']
(release / 'mitmproxy/runtime.json').write_text(json.dumps(metadata, indent=2), 'utf8')
(release/'licenses').mkdir()
for name in ['Morrow-LICENSE','Morrow-NOTICE','Morrow-PROVENANCE.md','lzma-rust2-LICENSE','hd2-datamined-LICENSE']:
    shutil.copy2(ROOT/'licenses'/name,release/'licenses'/name)
shutil.copy2(ROOT/'licenses/Morrow-LICENSE',release/'LICENSE')
# Retain the historical GPL text as a notice, separate from the application.
shutil.copy2(ROOT/'licenses/SHODAN-LICENSE', release/'licenses/GPL-3.0.txt')
(release / 'docs').mkdir(exist_ok=True)
shutil.copy2(ROOT / 'docs/UPDATE_OFFICIAL_GRANTS.md', release / 'docs/UPDATE_OFFICIAL_GRANTS.md')
shutil.copy2(ROOT / 'docs/MUSE_OFFICIAL_SYNC.md', release / 'docs/MUSE_OFFICIAL_SYNC.md')
for name in ['README.md', 'README.en.md']:
    readme = (ROOT / name).read_text('utf8')
    # GitHub previews are source artifacts. The portable app need not ship test data.
    readme = readme.replace('](ui/test/previews/', f'](https://github.com/cainiao524/custom-planets-variants/raw/v{version}/ui/test/previews/')
    (release / name).write_text(readme, 'utf8')
files={f.relative_to(release).as_posix():hashlib.sha256(f.read_bytes()).hexdigest() for f in release.rglob('*') if f.is_file()}
(release/'manifest.json').write_text(json.dumps({'product':'CPV','version':version,'channel':a.channel,'files':files},ensure_ascii=False,indent=2),'utf8')
if a.solid_payload:
    stored = io.BytesIO()
    entries = sorted((f for f in release.rglob('*') if f.is_file()),
                     key=lambda f: (f.suffix.lower(), f.as_posix()))
    with zipfile.ZipFile(stored, 'w', zipfile.ZIP_STORED) as z:
        for f in entries:
            z.write(f, release.name + '/' + f.relative_to(release).as_posix())
    a.solid_payload.parent.mkdir(parents=True, exist_ok=True)
    with lzma.open(a.solid_payload, 'wb', preset=6) as payload:
        payload.write(stored.getbuffer())
    if getattr(a, 'encrypt', False):
        # 载入器按 SHA-256 计数器流解密：文件头是 16 字节随机盐，之后是密文。
        import hashlib, os
        salt = os.urandom(16)
        key = hashlib.sha256(b'cpv-payload-v1' + version.encode('utf-8') + salt).digest()
        body = a.solid_payload.read_bytes()
        encrypted = bytearray(salt)
        for start in range(0, len(body), 32):
            block = hashlib.sha256(key + start.to_bytes(8, 'little')).digest()
            chunk = body[start:start + 32]
            encrypted.extend(x ^ y for x, y in zip(chunk, block))
        a.solid_payload.write_bytes(bytes(encrypted))
if a.launcher_only:
    print(json.dumps({'release':str(release),'files':len(files)},ensure_ascii=False))
    raise SystemExit(0)
archive=out/(release.name+'_Windows.zip')
with zipfile.ZipFile(archive,'w',zipfile.ZIP_DEFLATED,compresslevel=9) as z:
    for f in release.rglob('*'):
        if f.is_file():z.write(f,release.name+'/'+f.relative_to(release).as_posix())
source=out/(release.name+'_Source.zip')
# Use Git's tracked paths in a worktree. This includes documentation and tests
# without publishing untracked local data or Flutter's generated plugin files.
if (ROOT / '.git').exists() and shutil.which('git'):
    paths = subprocess.check_output(['git', 'ls-files', '--cached', '-z'], cwd=ROOT)
    with zipfile.ZipFile(source, 'w', zipfile.ZIP_DEFLATED, compresslevel=9) as z:
        for path in paths.decode('utf8').split('\0'):
            if path:
                file = ROOT / path
                if not file.resolve().is_relative_to(ROOT) or file.is_symlink():
                    p.error(f'Unsupported source path: {path}')
                z.write(file, 'CPV_Source/' + path)
else:
    # The downloadable source archive can also be rebuilt without Git.
    with zipfile.ZipFile(source,'w',zipfile.ZIP_DEFLATED,compresslevel=9) as z:
        for folder in ['backend/src','assets','proxy','licenses','ui/lib','ui/assets','ui/shaders','ui/windows','ui/test','docs','research/hidden-content']:
            for f in (ROOT/folder).rglob('*'):
                if folder=='licenses' and f.name.startswith('Qt-'):continue
                if folder=='assets' and f.name in {'i18n-en.json','app.manifest','icon-prompt.txt'}:continue
                if folder=='ui/windows' and f.name.startswith('generated_'):continue
                if folder=='ui/test' and f.is_relative_to(ROOT/'ui/test/failures'):continue
                if f.is_file() and not any(part in {'ephemeral','__pycache__'} for part in f.parts):z.write(f,'CPV_Source/'+f.relative_to(ROOT).as_posix())
        for name in ['.gitattributes','.gitignore','LICENSE','AGENTS.md','README.md','README.en.md','backend/Cargo.toml','backend/Cargo.lock','backend/build.rs','ui/pubspec.yaml','ui/pubspec.lock','ui/analysis_options.yaml','ui/.gitignore','ui/.metadata','ui/README.md','tools/build-rust.ps1','tools/build-flutter.ps1','tools/package-rust.py','tools/proxy_runtime_policy.py','tools/font_assets.py','tools/check_official_grants.dart','tools/check_effect_texts.dart','tools/muse_official_sync.dart','tools/muse_sync_test.dart','tools/sync_region_templates.py','tools/audit_stratagems.py','tools/check_hellforge_session.py','tools/audit_buzzard_regions.py','tests/test_local_permits.py','tests/test_registration_history.py','tests/test_catalog.py','tests/test_current_catalogs.py','tests/test_login_route.py','tests/test_release_runtime.py','tests/test_hidden_stratagem_catalog.py','tests/test_stratagem_catalog.py','tests/test_translations.py','tests/test_war_status_addon.py','tests/test_rust_core.py']:
            z.write(ROOT/name,'CPV_Source/'+name)
hashes={f.name:hashlib.sha256(f.read_bytes()).hexdigest() for f in [archive,source]}
(out/'SHA256SUMS.txt').write_text(''.join(f'{digest}  {name}\n' for name,digest in hashes.items()),'utf8')
print(json.dumps({'release':str(release),'zip_bytes':archive.stat().st_size,'source_bytes':source.stat().st_size,'files':len(files)},ensure_ascii=False))
