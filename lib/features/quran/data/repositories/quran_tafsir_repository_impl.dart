import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../../../core/content/content_cache_policy.dart';
import '../../domain/entities/quran_tafsir.dart';
import '../../domain/repositories/quran_tafsir_repository.dart';
import '../services/quran_enc_release_packs.dart';
import '../stores/quran_tafsir_store.dart';

typedef QuranTafsirResourcesFetcher = Future<Map<String, Object?>> Function();

typedef QuranVerseTafsirFetcher =
    Future<Map<String, Object?>> Function({
      required int resourceId,
      required String verseKey,
    });

typedef QuranSurahTafsirFetcher =
    Future<Map<String, Object?>> Function({
      required int resourceId,
      required int surahNumber,
      required int page,
    });

class QuranTafsirRepositoryImpl
    implements QuranTafsirRepository, QuranTafsirEditionRepository {
  QuranTafsirRepositoryImpl({
    required QuranTafsirStore store,
    QuranTafsirResourcesFetcher? resourcesFetcher,
    QuranVerseTafsirFetcher? verseTafsirFetcher,
    QuranSurahTafsirFetcher? surahTafsirFetcher,
  }) : _store = store,
       _resourcesFetcher = resourcesFetcher ?? _fetchResourcesJson,
       _includeReleaseEdition =
           resourcesFetcher == null &&
           verseTafsirFetcher == null &&
           surahTafsirFetcher == null,
       _verseTafsirFetcher = verseTafsirFetcher ?? _fetchVerseTafsirJson,
       _surahTafsirFetcher = surahTafsirFetcher ?? _fetchSurahTafsirJson;

  final QuranTafsirStore _store;
  final QuranTafsirResourcesFetcher _resourcesFetcher;
  final bool _includeReleaseEdition;
  final QuranVerseTafsirFetcher _verseTafsirFetcher;
  final QuranSurahTafsirFetcher _surahTafsirFetcher;

  static const _releaseEdition = QuranTafsirResource(
    id: 1002001,
    languageName: 'arabic',
    name: 'Al-Muyassar (QuranEnc)',
    authorName: 'King Fahd Quran Printing Complex',
    slug: 'quranenc-arabic-moyassar',
  );

  static const contentCachePolicy = ContentCachePolicy.quranFoundation;

  @override
  Future<List<QuranTafsirResource>> tafsirResources() => _resources();

  @override
  Future<QuranTafsirResource?> defaultResourceForLanguage(
    String? languageName,
  ) async {
    final preferredTokens = quranTafsirLanguageTokens(
      languageName?.trim().isNotEmpty == true ? languageName! : 'english',
    );
    if (preferredTokens.isEmpty) {
      return null;
    }
    final resources = await _resources();
    for (final resource in resources) {
      final resourceTokens = quranTafsirLanguageTokens(resource.languageName);
      if (resourceTokens.intersection(preferredTokens).isNotEmpty) {
        return resource;
      }
    }
    return null;
  }

  @override
  Future<QuranTafsirResource?> resourceForId(int resourceId) async {
    final resources = await _resources();
    for (final resource in resources) {
      if (resource.id == resourceId) {
        return resource;
      }
    }
    return null;
  }

  @override
  Future<QuranTafsirResult?> tafsirForVerse({
    required String verseKey,
    required String? languageName,
  }) async {
    final resource = await defaultResourceForLanguage(languageName);
    if (resource == null) {
      return null;
    }
    return _tafsirForVerse(resource: resource, verseKey: verseKey);
  }

  @override
  Future<QuranTafsirResult?> tafsirForVerseByResource({
    required String verseKey,
    required int resourceId,
  }) async {
    final resource = await resourceForId(resourceId);
    if (resource == null) {
      return null;
    }
    return _tafsirForVerse(resource: resource, verseKey: verseKey);
  }

  Future<QuranTafsirResult?> _tafsirForVerse({
    required QuranTafsirResource resource,
    required String verseKey,
  }) async {
    final cached = _store.tafsirForVerse(
      resourceId: resource.id,
      verseKey: verseKey,
      cachePolicy: contentCachePolicy,
    );
    if (cached != null) {
      return QuranTafsirResult(
        resource: resource,
        verseKey: verseKey,
        text: cached,
      );
    }
    if (_store.isVerseTafsirUnavailable(
      resourceId: resource.id,
      verseKey: verseKey,
      cachePolicy: contentCachePolicy,
    )) {
      return null;
    }

    final json = await _verseTafsirFetcher(
      resourceId: resource.id,
      verseKey: verseKey,
    );
    final tafsir = parseVerseTafsir(json);
    final grouped = parseVerseTafsirs(json);
    if (_isUnavailableVerseResponse(json, resource.id, verseKey)) {
      await _store.saveUnavailableVerseTafsir(
        resourceId: resource.id,
        verseKey: verseKey,
      );
      return null;
    }
    if (tafsir == null || tafsir.text.isEmpty) return null;
    if (grouped.isNotEmpty && !grouped.containsKey(verseKey)) return null;
    await _store.saveVerseTafsirs(
      resourceId: resource.id,
      tafsirs: {...grouped, verseKey: tafsir.text},
    );
    return QuranTafsirResult(
      // Verse responses omit language_name; retain the complete catalog metadata.
      resource: resource,
      verseKey: verseKey,
      text: tafsir.text,
    );
  }

  @override
  Future<bool> hasDownloadedSurahTafsir({
    required int surahNumber,
    required String? languageName,
  }) async {
    final resource = await defaultResourceForLanguage(languageName);
    if (resource == null) {
      return false;
    }
    final verseCount = _surahAyahCounts[surahNumber];
    if (verseCount == null) {
      return false;
    }
    return _store.hasSurahTafsir(
      resourceId: resource.id,
      surahNumber: surahNumber,
      verseCount: verseCount,
      cachePolicy: contentCachePolicy,
    );
  }

  @override
  Stream<QuranTafsirDownloadProgress> downloadSurahTafsir({
    required int surahNumber,
    required String? languageName,
  }) async* {
    final resource = await defaultResourceForLanguage(languageName);
    final expectedVerseCount = _surahAyahCounts[surahNumber] ?? 0;
    if (resource == null || expectedVerseCount <= 0) {
      yield const QuranTafsirDownloadProgress(
        completedVerses: 0,
        totalVerses: 0,
        failed: true,
      );
      return;
    }

    if (_store.hasSurahTafsir(
      resourceId: resource.id,
      surahNumber: surahNumber,
      verseCount: expectedVerseCount,
      cachePolicy: contentCachePolicy,
    )) {
      yield QuranTafsirDownloadProgress(
        completedVerses: expectedVerseCount,
        totalVerses: expectedVerseCount,
        isComplete: true,
        unavailableVerses: _store
            .unavailableSurahVerseKeys(
              resourceId: resource.id,
              surahNumber: surahNumber,
              verseCount: expectedVerseCount,
              cachePolicy: contentCachePolicy,
            )
            .length,
      );
      return;
    }

    var page =
        _store.nextSurahDownloadPage(
          resourceId: resource.id,
          surahNumber: surahNumber,
          verseCount: expectedVerseCount,
          cachePolicy: contentCachePolicy,
        ) ??
        1;
    final cached = _store.cachedSurahTafsirs(
      resourceId: resource.id,
      surahNumber: surahNumber,
      verseCount: expectedVerseCount,
      cachePolicy: contentCachePolicy,
    );
    final unavailable = _store.unavailableSurahVerseKeys(
      resourceId: resource.id,
      surahNumber: surahNumber,
      verseCount: expectedVerseCount,
      cachePolicy: contentCachePolicy,
    );
    int completedVerses() => cached.length + unavailable.length;
    if (completedVerses() == expectedVerseCount) page = 0;
    String? errorMessage;
    yield QuranTafsirDownloadProgress(
      completedVerses: completedVerses(),
      totalVerses: expectedVerseCount,
      unavailableVerses: unavailable.length,
    );

    while (page > 0) {
      try {
        final json = await _surahTafsirFetcher(
          resourceId: resource.id,
          surahNumber: surahNumber,
          page: page,
        );
        if (json['tafsirs'] is! List) {
          throw const FormatException('Missing Tafsir chapter response');
        }
        final parsed = await compute(parseSurahTafsirs, json);
        parsed.removeWhere(
          (key, _) => !_isSurahVerseKey(key, surahNumber, expectedVerseCount),
        );
        if (parsed.isNotEmpty) {
          await _store.saveVerseTafsirs(
            resourceId: resource.id,
            tafsirs: parsed,
          );
          cached.addAll(parsed);
          unavailable.removeAll(parsed.keys);
        }
        final nextPage = _paginationNextPage(json);
        page = nextPage != null && nextPage > page ? nextPage : 0;
        await _store.saveSurahDownloadPage(
          resourceId: resource.id,
          surahNumber: surahNumber,
          verseCount: expectedVerseCount,
          nextPage: page,
        );
        yield QuranTafsirDownloadProgress(
          completedVerses: completedVerses(),
          totalVerses: expectedVerseCount,
          unavailableVerses: unavailable.length,
        );
      } catch (error) {
        errorMessage = _downloadErrorMessage(error);
        page = 0;
      }
    }

    // Chapter lists omit repeated group passages; the ayah endpoint identifies
    // exactly which verses share the commentary, without guessing a range.
    if (errorMessage == null) {
      for (var ayah = 1; ayah <= expectedVerseCount; ayah++) {
        final verseKey = '$surahNumber:$ayah';
        if (cached.containsKey(verseKey) || unavailable.contains(verseKey)) {
          continue;
        }
        try {
          final json = await _verseTafsirFetcher(
            resourceId: resource.id,
            verseKey: verseKey,
          );
          final parsed = await compute(parseVerseTafsirs, json);
          parsed.removeWhere(
            (key, _) => !_isSurahVerseKey(key, surahNumber, expectedVerseCount),
          );
          if (parsed.isEmpty) {
            final single = parseVerseTafsir(json);
            if (single != null &&
                single.text.isNotEmpty &&
                (single.verseKey.isEmpty || single.verseKey == verseKey)) {
              parsed[verseKey] = single.text;
            }
          }
          await _store.saveVerseTafsirs(
            resourceId: resource.id,
            tafsirs: parsed,
          );
          cached.addAll(parsed);
          unavailable.removeAll(parsed.keys);
          if (!cached.containsKey(verseKey)) {
            // Some editions return a valid neighbouring group that explicitly
            // excludes this ayah. Record the gap, never copy its commentary.
            if (!_isUnavailableVerseResponse(json, resource.id, verseKey)) {
              throw const FormatException('Missing Tafsir ayah response');
            }
            await _store.saveUnavailableVerseTafsir(
              resourceId: resource.id,
              verseKey: verseKey,
            );
            unavailable.add(verseKey);
          }
          yield QuranTafsirDownloadProgress(
            completedVerses: completedVerses(),
            totalVerses: expectedVerseCount,
            unavailableVerses: unavailable.length,
          );
        } catch (error) {
          errorMessage = _downloadErrorMessage(error);
          break;
        }
      }
    }

    final complete =
        errorMessage == null && completedVerses() == expectedVerseCount;
    if (complete) {
      await _store.markSurahTafsirComplete(
        resource: resource,
        surahNumber: surahNumber,
        verseCount: expectedVerseCount,
      );
    }
    yield QuranTafsirDownloadProgress(
      completedVerses: completedVerses(),
      totalVerses: expectedVerseCount,
      isComplete: complete,
      failed: !complete,
      unavailableVerses: unavailable.length,
      errorMessage: errorMessage,
    );
  }

  Future<List<QuranTafsirResource>> _resources() async {
    final cached = _store.catalog(cachePolicy: contentCachePolicy);
    if (cached.isNotEmpty) {
      return _withReleaseEdition(cached);
    }
    await _store.purgeExpired(cachePolicy: contentCachePolicy);
    try {
      final json = await _resourcesFetcher();
      final resources = parseResources(json);
      if (resources.isNotEmpty) {
        await _store.saveCatalog(resources);
        return _withReleaseEdition(resources);
      }
    } catch (_) {
      // Use bundled fallback below.
    }
    return _withReleaseEdition(fallbackTafsirResources);
  }

  List<QuranTafsirResource> _withReleaseEdition(
    List<QuranTafsirResource> resources,
  ) => _includeReleaseEdition ? [...resources, _releaseEdition] : resources;

  static List<QuranTafsirResource> parseResources(Map<dynamic, dynamic> json) {
    final raw = json['tafsirs'];
    if (raw is! List) {
      return const [];
    }
    return [
      for (final item in raw)
        if (item is Map) QuranTafsirResource.fromJson(item),
    ].where((resource) {
      return resource.id > 0 && resource.languageName.trim().isNotEmpty;
    }).toList();
  }

  static QuranTafsirResult? parseVerseTafsir(Map<dynamic, dynamic> json) {
    final tafsir = json['tafsir'];
    if (tafsir is! Map) {
      return null;
    }
    final text = _cleanHtml(_string(tafsir['text']));
    if (text.isEmpty) {
      return null;
    }
    final resource = QuranTafsirResource(
      id: _int(tafsir['resource_id'] ?? tafsir['resourceId']),
      languageName: _string(tafsir['language_name'] ?? tafsir['languageName']),
      name: _string(tafsir['resource_name'] ?? tafsir['resourceName']),
      authorName: '',
      slug: _string(tafsir['slug']),
    );
    return QuranTafsirResult(
      resource: resource,
      verseKey: _firstVerseKey(tafsir),
      text: text,
    );
  }

  static Map<String, String> parseSurahTafsirs(Map<dynamic, dynamic> json) {
    final raw = json['tafsirs'];
    if (raw is! List) {
      return {};
    }
    final result = <String, String>{};
    for (final item in raw) {
      if (item is! Map) {
        continue;
      }
      final text = _cleanHtml(_string(item['text']));
      if (text.isNotEmpty) {
        for (final verseKey in _verseKeys(item)) {
          result[verseKey] = text;
        }
      }
    }
    return result;
  }

  static Map<String, String> parseVerseTafsirs(Map<dynamic, dynamic> json) {
    final raw = json['tafsir'];
    if (raw is! Map) return {};
    final text = _cleanHtml(_string(raw['text']));
    return {
      if (text.isNotEmpty)
        for (final key in _verseKeys(raw)) key: text,
    };
  }

  static Set<String> _verseKeys(Map<dynamic, dynamic> tafsir) {
    final keys = <String>{};
    final key = _string(tafsir['verse_key'] ?? tafsir['verseKey']);
    if (key.isNotEmpty) keys.add(key);
    final verses = tafsir['verses'];
    if (verses is Map) keys.addAll(verses.keys.map((key) => key.toString()));
    return keys;
  }

  static bool _isUnavailableVerseResponse(
    Map<dynamic, dynamic> json,
    int resourceId,
    String verseKey,
  ) {
    final raw = json['tafsir'];
    if (raw is! Map ||
        _int(raw['resource_id'] ?? raw['resourceId']) != resourceId ||
        !raw.containsKey('text') ||
        (raw['text'] != null && raw['text'] is! String)) {
      return false;
    }
    final keys = _verseKeys(raw);
    return keys.isNotEmpty &&
        (!keys.contains(verseKey) || _cleanHtml(_string(raw['text'])).isEmpty);
  }

  static String _downloadErrorMessage(Object error) {
    debugPrint('Tafsir download interrupted: $error');
    if (error is SocketException || error is TimeoutException) {
      return 'Could not reach the Tafsir source. Check your connection and resume.';
    }
    if (error is HttpException || error is FormatException) {
      return 'The Tafsir source could not provide this response. Resume to retry.';
    }
    return 'Tafsir could not be saved. Check available storage and resume.';
  }

  static bool _isSurahVerseKey(String key, int surah, int ayahCount) {
    final parts = key.split(':');
    final ayah = parts.length == 2 ? int.tryParse(parts[1]) : null;
    return parts.first == '$surah' &&
        ayah != null &&
        ayah >= 1 &&
        ayah <= ayahCount;
  }

  static Future<Map<String, Object?>> _fetchResourcesJson() async {
    final uri = Uri.https('api.quran.com', '/api/v4/resources/tafsirs');
    return _getJson(uri);
  }

  static Future<Map<String, Object?>> _fetchVerseTafsirJson({
    required int resourceId,
    required String verseKey,
  }) async {
    if (resourceId == _releaseEdition.id) {
      final chapter = int.parse(verseKey.split(':').first);
      final entries = await _releaseTafsirs(chapter);
      for (final entry in entries) {
        if (entry['verse_key'] == verseKey) return {'tafsir': entry};
      }
      return const {};
    }
    final uri = Uri.https(
      'api.quran.com',
      '/api/v4/tafsirs/$resourceId/by_ayah/$verseKey',
    );
    return _getJson(uri);
  }

  static Future<Map<String, Object?>> _fetchSurahTafsirJson({
    required int resourceId,
    required int surahNumber,
    required int page,
  }) async {
    if (resourceId == _releaseEdition.id) {
      return {'tafsirs': await _releaseTafsirs(surahNumber)};
    }
    final uri = Uri.https(
      'api.quran.com',
      '/api/v4/tafsirs/$resourceId/by_chapter/$surahNumber',
      {
        'page': '$page',
        'per_page': '50',
        'fields': 'verse_key,resource_name,language_name',
      },
    );
    return _getJson(uri);
  }

  static Future<List<Map<String, Object?>>> _releaseTafsirs(int chapter) async {
    final verses = await QuranEncReleasePacks.instance.chapter(
      'arabic_moyassar',
      chapter,
    );
    return [
      for (final verse in verses)
        {
          'verse_key': '${verse['sura']}:${verse['aya']}',
          'text': verse['translation'],
          'resource_id': _releaseEdition.id,
          'resource_name': _releaseEdition.name,
          'language_name': _releaseEdition.languageName,
          'slug': _releaseEdition.slug,
        },
    ];
  }

  static Future<Map<String, Object?>> _getJson(Uri uri) async {
    for (var attempt = 0; ; attempt++) {
      try {
        return await _getJsonOnce(uri);
      } on SocketException {
        if (attempt >= 2) rethrow;
      } on TimeoutException {
        if (attempt >= 2) rethrow;
      } on _RetryableTafsirHttpException {
        if (attempt >= 2) rethrow;
      }
      await Future<void>.delayed(Duration(seconds: attempt + 1));
    }
  }

  static Future<Map<String, Object?>> _getJsonOnce(Uri uri) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 30);
    try {
      final request = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 30));
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final response = await request.close().timeout(
        const Duration(seconds: 30),
      );
      final body = await utf8.decodeStream(
        response.timeout(const Duration(seconds: 45)),
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final status = response.statusCode;
        if (status == 408 || status == 429 || status >= 500) {
          throw _RetryableTafsirHttpException(status, uri);
        }
        throw HttpException('Tafsir source returned HTTP $status', uri: uri);
      }
      final decoded = jsonDecode(body);
      if (decoded is Map<String, Object?>) {
        return decoded;
      }
      throw const FormatException('Invalid Tafsir source response');
    } finally {
      client.close(force: true);
    }
  }

  static String _firstVerseKey(Map<dynamic, dynamic> tafsir) {
    final verses = tafsir['verses'];
    if (verses is Map && verses.keys.isNotEmpty) {
      return verses.keys.first.toString();
    }
    return '';
  }

  static int? _paginationNextPage(Map<dynamic, dynamic> json) {
    final pagination = json['pagination'];
    if (pagination is! Map) {
      return null;
    }
    return _nullableInt(pagination['next_page'] ?? pagination['nextPage']);
  }

  static String _cleanHtml(String value) {
    final withBreaks = value
        .replaceAll(RegExp(r'<\s*br\s*/?\s*>', caseSensitive: false), '\n')
        .replaceAll(
          RegExp(r'</\s*(p|div|li|h[1-6])\s*>', caseSensitive: false),
          '\n',
        )
        .replaceAll(RegExp(r'<[^>]*>'), '');
    return _decodeEntities(withBreaks)
        .replaceAll(RegExp(r'[ \t]+\n'), '\n')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
  }

  static String _decodeEntities(String value) {
    return value
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAllMapped(RegExp(r'&#(\d+);'), (match) {
          final codePoint = int.tryParse(match.group(1) ?? '');
          return codePoint == null
              ? match.group(0)!
              : String.fromCharCode(codePoint);
        })
        .replaceAllMapped(RegExp(r'&#x([0-9a-fA-F]+);'), (match) {
          final codePoint = int.tryParse(match.group(1) ?? '', radix: 16);
          return codePoint == null
              ? match.group(0)!
              : String.fromCharCode(codePoint);
        });
  }

  static String _string(Object? value) => value is String ? value : '';

  static int _int(Object? value) {
    if (value is int) {
      return value;
    }
    if (value is double) {
      return value.round();
    }
    if (value is String) {
      return int.tryParse(value) ?? 0;
    }
    return 0;
  }

  static int? _nullableInt(Object? value) {
    if (value == null) {
      return null;
    }
    if (value is int) {
      return value;
    }
    if (value is double) {
      return value.round();
    }
    if (value is String) {
      return int.tryParse(value);
    }
    return null;
  }
}

class _RetryableTafsirHttpException extends HttpException {
  _RetryableTafsirHttpException(int status, Uri uri)
    : super('Tafsir source returned HTTP $status', uri: uri);
}

const _surahAyahCounts = <int, int>{
  1: 7,
  2: 286,
  3: 200,
  4: 176,
  5: 120,
  6: 165,
  7: 206,
  8: 75,
  9: 129,
  10: 109,
  11: 123,
  12: 111,
  13: 43,
  14: 52,
  15: 99,
  16: 128,
  17: 111,
  18: 110,
  19: 98,
  20: 135,
  21: 112,
  22: 78,
  23: 118,
  24: 64,
  25: 77,
  26: 227,
  27: 93,
  28: 88,
  29: 69,
  30: 60,
  31: 34,
  32: 30,
  33: 73,
  34: 54,
  35: 45,
  36: 83,
  37: 182,
  38: 88,
  39: 75,
  40: 85,
  41: 54,
  42: 53,
  43: 89,
  44: 59,
  45: 37,
  46: 35,
  47: 38,
  48: 29,
  49: 18,
  50: 45,
  51: 60,
  52: 49,
  53: 62,
  54: 55,
  55: 78,
  56: 96,
  57: 29,
  58: 22,
  59: 24,
  60: 13,
  61: 14,
  62: 11,
  63: 11,
  64: 18,
  65: 12,
  66: 12,
  67: 30,
  68: 52,
  69: 52,
  70: 44,
  71: 28,
  72: 28,
  73: 20,
  74: 56,
  75: 40,
  76: 31,
  77: 50,
  78: 40,
  79: 46,
  80: 42,
  81: 29,
  82: 19,
  83: 36,
  84: 25,
  85: 22,
  86: 17,
  87: 19,
  88: 26,
  89: 30,
  90: 20,
  91: 15,
  92: 21,
  93: 11,
  94: 8,
  95: 8,
  96: 19,
  97: 5,
  98: 8,
  99: 8,
  100: 11,
  101: 11,
  102: 8,
  103: 3,
  104: 9,
  105: 5,
  106: 4,
  107: 7,
  108: 3,
  109: 6,
  110: 3,
  111: 5,
  112: 4,
  113: 5,
  114: 6,
};

const fallbackTafsirResources = <QuranTafsirResource>[
  QuranTafsirResource(
    id: 169,
    languageName: 'english',
    name: 'Ibn Kathir (Abridged)',
    authorName: 'Hafiz Ibn Kathir',
    slug: 'en-tafisr-ibn-kathir',
  ),
  QuranTafsirResource(
    id: 16,
    languageName: 'arabic',
    name: 'Tafsir Muyassar',
    authorName: 'المیسر',
    slug: 'ar-tafsir-muyassar',
  ),
  QuranTafsirResource(
    id: 381,
    languageName: 'bengali',
    name: 'Tafsir Fathul Majid',
    authorName: 'AbdulRahman Bin Hasan Al-Alshaikh',
    slug: 'tafisr-fathul-majid-bn',
  ),
  QuranTafsirResource(
    id: 170,
    languageName: 'russian',
    name: "Al-Sa'di",
    authorName: 'Saddi',
    slug: 'ru-tafseer-al-saddi',
  ),
  QuranTafsirResource(
    id: 157,
    languageName: 'urdu',
    name: 'Fi Zilal al-Quran',
    authorName: 'Sayyid Ibrahim Qutb',
    slug: 'tafsir-fe-zalul-quran-syed-qatab',
  ),
  QuranTafsirResource(
    id: 804,
    languageName: 'kurdish',
    name: 'Rebar Kurdish Tafsir',
    authorName: 'Rebar Kurdish Tafsir',
    slug: 'kurd-tafsir-rebar',
  ),
];
