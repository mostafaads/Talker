import subprocess
import tarfile
from pathlib import Path
from shutil import copyfile
from sys import argv


root = Path(__file__).resolve().parents[3]
ref = argv[1] if len(argv) == 2 else 'HEAD'
revision = subprocess.check_output(
    ['git', 'rev-parse', '--verify', f'{ref}^{{commit}}'], cwd=root, text=True,
).strip()
stage = root / 'local' / f'ledger-archive-job-smoke-{revision[:8]}'
stage.mkdir(parents=True, exist_ok=True)
export = stage / 'mobile.tar'
subprocess.run(['git', 'archive', '--format=tar', f'--output={export}', revision, 'mobile'],
               cwd=root, check=True)
with tarfile.open(export) as archive:
    archive.extractall(stage, filter='data')

mobile = stage / 'mobile'
fixture = mobile / 'tool/ledger_archive_job_smoke'
debug = mobile / 'android/app/src/debug'
native = debug / 'kotlin/com/talkerapp/talker'
native.mkdir(parents=True, exist_ok=True)
copyfile(fixture / 'LedgerArchiveSmokeJob.kt', native / 'LedgerArchiveSmokeJob.kt')
copyfile(fixture / 'AndroidManifest.xml', debug / 'AndroidManifest.xml')
copyfile(root / 'mobile/android/local.properties', mobile / 'android/local.properties')

gradle = mobile / 'android/app/build.gradle.kts'
body = gradle.read_text(encoding='utf-8')
original = 'applicationId = "com.talkerapp.talker"'
assert body.count(original) == 1
gradle.write_text(body.replace(original, 'applicationId = "com.talkerapp.talker.ledgerjobsmoke"'),
                  encoding='utf-8')
print(mobile)
