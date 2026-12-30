// PC preview only. On the till, the student's screen is put on the second
// physical display by Android. A PC has no such thing, so in the preview the
// student's screen opens as its own browser window, which can be dragged to a
// second monitor, and the two windows talk through the browser.
export 'preview_link_stub.dart'
    if (dart.library.js_interop) 'preview_link_web.dart';
