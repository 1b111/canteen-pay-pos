import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

Future<File> _file(String name) async {
  final dir = await getApplicationSupportDirectory();
  return File('${dir.path}/$name');
}

Future<String?> readLocalText(String name) async {
  try {
    final f = await _file(name);
    if (!await f.exists()) return null;
    return await f.readAsString();
  } catch (_) {
    return null;
  }
}

/// Writes to a side file first and then swaps it in, so a power cut in the
/// middle of a write cannot leave half a file behind.
Future<void> writeLocalText(String name, String content) async {
  final f = await _file(name);
  final tmp = File('${f.path}.tmp');
  await tmp.writeAsString(content, flush: true);
  await tmp.rename(f.path);
}

Future<void> deleteLocal(String name) async {
  try {
    final f = await _file(name);
    if (await f.exists()) await f.delete();
  } catch (_) {}
}

/// Downloads [url] into the app's cache folder under `updates/` and returns
/// the full path. Reports progress from 0 to 1 when the size is known.
Future<String> downloadToCache(
  String url,
  String name,
  void Function(double progress) onProgress,
) async {
  final cache = await getTemporaryDirectory();
  final dir = Directory('${cache.path}/updates');
  if (await dir.exists()) {
    // Old downloads are no use once a newer one is asked for.
    await for (final old in dir.list()) {
      try {
        await old.delete();
      } catch (_) {}
    }
  } else {
    await dir.create(recursive: true);
  }

  final target = File('${dir.path}/$name');
  final client = http.Client();
  try {
    final response = await client
        .send(http.Request('GET', Uri.parse(url)))
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      throw HttpException('The download link answered ${response.statusCode}');
    }
    final total = response.contentLength ?? 0;
    var received = 0;
    final sink = target.openWrite();
    try {
      await for (final chunk in response.stream) {
        sink.add(chunk);
        received += chunk.length;
        if (total > 0) onProgress(received / total);
      }
    } finally {
      await sink.close();
    }
    if (received < 1024 * 100) {
      throw const HttpException(
        'The downloaded file is too small to be the app',
      );
    }
    return target.path;
  } finally {
    client.close();
  }
}
