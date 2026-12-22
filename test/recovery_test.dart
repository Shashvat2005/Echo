import 'package:echo/engine.dart';
import 'package:echo/main.dart' show History;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _HistoryFixture extends Engine {
  _HistoryFixture() : super('synthetic');
  final recovery = <Data>[];
  @override
  Future<Data> call(Data q) async {
    switch (q['cmd']) {
      case 'library':
        return {'scans': []};
      case 'history':
        return {
          'rows': [
            for (final id in [1, 2])
              {
                'id': id,
                'path': '/generated/source-$id',
                'other': '/generated/keeper',
                'kind': 'Recycle',
                'created': 1765463600,
                'state': 'Complete',
                'canRestore': id == 2,
              },
          ],
        };
      case 'restoreCopy':
        recovery.add(q);
        return {'completed': true};
      default:
        throw StateError('No other actions permitted');
    }
  }
}

void main() {
  testWidgets(
    'Restoring verified bytes requires the reviewed history entry and confirmation',
    (t) async {
      final engine = _HistoryFixture();
      final notices = <String>[];
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: History(
              engine: engine,
              load: (_) {},
              open: (_) {},
              notify: notices.add,
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      Future<void> press(String s) async {
        await t.tap(find.text(s));
        await t.pumpAndSettle();
      }

      await press('File operations');
      await press('Restore copy…');
      await press('Cancel');
      expect(engine.recovery, isEmpty);
      await press('Restore copy…');
      await press('Restore copy');
      expect(engine.recovery.single, {
        'cmd': 'restoreCopy',
        'id': 2,
        'path': '/generated/source-2',
        'other': '/generated/keeper',
        'confirmed': true,
      });
      expect(notices.single, 'Verified copy restored.');
    },
  );
}
