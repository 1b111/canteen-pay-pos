Future<String?> readLocalText(String name) async => null;

Future<void> writeLocalText(String name, String content) async {}

Future<void> deleteLocal(String name) async {}

Future<String> downloadToCache(
  String url,
  String name,
  void Function(double progress) onProgress,
) async {
  throw UnsupportedError('Downloads are not available in the preview');
}
