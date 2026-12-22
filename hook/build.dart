import 'dart:io';
import 'package:hooks/hooks.dart';
import 'package:code_assets/code_assets.dart';

Future<void> main(List<String> args) async {
  await build(args, (input, output) async {
    if (!input.config.buildCodeAssets) return;
    final code = input.config.code;
    final win = code.targetOS == OS.windows;
    if (!win && code.targetOS != OS.macOS) {
      throw UnsupportedError('Desktop only');
    }
    final arch = code.targetArchitecture == Architecture.arm64
        ? 'aarch64'
        : 'x86_64';
    final target = win ? 'x86_64-pc-windows-msvc' : '$arch-apple-darwin';
    final root = input.packageRoot;
    final native = root.resolve('native/');
    final local = root.resolve('.local/');
    final env = <String, String>{};
    if (File.fromUri(local.resolve('cargo/bin/cargo')).existsSync()) {
      env['CARGO_HOME'] = local.resolve('cargo').toFilePath();
      env['RUSTUP_HOME'] = local.resolve('rustup').toFilePath();
      env['PATH'] =
          '${local.resolve("cargo/bin").toFilePath()}:${Platform.environment["PATH"]}';
    }
    final result = await Process.run(
      'cargo',
      ['build', '--locked', '--release', '--lib', '--target', target],
      workingDirectory: native.toFilePath(),
      environment: env,
    );
    if (result.exitCode != 0) {
      throw StateError('Rust build failed for $target\n${result.stderr}');
    }
    final name = win ? 'echo_core.dll' : 'libecho_core.dylib';
    final file = input.outputDirectory.resolve(name);
    await File.fromUri(
      native.resolve('target/$target/release/$name'),
    ).copy(file.toFilePath());
    output.assets.code.add(
      CodeAsset(
        package: input.packageName,
        name: 'engine.dart',
        linkMode: DynamicLoadingBundled(),
        file: file,
      ),
    );
    output.dependencies.addAll([
      native.resolve('Cargo.toml'),
      native.resolve('Cargo.lock'),
      ...Directory.fromUri(
        native.resolve('src/'),
      ).listSync(recursive: true).whereType<File>().map((f) => f.uri),
    ]);
  });
}
