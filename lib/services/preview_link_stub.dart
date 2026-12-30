/// True when this browser window was opened as the student's screen.
bool get isStudentWindow => false;

/// Opens the student's screen in its own browser window.
void openStudentWindow() {}

/// (Till window) Sends what the student should see to the student window.
void sendToStudentWindow(Map<String, Object?> view) {}

/// (Till window) Runs [onOpened] each time a student window starts up.
void onStudentWindowOpened(void Function() onOpened) {}

/// (Student window) Runs [onView] each time the till sends something to show.
void listenInStudentWindow(void Function(Map<String, dynamic> view) onView) {}
