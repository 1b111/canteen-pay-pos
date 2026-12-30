import 'package:flutter_test/flutter_test.dart';
import 'package:vault_pos/core/models.dart';
import 'package:vault_pos/services/demo.dart';
import 'package:vault_pos/state/app_state.dart';

void main() {
  test('logout finishes and clears the session', () async {
    final app = AppState(buildDemoServices());
    await app.boot();
    await app.login(Role.vendor, '0772000111');
    expect(app.session, isNotNull);
    await Future<void>.delayed(const Duration(milliseconds: 900));
    expect(app.store.ready, isTrue);
    var step = 'start';
    final done = app.logout().then((_) => step = 'done');
    await done.timeout(
      const Duration(seconds: 5),
      onTimeout: () => step = 'HUNG',
    );
    expect(step, 'done');
    expect(app.session, isNull);
  });
}
