// Files on the device. On the till this is real storage; in the PC preview
// (a web page) there is none, so everything quietly does nothing.
export 'local_files_stub.dart' if (dart.library.io) 'local_files_io.dart';
