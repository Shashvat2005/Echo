import 'dart:io';
import 'dart:ui' as ui;
import 'package:echo/design.dart';
import 'package:echo/engine.dart';
import 'package:echo/main.dart' show NavigationPanel;
import 'package:echo/vault.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _DirectFixture extends Engine {
  _DirectFixture(super.db);
  final log = <String>[];
  @override
  Future<Data> call(Data command) async {
    log.add(command['cmd'] as String);
    if (command['cmd'] == 'vaultRecycle' ||
        command['cmd'] == 'confirm' ||
        command['mode'] == 'clean') {
      throw StateError('Live recycling is forbidden in this fixture');
    }
    return invoke({...command, 'db': db});
  }
}

void main() {
  const screenshots = bool.fromEnvironment('ECHO_VAULT_SNAPSHOTS');
  for (final (name, width, height, dark) in [
    ('light', 1120.0, 740.0, false),
    ('small', 830.0, 575.0, false),
    if (screenshots) ('dark', 1240.0, 820.0, true),
    if (screenshots) ('wide', 1550.0, 960.0, true),
  ]) {
    testWidgets(
      'Vault scans, previews, archives, verifies and restores · $name',
      (t) async {
        final dpr = dark ? 2.0 : 1.0;
        t.view.physicalSize = Size(width * dpr, height * dpr);
        t.view.devicePixelRatio = dpr;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final temp =
            (screenshots && Platform.isMacOS
                    ? Directory('/private/tmp')
                    : Directory.systemTemp)
                .createTempSync('Vault-');
        addTearDown(() => temp.deleteSync(recursive: true));
        final root = temp.resolveSymbolicLinksSync();
        final locations = [
          'Projects',
          'Archives',
          'Restored',
        ].map((n) => Directory('$root/$n')..createSync()).toList();
        final folder = locations.first.path;
        void write(String name, String value) {
          final file = File('$folder/$name');
          file.parent.createSync(recursive: true);
          file.writeAsStringSync(value);
        }

        write(
          'Atlas/pubspec.yaml',
          'name: atlas\ndependencies:\n  flutter:\n    sdk: flutter',
        );
        write('Atlas/lib/main.dart', 'void main() {}');
        write('Atlas/native/Cargo.toml', '[package]\nname="atlas-native"');
        write('Atlas/native/src/lib.rs', 'pub fn size()->u32{32}');
        write('Atlas/.env', 'generated fixture only');
        write(
          'Atlas/.dart_tool/package_config.json',
          '{"generator":"pub","packages":[]}',
        );
        write('Atlas/assets/example.txt', 'generated line\n' * 35000);
        write(
          'Canvas/package.json',
          '{"dependencies":{"react":"1","next":"1"}}',
        );
        final withLink =
            Platform.isMacOS && (name == 'dark' || name == 'small');
        if (withLink) {
          Link('$folder/Atlas/alias.txt').createSync('assets/example.txt');
        }
        write('Canvas/package-lock.json', '{}');
        write('Canvas/index.ts', 'export const value = 5;\n' * 4200);
        write('Field Notes/pyproject.toml', '[project]');
        write('Field Notes/study.py', 'value=26\n' * 3100);
        write('Relay/go.mod', 'module generated.local/relay\ngo 1.22');
        write(
          'Orchard/ProjectSettings/ProjectVersion.txt',
          'm_EditorVersion: 2023.1',
        );
        write('Orchard/Assets/readme.txt', 'generated');
        write('Seaboard/pom.xml', '<artifactId>spring-boot</artifactId>');
        final engine = _DirectFixture('$root/index.sqlite');
        final picker = locations.iterator;
        if (screenshots) {
          await t.runAsync(() async {
            final font = ByteData.sublistView(
              await File('/System/Library/Fonts/SFNS.ttf').readAsBytes(),
            );
            await (FontLoader('MaterialIcons')
                  ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf')))
                .load();
            for (final family in [
              'Roboto',
              '.SF Pro Text',
              '.SF Pro Display',
            ]) {
              await (FontLoader(family)..addFont(Future.value(font))).load();
            }
          });
        }
        Future<void> snap(String state) async {
          await t.pumpAndSettle();
          // Report layout errors through Flutter's test binding.
          if (!screenshots) return;
          await t.runAsync(() async {
            final b = t.renderObject<RenderRepaintBoundary>(
              find.byKey(const Key('vault-shot')),
            );
            final img = await b.toImage();
            final data = await img.toByteData(format: ui.ImageByteFormat.png);
            final file = File('.local/vault-shots/$name/$state.png');
            await file.parent.create(recursive: true);
            await file.writeAsBytes(data!.buffer.asUint8List());
            img.dispose();
          });
        }

        Future<void> tap(String label) async {
          final target = find.text(label).first;
          expect(target, findsOneWidget, reason: label);
          await t.ensureVisible(target);
          await t.pumpAndSettle();
          await t.tap(target);
          await t.pumpAndSettle();
        }

        await t.pumpWidget(
          RepaintBoundary(
            key: const Key('vault-shot'),
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: EchoDesign.theme(
                dark ? Brightness.dark : Brightness.light,
              ),
              home: Scaffold(
                body: Row(
                  children: [
                    NavigationPanel(
                      compact: width < 980,
                      entries: const [
                        ('New scan', Icons.create_new_folder_outlined),
                        ('Compare', Icons.compare_arrows_rounded),
                        ('Project Vault', Icons.inventory_2_outlined),
                        ('History', Icons.history),
                        ('Profiles', Icons.bookmarks_outlined),
                        ('Preferences', Icons.tune_outlined),
                      ],
                      page: 'Project Vault',
                      go: (_) {},
                    ),
                    const VerticalDivider(width: 1),
                    Expanded(
                      child: ProjectVault(
                        engine: engine,
                        run: engine.call,
                        notify: (_) {},
                        pickFolder: () async =>
                            picker.moveNext() ? picker.current.path : null,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await snap('discover');
        await tap('Add folder');
        await tap('Discover projects');
        await snap('projects');
        await tap('Atlas');
        await snap('inspector');
        await tap('Close');
        await t.tap(find.bySemanticsLabel('Select Atlas'));
        await t.pumpAndSettle();
        await tap('Review options');
        await tap('Choose folder');
        if (withLink) {
          await tap('Copy internal file links as regular files');
        }
        await snap('options');
        await tap('Prepare preview');
        await snap('preview');
        await tap('Create and verify ZIP');
        await snap('results');
        expect(locations[1].listSync().whereType<File>(), hasLength(1));
        expect(File('$folder/Atlas/.env').existsSync(), isTrue);
        await tap('Restore…');
        await tap('Verify and restore');
        await snap('restored');
        expect(
          File('$root/Restored/Atlas/.env').readAsStringSync(),
          'generated fixture only',
        );
        expect(
          File(
            '$root/Restored/Atlas/.dart_tool/package_config.json',
          ).existsSync(),
          isFalse,
        );
        expect(
          File('$folder/Atlas/.dart_tool/package_config.json').existsSync(),
          isTrue,
        );
        if (withLink) {
          expect(Link('$folder/Atlas/alias.txt').existsSync(), isTrue);
          expect(Link('$root/Restored/Atlas/alias.txt').existsSync(), isFalse);
          expect(
            File('$root/Restored/Atlas/alias.txt').readAsStringSync(),
            File('$folder/Atlas/assets/example.txt').readAsStringSync(),
          );
        }
        await tap('Done');
        await tap('Archive library');
        await snap('library');
        await tap('Atlas');
        await snap('guide');
        await tap('Close');
        expect(
          engine.log,
          containsAllInOrder([
            'vaultDiscover',
            'vaultPlan',
            'vaultRun',
            'vaultRestore',
          ]),
        );
        await t.pumpWidget(const SizedBox());
      },
    );
  }
}
