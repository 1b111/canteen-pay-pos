// Dashboard admins may sign in on the till as field agents; nobody else new.
import 'package:flutter_test/flutter_test.dart';
import 'package:vault_pos/core/admin_agent.dart';

void main() {
  final admins = {
    'uidSuper': {
      'name': 'Owner',
      'role': 'super',
      'status': 'active',
      'phone': '+256700111222',
    },
    'uidSub': {
      'name': 'Grace Sub',
      'role': 'sub',
      'status': 'active',
      'phone': '0772 123 456',
    },
    'uidOff': {
      'name': 'Gone',
      'role': 'sub',
      'status': 'disabled',
      'phone': '0701000999',
    },
    'uidOther': {'name': 'Viewer', 'role': 'viewer', 'phone': '0701000888'},
    'uidNoPhone': {'name': 'No Phone', 'role': 'sub', 'status': 'active'},
  };

  test('a sub admin signs in as a field agent, phone typed any way', () {
    final a = adminAsAgent(admins, '+256772123456');
    expect(a?.id, 'ADMIN-uidSub');
    expect(a?.name, 'Grace Sub');
  });

  test('the Super Admin can too', () {
    expect(adminAsAgent(admins, '+256700111222')?.name, 'Owner');
  });

  test('switched-off admins, other roles and unknown phones cannot', () {
    expect(adminAsAgent(admins, '+256701000999'), isNull);
    expect(adminAsAgent(admins, '+256701000888'), isNull);
    expect(adminAsAgent(admins, '+256709999999'), isNull);
    expect(adminAsAgent(null, '+256772123456'), isNull);
    expect(adminAsAgent('oops', '+256772123456'), isNull);
  });
}
