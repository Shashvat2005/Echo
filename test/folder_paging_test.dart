import 'dart:io';

import 'package:echo/engine.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'folder previews page through generated rows and protect stale plans',
    () async {
      final temp = await Directory.systemTemp.createTemp('echo-folder-pages-');
      addTearDown(() => temp.delete(recursive: true));
      final source = await Directory('${temp.path}/source').create();
      final destination = await Directory('${temp.path}/destination').create();

      // Shared files exercise Skip identical, one colliding name exercises the
      // conflict policy, and one free source name exercises Copy.
      for (var i = 0; i < 204; i++) {
        final bytes = 'shared-$i';
        await File('${source.path}/shared-$i.txt').writeAsString(bytes);
        await File('${destination.path}/shared-$i.txt').writeAsString(bytes);
      }
      await File(
        '${source.path}/collision.txt',
      ).writeAsString('source version');
      await File(
        '${destination.path}/collision.txt',
      ).writeAsString('destination version');
      await File('${source.path}/new.txt').writeAsString('source only');
      await File(
        '${destination.path}/destination-only.txt',
      ).writeAsString('destination only');

      final engine = Engine('${temp.path}/index.sqlite');
      final compared = await engine.call({
        'cmd': 'compare',
        'left': source.path,
        'right': destination.path,
      });
      expect((compared['rows'] as List), hasLength(200));
      expect(compared['count'], 208);
      expect(compared['counts'], isA<Map>());
      expect(compared['preview'], isA<int>());

      final sharedPage = await engine.call({
        'cmd': 'folderPage',
        'preview': compared['preview'],
        'offset': 0,
        'filter': 'Shared',
      });
      expect((sharedPage['rows'] as List), hasLength(200));
      final laterShared = await engine.call({
        'cmd': 'folderPage',
        'preview': compared['preview'],
        'offset': 200,
        'filter': 'Shared',
      });
      expect((laterShared['rows'] as List), hasLength(4));
      final sourceOnly = await engine.call({
        'cmd': 'folderPage',
        'preview': compared['preview'],
        'offset': 0,
        'filter': 'Source only',
      });
      expect((sourceOnly['rows'] as List), hasLength(2));
      final destinationOnly = await engine.call({
        'cmd': 'folderPage',
        'preview': compared['preview'],
        'offset': 0,
        'filter': 'Destination only',
      });
      expect((destinationOnly['rows'] as List), hasLength(2));

      final firstPlan = await engine.call({
        'cmd': 'mergePlan',
        'left': source.path,
        'right': destination.path,
      });
      expect((firstPlan['rows'] as List), hasLength(200));
      expect(firstPlan['count'], 206);
      expect(firstPlan['counts'], isA<Map>());
      expect(firstPlan['preview'], isA<int>());
      final copies = await engine.call({
        'cmd': 'folderPage',
        'preview': firstPlan['preview'],
        'offset': 0,
        'filter': 'Copy',
      });
      expect((copies['rows'] as List), hasLength(1));
      final keepBoth = await engine.call({
        'cmd': 'folderPage',
        'preview': firstPlan['preview'],
        'offset': 0,
        'filter': 'Keep both',
      });
      expect((keepBoth['rows'] as List), hasLength(1));
      final identical = await engine.call({
        'cmd': 'folderPage',
        'preview': firstPlan['preview'],
        'offset': 0,
        'filter': 'Skip identical',
      });
      expect((identical['rows'] as List), hasLength(200));

      // A newer preview invalidates the prior confirmation token.
      final newerPlan = await engine.call({
        'cmd': 'mergePlan',
        'left': source.path,
        'right': destination.path,
      });
      await expectLater(
        engine.call({
          'cmd': 'merge',
          'confirmed': true,
          'token': firstPlan['token'],
        }),
        throwsA(isA<Exception>()),
      );

      final skipPlan = await engine.call({
        'cmd': 'mergePlan',
        'left': source.path,
        'right': destination.path,
        'skipConflicts': true,
      });
      expect(skipPlan['preview'], isNot(newerPlan['preview']));
      await expectLater(
        engine.call({"cmd": "folderPage", "preview": newerPlan["preview"]}),
        throwsA(isA<Exception>()),
      );
      final skipped = await engine.call({
        'cmd': 'folderPage',
        'preview': skipPlan['preview'],
        'offset': 0,
        'filter': 'Skip conflict',
      });
      expect((skipped['rows'] as List), hasLength(1));
      final result = await engine.call({
        'cmd': 'merge',
        'confirmed': true,
        'token': skipPlan['token'],
      });
      expect(result['completed'], 1);
      expect(
        await File('${destination.path}/new.txt').readAsString(),
        'source only',
      );
      expect(
        await File('${destination.path}/collision.txt').readAsString(),
        'destination version',
      );
      expect(
        await File('${destination.path}/collision (2).txt').exists(),
        isFalse,
      );
    },
  );
}
