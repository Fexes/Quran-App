#!/usr/bin/env python3
"""Build a data-only Smart Search release for the bundled keyword index."""

from __future__ import annotations

import argparse
import hashlib
import json
import math
from pathlib import Path
import sqlite3
import struct
import tempfile
import zipfile

from prepare_model import digest


FILES = ('model.int8.onnx', 'tokenizer.json', 'tokenizer_parity.json')
ASSET_NAME = 'quran-smart-search-v2.zip'
FLOAT_VECTOR = struct.Struct('<384f')
INT8_VECTOR = struct.Struct('<f384b')


def describe(path: Path) -> dict:
    return {'bytes': path.stat().st_size, 'sha256': digest(path)}


def quantize(block: bytes) -> bytes:
    encoded = bytearray()
    for vector in FLOAT_VECTOR.iter_unpack(block):
        peak = max(abs(value) for value in vector)
        if peak == 0 or not math.isfinite(peak):
            raise ValueError('Invalid source embedding')
        values = [round(127 * value / peak) for value in vector]
        # Normalize again after rounding so the dot product is cosine similarity.
        inverse_norm = 1 / math.sqrt(sum(value * value for value in values))
        encoded.extend(INT8_VECTOR.pack(inverse_norm, *values))
    return bytes(encoded)


def build(assets: Path, output: Path) -> None:
    source = assets / 'offline_search'
    keyword = assets / 'keyword_search'
    source_manifest = json.loads((source / 'manifest.json').read_text())
    keyword_manifest = json.loads((keyword / 'manifest.json').read_text())
    corpus = source_manifest['corpus']
    if (source_manifest['dimensions'] != 384 or
            source_manifest['vector_encoding'] != 'float32_little_endian' or
            source_manifest['vector_storage'] != 'blocks_v1' or
            source_manifest['vector_block_size'] != 128):
        raise ValueError('Unsupported source vector format')
    if corpus['sha256'] != keyword_manifest['corpus']['sha256']:
        raise ValueError('The semantic and bundled keyword corpora differ')
    for directory, manifest, names in (
        (source, source_manifest, ('search.sqlite', *FILES)),
        (keyword, keyword_manifest, ('search.sqlite',)),
    ):
        for name in names:
            if describe(directory / name) != manifest['artifacts'][name]:
                raise ValueError(f'Unexpected contents in {directory / name}')

    output.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output) as directory:
        staging = Path(directory)
        vectors = staging / 'vectors.sqlite'
        with sqlite3.connect(vectors, uri=True) as database:
            for schema, path in (('semantic', source), ('keyword', keyword)):
                uri = (path / 'search.sqlite').resolve().as_uri() + '?mode=ro'
                database.execute(f'ATTACH DATABASE ? AS {schema}', (uri,))
            differing = database.execute(
                'SELECT EXISTS(SELECT id, canonical_id FROM semantic.passages '
                'EXCEPT SELECT id, canonical_id FROM keyword.passages)'
            ).fetchone()[0]
            if differing:
                raise ValueError('The bundled keyword index uses different passage IDs')
            database.executescript(f'''
                PRAGMA main.user_version = 2;
                CREATE TABLE vector_blocks(
                    id INTEGER PRIMARY KEY,
                    embeddings BLOB NOT NULL
                        CHECK(length(embeddings) BETWEEN {INT8_VECTOR.size} AND {128 * INT8_VECTOR.size}
                              AND length(embeddings) % {INT8_VECTOR.size} = 0)
                );
                CREATE TABLE vector_entries(
                    id INTEGER PRIMARY KEY,
                    passage_id INTEGER NOT NULL,
                    block_id INTEGER NOT NULL REFERENCES vector_blocks(id),
                    byte_offset INTEGER NOT NULL
                        CHECK(byte_offset >= 0 AND byte_offset % {INT8_VECTOR.size} = 0)
                );
            ''')
            database.executemany(
                'INSERT INTO vector_blocks VALUES (?, ?)',
                ((block_id, quantize(block)) for block_id, block in database.execute(
                    'SELECT id, embeddings FROM semantic.vector_blocks ORDER BY id'
                )),
            )
            database.execute(f'''
                INSERT INTO vector_entries
                    SELECT id, passage_id, block_id,
                           byte_offset / {FLOAT_VECTOR.size} * {INT8_VECTOR.size}
                    FROM semantic.vector_entries ORDER BY id;
            ''')
            count = database.execute('SELECT count(*) FROM vector_entries').fetchone()[0]
            invalid = database.execute(f'''
                SELECT 1 FROM vector_entries v
                LEFT JOIN vector_blocks b ON b.id = v.block_id
                LEFT JOIN keyword.passages p ON p.id = v.passage_id
                WHERE b.id IS NULL OR p.id IS NULL
                    OR v.byte_offset + {INT8_VECTOR.size} > length(b.embeddings)
                LIMIT 1
            ''').fetchone()
            if count != corpus['vector_count'] or invalid:
                raise ValueError('The published vector IDs or offsets are inconsistent')
            if database.execute('PRAGMA main.integrity_check').fetchone() != ('ok',):
                raise ValueError('The vector database failed its integrity check')

        notice = staging / 'NOTICE.txt'
        notice.write_text(
            'Multilingual E5 Small model and tokenizer (MIT)\n'
            'Copyright (c) Microsoft Corporation\n'
            'Source: https://huggingface.co/intfloat/multilingual-e5-small\n'
            f"Revision: {source_manifest['model_revision']}\n"
            'The vector index contains numeric embeddings and passage IDs.\n\n'
            'Permission is hereby granted, free of charge, to any person obtaining a copy\n'
            'of this software and associated documentation files (the "Software"), to deal\n'
            'in the Software without restriction, including without limitation the rights\n'
            'to use, copy, modify, merge, publish, distribute, sublicense, and/or sell\n'
            'copies of the Software, and to permit persons to whom the Software is\n'
            'furnished to do so, subject to the following conditions:\n\n'
            'The above copyright notice and this permission notice shall be included in all\n'
            'copies or substantial portions of the Software.\n\n'
            'THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR\n'
            'IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,\n'
            'FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE\n'
            'AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER\n'
            'LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,\n'
            'OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE\n'
            'SOFTWARE.\n',
            encoding='utf-8',
        )
        files = [vectors, *(source / name for name in FILES), notice]
        manifest = {
            'schema_version': 2,
            'normalization_version': source_manifest['normalization_version'],
            'model_id': source_manifest['model_id'],
            'model_revision': source_manifest['model_revision'],
            'vector_encoding': 'int8_unit_norm_float32_scale_le',
            'dimensions': source_manifest['dimensions'],
            'corpus_sha256': corpus['sha256'],
            'keyword_sha256': keyword_manifest['artifacts']['search.sqlite']['sha256'],
            'vector_count': count,
            'artifacts': {path.name: describe(path) for path in files},
        }
        manifest_path = staging / 'manifest.json'
        manifest_path.write_text(json.dumps(manifest, indent=2) + '\n')
        zip_path = staging / ASSET_NAME
        with zipfile.ZipFile(zip_path, 'w', compression=zipfile.ZIP_DEFLATED,
                             compresslevel=6) as archive:
            for path in [manifest_path, *files]:
                # Fixed metadata keeps the release reproducible.
                entry = zipfile.ZipInfo(path.name, (2026, 1, 1, 0, 0, 0))
                entry.compress_type = zipfile.ZIP_DEFLATED
                with archive.open(entry, 'w') as stored, path.open('rb') as data:
                    while chunk := data.read(1024 * 1024):
                        stored.write(chunk)
        release = {
            'archive': describe(zip_path),
            'installed_bytes': manifest_path.stat().st_size +
                sum(info['bytes'] for info in manifest['artifacts'].values()),
            'manifest_sha256': hashlib.sha256(manifest_path.read_bytes()).hexdigest(),
            'pack': manifest,
        }
        zip_path.replace(output / ASSET_NAME)
        print(json.dumps(release, indent=2))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--assets', type=Path,
                        default=Path(__file__).resolve().parents[2] / 'assets')
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    build(args.assets, args.output)
