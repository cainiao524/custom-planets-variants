"""Report required FileDiver exports without reading credentials or changing files."""
import argparse
import hashlib
import json
from pathlib import Path

REQUIRED = (
    'generated_planet_data', 'generated_planet_region_settings',
    'generated_region_settings', 'generated_zone_data',
    'generated_generation_settings', 'generated_environment_settings',
    'generated_stratagem_settings', 'generated_stratagem_upgrade_settings',
    'generated_entities',
)
EXTENSIONS = ('.dl_bin', '.plain.dl_bin', '.dl_bin.json', '.json', '.csv')


def inspect(root):
    root = Path(root)
    if not root.is_dir():
        raise ValueError('expected extracted directory')
    matches = {k: [] for k in REQUIRED}
    for path in sorted(root.rglob('*')):
        if path.is_symlink() or not path.is_file():
            continue
        if not path.resolve().is_relative_to(root.resolve()):
            continue
        for key in REQUIRED:
            if path.name.lower() not in {key + ext for ext in EXTENSIONS}:
                continue
            with path.open('rb') as stream:
                sha = hashlib.file_digest(stream, 'sha256').hexdigest()
            matches[key].append({'path': path.relative_to(root).as_posix(),
                                 'bytes': path.stat().st_size, 'sha256': sha,
                                 'format': 'binary' if path.name.endswith('.dl_bin') else 'export'})
    return {'expectedBuild': 26926980, 'buildVerified': False,
            'tables': matches, 'missing': [k for k, v in matches.items() if not v],
            'missingBinary': [k for k, v in matches.items() if not any(r['format'] == 'binary' for r in v)],
            'note': 'Names and checksums only; decoding and build identity require independent verification.'}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('directory', type=Path)
    args = parser.parse_args()
    print(json.dumps(inspect(args.directory), ensure_ascii=False, indent=2))


if __name__ == '__main__':
    main()
