import 'format.dart';

/// Dashboard admins may also work as field agents on the till: an active
/// Super Admin or Sub Admin (`Admins/{uid}` with role `super` or `sub`) whose
/// phone is this one. It never works the other way: a field agent gets no
/// dashboard access.
///
/// [admins] is the `Admins` node as read from the database; [phone] is
/// already in +256 form. Returns the session's ID and name, or null.
({String id, String name})? adminAsAgent(Object? admins, String phone) {
  if (admins is! Map) return null;
  for (final e in admins.entries) {
    final a = e.value;
    if (a is! Map) continue;
    final role = '${a['role'] ?? ''}';
    if (role != 'sub' && role != 'super') continue;
    if ('${a['status'] ?? 'active'}' == 'disabled') continue;
    final saved = '${a['phone'] ?? ''}'.trim();
    if (saved.isEmpty || normalizeUg(saved) != phone) continue;
    final name = '${a['name'] ?? ''}'.trim();
    return (id: 'ADMIN-${e.key}', name: name.isEmpty ? 'Admin' : name);
  }
  return null;
}
