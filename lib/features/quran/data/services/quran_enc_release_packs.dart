import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../../../core/content/quran_content_distribution.dart';
import '../../../../core/network/resumable_file_downloader.dart';

class QuranEncReleasePacks {
  QuranEncReleasePacks._();

  static final instance = QuranEncReleasePacks._();
  static final _catalogUri = Uri.parse(QuranContentDistribution.catalogUrl);
  static final _digestPattern = RegExp(r'^[a-f0-9]{64}$');
  static final _versionPattern = RegExp(r'^\d+(\.\d+)+$');
  static const _catalogLifetime = Duration(hours: 1);

  final _downloads = ResumableFileDownloader.instance;
  final _databases = <String, Future<File>>{};
  Future<Map<String, Map<String, Object?>>>? _catalog;
  DateTime? _catalogExpiresAt;

  Future<List<Map<String, Object?>>> chapter(String key, int chapter) async {
    final packs = await _loadCatalog();
    final pack = packs[key];
    final version = pack?['version'];
    final sha256 = pack?['sha256'];
    final bytes = pack?['bytes'];
    final url = pack?['url'];
    if (version is! String ||
        !_versionPattern.hasMatch(version) ||
        sha256 is! String ||
        !_digestPattern.hasMatch(sha256) ||
        bytes is! int ||
        bytes < 1 ||
        bytes > 20 * 1024 * 1024 ||
        url is! String ||
        !url.startsWith('${QuranContentDistribution.releaseBase}/') ||
        Uri.tryParse(url)?.pathSegments.last != '$key-$version.zip') {
      throw FormatException('Invalid QuranEnc release entry for $key.');
    }
    final file = await _databases.putIfAbsent(sha256, () async {
      try {
        return await _openPack(
          key: key,
          sha256: sha256,
          bytes: bytes,
          uri: Uri.parse(url),
        );
      } catch (_) {
        _databases.remove(sha256);
        rethrow;
      }
    });
    final path = file.path;
    return Isolate.run(() {
      final database = sqlite3.open(path, mode: OpenMode.readOnly);
      try {
        return [
          for (final row in database.select(
            'SELECT sura, aya, translation, footnotes '
            'FROM translations WHERE sura = ? ORDER BY aya',
            [chapter],
          ))
            Map<String, Object?>.from(row),
        ];
      } finally {
        database.close();
      }
    });
  }

  Future<Map<String, Map<String, Object?>>> _loadCatalog() {
    final now = DateTime.now();
    if (_catalog == null || !now.isBefore(_catalogExpiresAt!)) {
      _catalogExpiresAt = now.add(_catalogLifetime);
      _catalog = _fetchCatalog();
    }
    return _catalog!;
  }

  Future<Map<String, Map<String, Object?>>> _fetchCatalog() async {
    final root = await getApplicationSupportDirectory();
    final saved = File('${root.path}/quran-content-catalog.json');
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client.getUrl(_catalogUri);
      final response = await request.close().timeout(
        const Duration(seconds: 8),
      );
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException('Content catalog unavailable.', uri: _catalogUri);
      }
      final body = await utf8.decodeStream(
        response.timeout(const Duration(seconds: 8)),
      );
      final catalog = _parseCatalog(body);
      await root.create(recursive: true);
      final staging = File('${saved.path}.part');
      await staging.writeAsString(body, flush: true);
      await staging.rename(saved.path);
      return catalog;
    } catch (_) {
      _catalogExpiresAt = DateTime.now().add(const Duration(minutes: 1));
      return _parseCatalog(await saved.readAsString());
    } finally {
      client.close(force: true);
    }
  }

  static Map<String, Map<String, Object?>> _parseCatalog(String body) {
    final json = jsonDecode(body);
    if (json is! Map || json['schemaVersion'] != 1 || json['packs'] is! List) {
      throw const FormatException('Invalid Quran Content catalog.');
    }
    return {
      for (final pack in json['packs'] as List)
        if (pack is Map && pack['id'] is String)
          pack['id'] as String: Map<String, Object?>.from(pack),
    };
  }

  Future<File> _openPack({
    required String key,
    required String sha256,
    required int bytes,
    required Uri uri,
  }) async {
    final root = await getApplicationSupportDirectory();
    final directory = Directory('${root.path}/quran-content');
    await directory.create(recursive: true);
    final database = File('${directory.path}/$sha256.sqlite');
    if (await database.exists()) return database;

    final download = await _downloads.download(uri);
    final file = download.file;
    if (await file.length() != bytes || (await sha256Digest(file)) != sha256) {
      await _downloads.discard(uri);
      throw const FormatException('QuranEnc download checksum did not match.');
    }
    final zipPath = file.path;
    final databasePath = database.path;
    await Isolate.run(() => _extract(zipPath, databasePath, '$key.sqlite'));
    await _downloads.discard(uri);
    return database;
  }

  static Future<String> sha256Digest(File file) async =>
      (await sha256.bind(file.openRead()).first).toString();

  static void _extract(String zipPath, String destination, String filename) {
    final input = InputFileStream(zipPath);
    final staging = File('$destination.part');
    try {
      final archive = ZipDecoder().decodeStream(input);
      if (archive.length != 1) {
        throw const FormatException('Unexpected QuranEnc archive entries.');
      }
      final entry = archive.first;
      if (!entry.isFile || entry.isSymbolicLink || entry.name != filename) {
        throw const FormatException('Invalid QuranEnc archive entry.');
      }
      final output = OutputFileStream(staging.path);
      try {
        entry.writeContent(output);
      } finally {
        output.closeSync();
      }
      staging.renameSync(destination);
    } finally {
      input.closeSync();
      if (staging.existsSync()) staging.deleteSync();
    }
  }
}
