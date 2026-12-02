import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:quran/features/search/data/services/offline_search_database.dart';
import 'package:quran/features/search/domain/entities/offline_search_result.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  test('reads both vector encodings and preserves source filters', () {
    final directory = Directory.systemTemp.createTempSync('search-vectors-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final keywordPath = '${directory.path}/keyword.sqlite';
    final keyword = sqlite3.open(keywordPath);
    keyword.execute('''
      CREATE TABLE metadata(key TEXT, value TEXT);
      INSERT INTO metadata VALUES
        ('schema_version','3'), ('retrieval_mode','keyword'),
        ('normalization_version','1');
      CREATE TABLE passages(id INTEGER PRIMARY KEY, kind TEXT);
      INSERT INTO passages VALUES (1,'quran'),(2,'hadith');
      CREATE VIRTUAL TABLE passages_fts USING fts5(body);
      CREATE TABLE reference_aliases(alias TEXT, passage_id INTEGER);
    ''');
    keyword.close();
    final database = OfflineSearchDatabase(keywordPath);
    addTearDown(database.dispose);
    final query = Float32List(384)..[0] = 1;
    expect(database.vectorScores(query, OfflineSearchFilter.all), isEmpty);

    for (final version in [0, 2]) {
      final vectorPath = '${directory.path}/vectors $version.sqlite';
      final vectors = sqlite3.open(vectorPath);
      vectors.execute('''
        PRAGMA user_version = $version;
        CREATE TABLE vector_blocks(id INTEGER PRIMARY KEY, embeddings BLOB);
        CREATE TABLE vector_entries(
          id INTEGER PRIMARY KEY, passage_id INTEGER, block_id INTEGER,
          byte_offset INTEGER
        );
      ''');
      final vectorSize = version == 2 ? 388 : 1536;
      final block = ByteData(2 * vectorSize);
      if (version == 2) {
        block
          ..setFloat32(0, 1 / 127, Endian.little)
          ..setInt8(4, -127)
          ..setFloat32(vectorSize, 1 / 127, Endian.little)
          ..setInt8(vectorSize + 4, 127);
      } else {
        block
          ..setFloat32(0, -1, Endian.little)
          ..setFloat32(vectorSize, 1, Endian.little);
      }
      vectors.execute('INSERT INTO vector_blocks VALUES (1, ?)', [
        block.buffer.asUint8List(),
      ]);
      vectors.execute(
        'INSERT INTO vector_entries VALUES (1, 1, 1, 0), (2, 2, 1, ?)',
        [vectorSize],
      );
      vectors.close();

      database.attachSmartVectors(vectorPath);
      final scores = database.vectorScores(query, OfflineSearchFilter.all);
      expect(scores.keys, [2, 1]);
      expect(scores[1], closeTo(-1, 0.000001));
      expect(scores[2], closeTo(1, 0.000001));
      expect(database.vectorCandidates(query, OfflineSearchFilter.quran), [1]);
      database.detachSmartVectors();
    }
  });
}
