import 'dart:convert';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

// One line of communication shared by every window of the preview.
final web.BroadcastChannel _channel = web.BroadcastChannel(
  'vaultpos-student-screen',
);

/// True when this browser window was opened as the student's screen.
bool get isStudentWindow => Uri.base.queryParameters['screen'] == 'student';

/// Opens the student's screen in its own browser window.
void openStudentWindow() {
  final url = Uri.base.replace(queryParameters: {'screen': 'student'});
  web.window.open(
    url.toString(),
    'vaultpos-student-screen',
    'popup=yes,width=960,height=540',
  );
}

void _post(Map<String, Object?> message) {
  _channel.postMessage(jsonEncode(message).toJS);
}

Map<String, dynamic>? _read(web.MessageEvent event) {
  try {
    final data = event.data;
    if (data == null || !data.isA<JSString>()) return null;
    final decoded = jsonDecode((data as JSString).toDart);
    return decoded is Map<String, dynamic> ? decoded : null;
  } catch (_) {
    return null;
  }
}

/// (Till window) Sends what the student should see to the student window.
void sendToStudentWindow(Map<String, Object?> view) {
  _post({'type': 'view', 'view': view});
}

/// (Till window) Runs [onOpened] each time a student window starts up, so it
/// can be told straight away what to show.
void onStudentWindowOpened(void Function() onOpened) {
  _channel.onmessage = (web.MessageEvent event) {
    if (_read(event)?['type'] == 'hello') onOpened();
  }.toJS;
}

/// (Student window) Runs [onView] each time the till sends something to show.
void listenInStudentWindow(void Function(Map<String, dynamic> view) onView) {
  _channel.onmessage = (web.MessageEvent event) {
    final message = _read(event);
    final view = message?['view'];
    if (message?['type'] == 'view' && view is Map<String, dynamic>) {
      onView(view);
    }
  }.toJS;
  _post({'type': 'hello'});
}
