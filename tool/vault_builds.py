"""Offline rebuild probes for a macOS development machine with the named SDKs.

Only source authored below is executed. No scripts from imported archives,
real projects or registry downloads. The first argument is the Echo library.
"""
import hashlib
import os
from pathlib import Path
import subprocess
import tempfile
import zipfile
from smoke import request


def digest(file):
    return hashlib.sha256(file.read_bytes()).digest()


def checks(root):
    env = dict(os.environ, GIT_CONFIG_NOSYSTEM='1', GIT_CONFIG_GLOBAL=os.devnull,
               GIT_TERMINAL_PROMPT='0', GOPROXY='off', GOTOOLCHAIN='local',
               DOTNET_CLI_TELEMETRY_OPTOUT='1', DOTNET_GENERATE_ASPNET_CERTIFICATE='false',
               DOTNET_ADD_GLOBAL_TOOLS_TO_PATH='false', DOTNET_NOLOGO='1',
               DOTNET_CLI_HOME=str(root/'dotnet'),
               DOTNET_CLI_WORKLOAD_UPDATE_NOTIFY_DISABLE='1', NUGET_PACKAGES=str(root/'nuget'),
               npm_config_cache=str(root/'npm'), npm_config_offline='true',
               npm_config_ignore_scripts='true', npm_config_audit='false',
               npm_config_userconfig=os.devnull, npm_config_fund='false')
    db = root/'test.sqlite'
    src, dest, out = (root/p for p in ['generated', 'restored', 'output'])
    for d in [src, dest, out]:
        d.mkdir()

    def call(at, *args):
        subprocess.run(args, cwd=at, env=env, check=True, timeout=120, stdout=subprocess.DEVNULL)

    def make(name, sources):
        for rel, text in sources.items():
            f = src/name/rel
            f.parent.mkdir(parents=True, exist_ok=True)
            f.write_text(text, encoding='utf-8')
        return src/name

    def restore(project, tech):
        source = {f.relative_to(project): digest(f) for f in project.rglob('*') if f.is_file()}
        info = request(db, 'vaultDiscover', roots=[str(project)])['projects'][0]
        assert tech in info['technologies'], info
        plan = request(db, 'vaultPlan', projects=[str(project)], destination=str(out))
        result = request(db, 'vaultRun', token=plan['token'], confirmed=True)['results'][0]
        assert result.get('verified'), result
        with zipfile.ZipFile(result['path']) as z:
            assert z.testzip() is None
        copy = Path(request(db, 'vaultRestore', path=result['path'], destination=str(dest))['path'])
        for rel, before in source.items():
            assert digest(project/rel) == before
            if (copy/rel).is_file():
                assert digest(copy/rel) == before
            else:
                assert str(rel) in ('.dart_tool/package_config.json', 'target/classes/Example.class'), rel
        print(tech, 'verified, omitted', plan['excludedFiles'], 'files', flush=True)
        return copy

    p = make('mobile', {
        'pubspec.yaml': 'name: generated_mobile\nenvironment:\n  sdk: ">=3.0.0 <4.0.0"\ndependencies:\n  flutter:\n    sdk: flutter\ndev_dependencies:\n  flutter_test:\n    sdk: flutter\n',
        'lib/app.dart': "import 'package:flutter/widgets.dart';\nconst view = Text('Echo', textDirection: TextDirection.ltr);",
        'test/app_test.dart': """import 'package:flutter_test/flutter_test.dart';
import 'package:generated_mobile/app.dart';
void main() { testWidgets('renders text', (t) async {
  await t.pumpWidget(view); expect(find.text('Echo'),findsOneWidget);
}); }""",
    })
    call(p, 'flutter', 'pub', 'get', '--offline')
    copy = restore(p, 'Flutter')
    assert not (copy/'.dart_tool/package_config.json').exists()
    call(copy, 'flutter', 'pub', 'get', '--offline')
    call(copy, 'flutter', 'test', '--no-pub', 'test/app_test.dart')

    p = make('node', {
        'package.json': '{"name":"generated","version":"1.0.0","dependencies":{"helper":"file:vendor/helper"}}',
        'vendor/helper/package.json': '{"name":"helper","version":"1.0.0"}',
        'vendor/helper/index.js': 'module.exports = 42;',
        'main.js': 'require("assert").strictEqual(require("helper"), 42);',
    })
    call(p, 'npm', 'install', '--install-links', '--ignore-scripts', '--offline')
    assert (p/'node_modules/helper/index.js').is_file()
    copy = restore(p, 'Node.js')
    call(copy, 'npm', 'ci', '--install-links', '--ignore-scripts', '--offline')
    call(copy, 'node', 'main.js')

    p = make('java', {
        'pom.xml': '<project><modelVersion>4.0.0</modelVersion><groupId>local</groupId><artifactId>generated</artifactId><version>1</version></project>',
        'src/main/java/Example.java': 'public class Example { public static void main(String[] args) { if (6 * 7 != 42) throw new AssertionError(); } }',
    })
    call(p, 'javac', '-proc:none', '-d', 'target/classes', 'src/main/java/Example.java')
    copy = restore(p, 'Maven')
    assert not (copy/'target/classes/Example.class').exists()
    call(copy, 'javac', '-proc:none', '-d', 'target/classes', 'src/main/java/Example.java')
    call(copy, 'java', '-cp', 'target/classes', 'Example')

    p = make('native', {
        'CMakeLists.txt': 'cmake_minimum_required(VERSION 3.18)\nproject(Generated CXX)\nadd_executable(answer main.cpp)\n',
        'main.cpp': 'int main(){return (6 * 7 == 42) ? 0 : 1;}',
    })
    copy = restore(p, 'CMake')
    call(copy, 'cmake', '-S', '.', '-B', 'build')
    call(copy, 'cmake', '--build', 'build')
    call(copy, './build/answer')

    p = make('swift', {
        'Package.swift': '// swift-tools-version: 5.9\nimport PackageDescription\nlet package = Package(name:"Check",targets:[.executableTarget(name:"Check")])',
        'Sources/Check/main.swift': 'precondition(6 * 7 == 42)\n',
    })
    copy = restore(p, 'SwiftPM')
    call(copy, 'swift', 'build', '--disable-automatic-resolution', '--scratch-path', str(root/'swift-build'))
    call(copy, str(root/'swift-build/debug/Check'))

    p = make('net', {
        'Local.csproj': '<Project Sdk="Microsoft.NET.Sdk"><PropertyGroup><OutputType>Exe</OutputType><TargetFramework>net10.0</TargetFramework></PropertyGroup></Project>',
        'NuGet.Config': '<configuration><packageSources><clear/></packageSources></configuration>',
        'Program.cs': 'System.Console.WriteLine(6 * 7);',
    })
    copy = restore(p, '.NET')
    call(copy, 'dotnet', 'restore', '--configfile', 'NuGet.Config')
    call(copy, 'dotnet', 'run', '--no-restore')

    p = make('ruby', {'Gemfile': '# local only', 'test.rb': 'raise unless 6*7 == 42'})
    copy = restore(p, 'Ruby')
    call(copy, 'ruby', '--disable-gems', 'test.rb')

    p = make('repository', {'package.json': '{"name":"sample"}', 'source.js': '// committed'})
    git = ['git', '-c', 'core.hooksPath=/dev/null', '-c', 'user.name=Generated',
           '-c', 'user.email=generated@example.invalid']
    call(p, *git, 'init', '--template=', '--quiet')
    call(p, *git, 'add', 'source.js')
    call(p, *git, 'commit', '-q', '-m', 'generated fixture')
    (p/'source.js').write_text('// uncommitted')
    (p/'untracked.js').write_text('// untracked')
    copy = restore(p, 'Node.js')
    call(copy, *git, 'fsck', '--full')
    call(copy, *git, 'rev-parse', '--verify', 'HEAD')
    print('All offline build, run and Git integrity checks passed.')


if __name__ == '__main__':
    if not __debug__:
        raise RuntimeError('Run with assertions enabled')
    with tempfile.TemporaryDirectory(prefix='echo-restored-builds-') as folder:
        checks(Path(folder).resolve())
