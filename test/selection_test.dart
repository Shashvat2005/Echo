import 'package:echo/selection.dart';
import 'package:echo/engine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  final protected = p.join('root', 'Original');
  final a = <String, dynamic>{
    'path': p.join(protected, 'file.png'),
    'links': 1,
    'modified': 9,
  };
  final b = <String, dynamic>{
    'path': p.join('root', 'Other', 'file copy.png'),
    'links': 1,
    'modified': 3,
  };
  final members = <Data>[b, a];
  test(
    'rule and fallback distinguish copy names and prefer protected survivors',
    () {
      expect(const Selection('Oldest').keep(members, []), b);
      expect(const Selection('Oldest').keep(members, [protected]), a);
      expect(const Selection('Original name').keep(members, []), a);
      expect(
        const Selection(
          'Preferred extension',
          preference: 'png',
          tie: 'Newest',
        ).keep(members, []),
        a,
      );
    },
  );
  test('inside and outside selection round trip without widening scope', () {
    for (final scope in ['Inside folder', 'Outside folder']) {
      final choice = Selection.fromJson(
        Selection('Oldest', scope: scope, folder: protected).toJson(),
      );
      expect(choice.eligible(a, []), scope == 'Inside folder');
      expect(choice.eligible(b, []), scope == 'Outside folder');
      expect(choice.eligible({...b, 'links': 2}, []), false);
      expect(choice.eligible(choice.keep(members, []), []), false);
    }
  });
}
