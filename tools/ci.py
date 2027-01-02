"""Run Ledger's Android checks locally or in Actions. Only --report writes to GitHub."""
import argparse
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
from xml.etree import ElementTree

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / 'app'
CONTEXT = 'ledger/local-android'
DOCS = {'AGENTS.md', 'CONTRIBUTING.md', 'README.md', 'CHANGELOG.md',
        'PRIVACY.md', 'SECURITY.md', '.github/pull_request_template.md'}


def read(*args):
    return subprocess.check_output(args, cwd=ROOT, encoding='utf-8').strip()


def git(*args):
    return read('git', *args)


def required(ok, reason):
    if not ok:
        raise SystemExit(reason)


def run(*args, cwd=ROOT):
    print('+', *map(str, args), flush=True)
    subprocess.run(args, cwd=cwd, check=True)


def docs_only(paths):
    return bool(paths) and all(
        p in DOCS or (p.startswith('docs/') and p.endswith('.md'))
        for p in paths
    )


def approved(rows, owner, tree):
    # GitHub returns the newest statuses first. Do not reuse a superseded result.
    status = next((s for s in rows if s.get('context') == CONTEXT), None)
    return bool(status and status.get('state') == 'success'
                and (status.get('creator') or {}).get('id') == owner
                and status.get('description') == 'Verified tree ' + tree)


CI_FILES = {'.github/workflows/ci.yml', 'tools/ci.py', 'tools/test_ci.py'}


def route(event, payload, tree):
    if event == 'push':
        return 'metadata'
    if event != 'pull_request':
        return 'full'
    pr = payload['pull_request']
    base = pr['base']['sha']
    required(git('rev-parse', 'HEAD^1') == base, 'Unexpected PR base')
    required(git('rev-parse', 'HEAD^2') == pr['head']['sha'], 'Unexpected PR head')
    raw = subprocess.check_output(
        ['git', 'diff', '--name-only', '--no-renames', '-z', base, 'HEAD'], cwd=ROOT)
    paths = [os.fsdecode(p) for p in raw.split(b'\0') if p]
    if docs_only(paths):
        return 'docs'
    repo = payload['repository']
    if (pr['head'].get('repo') or {}).get('id') != repo['id']:
        return 'full'
    # The owner's workflow-only edits run the policy tests, without compiling an unchanged app.
    if (pr['user']['id'] == repo['owner']['id'] and paths
            and all(p in CI_FILES or docs_only([p]) for p in paths)):
        return 'workflow'
    # Only accept the repository owner's report for this head AND the merged tree.
    try:
        url = f"repos/{repo['full_name']}/commits/{pr['head']['sha']}/statuses?per_page=100"
        rows = json.loads(read('gh', 'api', url))
        if approved(rows, repo['owner']['id'], tree):
            return 'local'
    except (OSError, subprocess.CalledProcessError, ValueError):
        print('Local report unavailable. Running full CI.')
    return 'full'


def metadata():
    for original, asset in [('LICENSE', 'AGPL-3.0.txt'), ('docs/images/ledger.svg', 'ledger.svg')]:
        required((ROOT / original).read_bytes() == (APP / 'assets' / asset).read_bytes(),
                 f'Bundled copy differs from {original}')
    version = re.search(r'(?m)^version: (\d+\.\d+\.\d+(?:-dev\.[1-9]\d{0,5})?)\+\d+$',
                        (APP / 'pubspec.yaml').read_text(encoding='utf-8'))
    required(version, 'Bad version in pubspec.yaml')
    version = version[1]
    if os.environ.get('GITHUB_REF_TYPE') == 'tag':
        required(os.environ['GITHUB_REF_NAME'] == 'v' + version, 'Version/tag mismatch')
    for name in ['test_ledger_mcp', 'test_ledger_phone', 'test_ci']:
        run(sys.executable, '-B', f'tools/{name}.py')
    return version


def check_manifest():
    root = APP / 'build/app/intermediates/packaged_manifests/release'
    manifests = list(root.rglob('AndroidManifest.xml'))
    required(manifests, 'Missing packaged release manifest')
    ns = '{http://schemas.android.com/apk/res/android}'
    for path in manifests:
        for service in ElementTree.parse(path).iter('service'):
            name = service.get(ns + 'name', '').split('.')[-1]
            permission = service.get(ns + 'permission')
            required(name not in {'PaymentListener', 'PaymentResultService'}
                     and permission not in {'android.permission.BIND_NOTIFICATION_LISTENER_SERVICE',
                                            'android.permission.BIND_ACCESSIBILITY_SERVICE'},
                     f'Unexpected capture service {name} in {path}')


def full(version, offline):
    flutter = shutil.which('flutter')
    required(flutter, 'Flutter missing from PATH')
    run(flutter, 'pub', 'get', '--enforce-lockfile', *(['--offline'] if offline else []), cwd=APP)
    run(flutter, 'analyze', '--no-pub', cwd=APP)
    tests = [flutter, 'test', '--no-pub', '--reporter', 'expanded']
    run(*tests, cwd=APP)
    run(*tests, '--dart-define=LEDGER_PAYMENT_CAPTURE=true',
        'test/payment_flow_test.dart', 'test/release29_test.dart',
        'test/setup_checklist_test.dart', 'test/chat_manual_test.dart',
        'test/settings_catalog_test.dart', cwd=APP)
    run(flutter, 'build', 'apk', '--release', '--no-pub', '--target-platform', 'android-arm64', cwd=APP)
    check_manifest()
    run('pwsh', '-NoProfile', '-File', 'app/mobile.ps1', 'schedule', '-Offline')
    with tempfile.TemporaryDirectory(dir=APP / 'build') as tmp:
        apk = Path(tmp) / f'Ledger-{version}-android-arm64.apk'
        shutil.copyfile(APP / 'build/app/outputs/flutter-apk/app-release.apk', apk)
        run(sys.executable, '-B', 'tools/prepare_source.py', apk, Path(tmp) / 'source.zip')


def clean(head):
    required(git('rev-parse', 'HEAD') == head and not git('status', '--porcelain'),
             'Commit changes first. Local results require a clean, unchanged checkout.')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument('--report', action='store_true', help='Run all checks and report this commit to GitHub')
    mode.add_argument('--plan', action='store_true', help='Select the Actions job mode')
    mode.add_argument('--quick', action='store_true', help='Run metadata and companion checks only')
    parser.add_argument('--offline', action='store_true', help='Use cached Flutter packages')
    args = parser.parse_args()
    head, tree = git('rev-parse', 'HEAD'), git('rev-parse', 'HEAD^{tree}')
    if args.plan:
        payload = json.loads(Path(os.environ['GITHUB_EVENT_PATH']).read_bytes())
        choice = route(os.environ['GITHUB_EVENT_NAME'], payload, tree)
        print('Android CI:', choice)
        with open(os.environ['GITHUB_OUTPUT'], 'a', encoding='utf-8') as out:
            print('mode=' + choice, file=out)
        return
    if args.report:
        clean(head)
        repo = read('gh', 'repo', 'view', '--json', 'nameWithOwner', '--jq', '.nameWithOwner')
        required(read('gh', 'api', 'user', '--jq', '.login') == repo.split('/')[0],
                 'Only the repository owner can report local checks')
        required(read('gh', 'api', f'repos/{repo}/commits/{head}', '--jq', '.sha') == head,
                 'Push this commit before reporting')
    version = metadata()
    if not args.quick:
        full(version, args.offline)
    if args.report:
        clean(head)
        run('gh', 'api', '--method', 'POST', f'repos/{repo}/statuses/{head}',
            '-f', 'state=success', '-f', 'context=' + CONTEXT,
            '-f', 'description=Verified tree ' + tree, '--jq', '.html_url // .url')


if __name__ == '__main__':
    main()
