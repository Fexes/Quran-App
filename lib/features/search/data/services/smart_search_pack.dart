import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../../../../core/content/quran_content_distribution.dart';
import '../../../../core/network/resumable_file_downloader.dart';

enum SmartSearchPackStatus {
  checking,
  available,
  downloading,
  installing,
  installed,
  removing,
  failed,
  unsupported,
}

/// Owns the optional, data-only release that matches the shipped keyword index.
class SmartSearchPack extends ChangeNotifier {
  SmartSearchPack({
    ResumableFileDownloader? downloader,
    Future<Directory> Function()? storage,
    AssetBundle? assets,
  }) : _downloader =
           downloader ??
           ResumableFileDownloader(directoryProvider: getTemporaryDirectory),
       _storage = storage ?? getApplicationSupportDirectory,
       _assets = assets ?? rootBundle;

  static const downloadBytes = 126675123;
  static const installedBytes = 177616409;
  static const _archiveSha256 =
      '823cda65d7dce5c6f3f36d755e1c92244c23eb38e7e5998f61cb792dfdb5c52e';
  static const _manifestSha256 =
      'dd8da90c86d0479c8f3d3aa41905c0a55096013dfb01166bf9136a79caa2eb78';
  static const _keywordSha256 =
      'bb04986cd8aba8b53226ac02d5a5619e0f2e4e0ae0c6d1b533a258b9aa254b0e';
  static final _downloadUri = Uri.parse(
    '${QuranContentDistribution.releaseBase}/v2/'
    'quran-smart-search-v2.zip',
  );
  static const _releaseFolder = 'v2-823cda65d7dc';
  static const _legacyFolder = 'v1-56914a10d944';
  static const _legacyManifestSha256 =
      'a512e44199dd853c4ace82ff922087a1039576379c618458a5f3bc160d17b264';
  static const _legacyInstalledBytes = 297092624;
  static const _fileNames = {
    'vectors.sqlite',
    'model.int8.onnx',
    'tokenizer.json',
    'tokenizer_parity.json',
    'NOTICE.txt',
  };

  static bool get supportsDevice =>
      Platform.isIOS ||
      (Platform.isAndroid &&
          {Abi.androidArm, Abi.androidArm64}.contains(Abi.current()));

  final ResumableFileDownloader _downloader;
  final Future<Directory> Function() _storage;
  final AssetBundle _assets;
  final _runtimeReleaseCallbacks = <Future<void> Function()>{};
  Future<void>? _check;
  String? _installedPath;
  String _installedManifestSha256 = _manifestSha256;
  int _installedSizeBytes = installedBytes;
  String? _error;
  var _status = SmartSearchPackStatus.checking;
  var _progress = 0.0;

  SmartSearchPackStatus get status => _status;
  String? get installedPath => _installedPath;
  int get installedSizeBytes => _installedSizeBytes;
  String? get error => _error;
  double get progress => _progress;

  Future<void> load() => _check ??= _load();

  void addRuntimeReleaseCallback(Future<void> Function() callback) {
    _runtimeReleaseCallbacks.add(callback);
  }

  void removeRuntimeReleaseCallback(Future<void> Function() callback) {
    _runtimeReleaseCallbacks.remove(callback);
  }

  Future<Directory> _root() async {
    if (Platform.isAndroid) {
      final path = await const MethodChannel(
        'quran/offline_search_assets',
      ).invokeMethod<String>('smartSearchDirectory');
      if (path == null) {
        throw const FileSystemException('Storage is unavailable');
      }
      return Directory(path);
    }
    return Directory('${(await _storage()).path}/smart_search');
  }

  Future<void> _load() async {
    try {
      final keyword =
          jsonDecode(
                await _assets.loadString('assets/keyword_search/manifest.json'),
              )
              as Map<String, dynamic>;
      if (keyword['artifacts']?['search.sqlite']?['sha256'] != _keywordSha256) {
        _setStatus(SmartSearchPackStatus.unsupported);
        return;
      }
      final root = await _root();
      for (final (folder, hash, bytes) in const [
        (_releaseFolder, _manifestSha256, installedBytes),
        (_legacyFolder, _legacyManifestSha256, _legacyInstalledBytes),
      ]) {
        final directory = Directory('${root.path}/$folder');
        if (!await directory.exists()) continue;
        try {
          _verifyInstalled(directory.path, manifestSha256: hash);
          _installedPath = directory.path;
          _installedManifestSha256 = hash;
          _installedSizeBytes = bytes;
          break;
        } on Exception {
          // An interrupted or damaged installation can be downloaded again.
        }
      }
      _setStatus(
        _installedPath == null
            ? SmartSearchPackStatus.available
            : SmartSearchPackStatus.installed,
      );
    } on Exception {
      _check = null;
      _error = 'Could not check Smart Search storage. Please try again.';
      _setStatus(SmartSearchPackStatus.failed);
    }
  }

  Future<void> install() async {
    await load();
    if (_status != SmartSearchPackStatus.available &&
        _status != SmartSearchPackStatus.failed) {
      return;
    }
    _progress = 0;
    _error = null;
    _setStatus(SmartSearchPackStatus.downloading);
    try {
      final root = await _root();
      await root.create(recursive: true);
      if (Platform.isIOS) {
        await const MethodChannel(
          'quran/audio_storage',
        ).invokeMethod<void>('excludeFromBackup', {'path': root.path});
      }
      final staging = Directory('${root.path}/v2.installing');
      if (await staging.exists()) await staging.delete(recursive: true);
      final download = await _downloader.download(
        _downloadUri,
        timeout: const Duration(seconds: 45),
        onProgress: (value) {
          _progress = value;
          notifyListeners();
        },
      );
      _setStatus(SmartSearchPackStatus.installing);
      try {
        await _extractInIsolate(download.file.path, staging.path);
        final active = Directory('${root.path}/$_releaseFolder');
        if (await active.exists()) await active.delete(recursive: true);
        await staging.rename(active.path);
        _installedPath = active.path;
        _installedManifestSha256 = _manifestSha256;
        _installedSizeBytes = installedBytes;
        await _discardDownload();
        _setStatus(SmartSearchPackStatus.installed);
      } on FormatException {
        await _discardDownload();
        rethrow;
      } finally {
        if (await staging.exists()) await staging.delete(recursive: true);
      }
    } catch (error) {
      _error = switch (error) {
        FileSystemException(osError: OSError(errorCode: 28)) =>
          'Free up about 305 MB of storage, then try again.',
        FormatException() => 'Could not verify the download. Please try again.',
        _ => 'Could not finish downloading Smart Search. Please try again.',
      };
      _setStatus(SmartSearchPackStatus.failed);
    }
  }

  Future<void> remove() async {
    await load();
    final path = _installedPath;
    if (path == null || _status != SmartSearchPackStatus.installed) return;

    // Switch new queries to the keyword index before draining the search worker.
    _installedPath = null;
    _setStatus(SmartSearchPackStatus.removing);
    try {
      for (final release in _runtimeReleaseCallbacks.toList()) {
        await release();
      }
      // The pack directory and its staging files have their own storage root.
      final root = Directory(path).parent;
      if (await root.exists()) await root.delete(recursive: true);
      await _discardDownload();
    } catch (_) {
      try {
        _verifyInstalled(path, manifestSha256: _installedManifestSha256);
        _installedPath = path;
      } on Exception {
        // An incomplete pack cannot be used. Installation can replace it.
      }
      rethrow;
    } finally {
      _progress = 0;
      _error = null;
      _setStatus(
        _installedPath == null
            ? SmartSearchPackStatus.available
            : SmartSearchPackStatus.installed,
      );
    }
  }

  Future<void> _discardDownload() async {
    try {
      await _downloader.discard(_downloadUri);
    } on Exception {
      // A leftover ZIP can be reclaimed by temporary storage cleanup.
    }
  }

  void _setStatus(SmartSearchPackStatus status) {
    _status = status;
    notifyListeners();
  }

  static Future<void> _extractInIsolate(String zipPath, String outputPath) =>
      Isolate.run(() => _extractRelease(zipPath, outputPath));

  static Future<void> _extractRelease(String zipPath, String outputPath) async {
    await _verifyArchive(File(zipPath));
    final stream = InputFileStream(zipPath);
    try {
      final archive = ZipDecoder().decodeStream(stream);
      if (archive.length != _fileNames.length + 1) {
        throw const FormatException('Unexpected Smart Search archive entries.');
      }
      Directory(outputPath).createSync(recursive: true);
      for (final entry in archive) {
        if (!entry.isFile ||
            entry.isSymbolicLink ||
            (entry.name != 'manifest.json' &&
                !_fileNames.contains(entry.name))) {
          throw const FormatException('Invalid Smart Search archive entry.');
        }
        final output = OutputFileStream('$outputPath/${entry.name}');
        try {
          entry.writeContent(output);
        } finally {
          output.closeSync();
        }
      }
    } finally {
      await stream.close();
    }
    final artifacts = _verifyInstalled(outputPath);
    for (final name in _fileNames) {
      if (await _hash(File('$outputPath/$name')) != artifacts[name]['sha256']) {
        throw const FormatException('Corrupt Smart Search file.');
      }
    }
  }

  static Map<String, dynamic> _verifyInstalled(
    String path, {
    String manifestSha256 = _manifestSha256,
  }) {
    final manifestBytes = File('$path/manifest.json').readAsBytesSync();
    if (sha256.convert(manifestBytes).toString() != manifestSha256) {
      throw const FormatException('Incompatible Smart Search manifest.');
    }
    final manifest = jsonDecode(utf8.decode(manifestBytes)) as Map;
    final artifacts = manifest['artifacts'] as Map<String, dynamic>;
    for (final name in _fileNames) {
      if (File('$path/$name').lengthSync() != artifacts[name]['bytes']) {
        throw const FormatException('Incomplete Smart Search installation.');
      }
    }
    return artifacts;
  }

  static Future<String> _hash(File file) async =>
      (await sha256.bind(file.openRead()).first).toString();

  static Future<void> _verifyArchive(File file) async {
    if (await file.length() != downloadBytes ||
        await _hash(file) != _archiveSha256) {
      throw const FormatException('Unexpected Smart Search ZIP.');
    }
  }
}
