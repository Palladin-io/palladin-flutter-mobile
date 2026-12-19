import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/vault/data/export/export_models.dart';
import 'package:mobile_palladin/features/vault/data/export/export_serializers.dart';
import 'package:mobile_palladin/features/vault/data/export/protected_export_staging.dart';
import 'package:mobile_palladin/features/vault/data/import/import_engine.dart';
import 'package:mobile_palladin/features/vault/data/import/import_models.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

void main() {
  test(
    'JSON uses the web schema and imports back, passkeys included',
    () async {
      final passkey = _passkey();
      final staging = _MemoryStaging();
      final writer = ProtectedExportWriter(
        staging: staging,
        format: ExportFormat.json,
      );
      await writer.start(vaultId: 'v-1', vaultName: 'Personal');
      for (final record in [
        ExportRecord(
          entryId: 'e-1',
          name: 'GitHub',
          entryType: '1',
          lifecycle: 'archived',
          revision: '7',
          payload: {
            'username': 'octocat',
            'password': 'secret',
            'url': 'https://github.com',
            'fields': <Object>[],
          },
        ),
        ExportRecord(
          entryId: 'e-1',
          name: 'GitHub',
          entryType: '1',
          lifecycle: 'archived',
          revision: '6',
          historical: true,
          payload: {'username': 'octocat', 'password': 'old'},
        ),
        ExportRecord(
          entryId: 'e-2',
          name: 'Example',
          entryType: '4',
          lifecycle: 'active',
          revision: '1',
          payload: {...passkey, 'notes': 'n', 'fields': <Object>[]},
        ),
      ]) {
        await writer.write(record);
      }
      expect(await writer.finish(), '/protected/export.json');
      final root = jsonDecode(staging.text) as Map<String, dynamic>;
      expect(root['version'], 1);
      expect(root['encrypted'], isFalse);
      final vault = (root['vaults'] as List).single as Map<String, dynamic>;
      expect(vault['name'], 'Personal');
      final entries = vault['entries'] as List;
      expect(entries.first, containsPair('state', 'archived'));
      expect(entries.first, containsPair('revision', '7'));
      expect((entries.last as Map)['passkey'], isNot(contains('notes')));
      expect(staging.appendSizes.length, greaterThan(2));

      final outcome = ImportEngine.parse(
        Uint8List.fromList(utf8.encode(staging.text)),
      );
      final parsed = (outcome as ImportParsed).result;
      expect(parsed.entries.map((entry) => entry.name), ['GitHub', 'Example']);
      expect(parsed.entries.first.password, 'secret');
      expect(parsed.skippedCount, 1, reason: 'a previous revision');
      expect(
        parsed.entries.last.passkey!.content!['privateKey'],
        passkey['privateKey'],
      );
      expect(parsed.entries.last.notes, 'n');
    },
  );

  test('the earlier mobile JSON file still imports', () {
    final passkey = _passkey();
    final file = jsonEncode({
      'format': 'palladin',
      'formatVersion': 2,
      'lifecycleSchemaVersion': 1,
      'vault': {'id': 'v-1', 'name': 'Personal'},
      'entries': [
        {
          'entryId': 'e-1',
          'name': 'GitHub',
          'type': '1',
          'lifecycle': 'active',
          'revision': '1',
          'historical': false,
          'payload': {
            'username': 'octocat',
            'password': 'secret',
            'url': 'https://github.com',
          },
        },
        {
          'entryId': 'e-2',
          'name': 'Example',
          'type': '4',
          'lifecycle': 'active',
          'revision': '1',
          'historical': false,
          'payload': {...passkey, 'notes': 'n'},
        },
      ],
    });
    final parsed =
        (ImportEngine.parse(Uint8List.fromList(utf8.encode(file)))
                as ImportParsed)
            .result;
    expect(parsed.format, ImportFormat.palladinJson);
    expect(parsed.entries.first.password, 'secret');
    expect(
      parsed.entries.last.passkey!.content!['privateKey'],
      passkey['privateKey'],
    );
  });

  test('CXF streams logins and passkeys that import back', () async {
    final passkey = _passkey(algorithm: -49);
    final staging = _MemoryStaging();
    final writer = ProtectedExportWriter(
      staging: staging,
      format: ExportFormat.cxf,
    );
    await writer.start(vaultId: 'v-1', vaultName: 'Personal');
    for (final record in [
      ExportRecord(
        entryId: 'e-1',
        name: 'GitHub',
        entryType: '1',
        lifecycle: 'active',
        revision: '1',
        payload: {
          'username': 'octocat',
          'password': 'secret',
          'url': 'https://github.com',
          'notes': 'n',
        },
      ),
      ExportRecord(
        entryId: 'e-2',
        name: 'Example',
        entryType: '4',
        lifecycle: 'active',
        revision: '1',
        payload: passkey,
      ),
    ]) {
      await writer.write(record);
    }
    await writer.finish();
    final root = jsonDecode(staging.text) as Map<String, dynamic>;
    expect(root['version'], {'major': 1, 'minor': 0});
    expect(root['exporterRpId'], 'palladin.io');

    final outcome = ImportEngine.parse(
      Uint8List.fromList(utf8.encode(staging.text)),
    );
    final entries = (outcome as ImportParsed).result.entries;
    expect(entries.first.password, 'secret');
    expect(entries.first.notes, 'n');
    expect(entries.last.passkey!.content!['privateKey'], passkey['privateKey']);
    expect(entries.last.passkey!.algorithm, -49);
  });

  test('CSV escapes payload and carries revision metadata', () async {
    final staging = _MemoryStaging();
    final writer = ProtectedExportWriter(
      staging: staging,
      format: ExportFormat.csv,
    );
    await writer.start(vaultId: 'v-1', vaultName: 'Personal');
    await writer.write(
      ExportRecord(
        entryId: 'e-1',
        name: 'Acme, Inc',
        entryType: '0',
        lifecycle: 'active',
        revision: '1',
        payload: {'value': 'a"b'},
      ),
    );
    await writer.finish();
    expect(staging.text, startsWith('entryId,name,type,lifecycle,revision'));
    expect(staging.text, contains('"Acme, Inc"'));
    expect(staging.appendSizes.every((size) => size < 256 * 1024), isTrue);
  });

  test('CSV neutralises formula-leading metadata cells', () async {
    final staging = _MemoryStaging();
    final writer = ProtectedExportWriter(
      staging: staging,
      format: ExportFormat.csv,
    );
    await writer.start(vaultId: 'v-1', vaultName: 'Personal');
    for (final name in ['=1+1', '+SUM(A1)', '-2', '@cmd', '\tx', '\rx']) {
      await writer.write(
        ExportRecord(
          entryId: 'e-1',
          name: name,
          entryType: '0',
          lifecycle: 'active',
          revision: '1',
          payload: const {},
        ),
      );
    }
    await writer.write(
      ExportRecord(
        entryId: 'e-2',
        name: '=HYPERLINK("https://evil.test","x")',
        entryType: '0',
        lifecycle: 'active',
        revision: '1',
        payload: const {},
      ),
    );
    await writer.finish();
    final rows = staging.text.split('\r\n');
    expect(rows[1], "e-1,'=1+1,0,active,1,false,{}");
    expect(rows[2], "e-1,'+SUM(A1),0,active,1,false,{}");
    expect(rows[3], "e-1,'-2,0,active,1,false,{}");
    expect(rows[4], "e-1,'@cmd,0,active,1,false,{}");
    expect(rows[5], "e-1,'\tx,0,active,1,false,{}");
    expect(rows[6], "e-1,\"'\rx\",0,active,1,false,{}");
    expect(
      rows[7],
      'e-2,"\'=HYPERLINK(""https://evil.test"",""x"")",0,active,1,false,{}',
    );
  });

  test('CSV keeps secret values byte-exact', () async {
    final staging = _MemoryStaging();
    final writer = ProtectedExportWriter(
      staging: staging,
      format: ExportFormat.csv,
    );
    await writer.start(vaultId: 'v-1', vaultName: 'Personal');
    const payload = {
      'password': '=cmd|"/c calc"!A0',
      'totp': '+JBSWY3DPEHPK3PXP',
      'value': '-secret',
    };
    await writer.write(
      ExportRecord(
        entryId: 'e-1',
        name: 'Plain',
        entryType: '1',
        lifecycle: 'active',
        revision: '1',
        payload: payload,
      ),
    );
    await writer.finish();
    final row = staging.text.split('\r\n')[1];
    final payloadCell = row.substring('e-1,Plain,1,active,1,false,'.length);
    expect(payloadCell, startsWith('"'));
    final unquoted = payloadCell
        .substring(1, payloadCell.length - 1)
        .replaceAll('""', '"');
    expect(unquoted, jsonEncode(payload));
    expect(jsonDecode(unquoted), payload);
  });

  test('aborts staging when byte limit is exceeded', () async {
    final staging = _MemoryStaging();
    final writer = ProtectedExportWriter(
      staging: staging,
      format: ExportFormat.json,
      maximumBytes: 180,
    );
    await writer.start(vaultId: 'v', vaultName: 'v');
    await expectLater(
      writer.write(
        ExportRecord(
          entryId: 'e',
          name: 'n',
          entryType: '0',
          lifecycle: 'active',
          revision: '1',
          payload: {'value': 'x' * 200},
        ),
      ),
      throwsA(isA<ExportException>()),
    );
    await writer.abort();
    expect(staging.sink.aborted, isTrue);
  });
}

final class _MemoryStaging implements ProtectedExportStaging {
  final _MemorySink sink = _MemorySink();
  String get text => utf8.decode(sink.bytes);
  List<int> get appendSizes => sink.appendSizes;
  @override
  Future<int> cleanupExports() async => 0;
  @override
  Future<ProtectedExportSink> create({required String fileExtension}) async =>
      sink;
  @override
  Future<bool> delete(String path) async => true;
  @override
  Future<int> sweepStaleExports() async => 0;
}

final class _MemorySink implements ProtectedExportSink {
  final List<int> bytes = [];
  final List<int> appendSizes = [];
  bool aborted = false;
  @override
  Future<void> append(Uint8List value) async {
    appendSizes.add(value.length);
    bytes.addAll(value);
  }

  @override
  Future<void> abort() async {
    aborted = true;
  }

  @override
  Future<String> finish() async => '/protected/export.json';
}

Map<String, Object?> _passkey({int algorithm = -7}) =>
    Map<String, Object?>.from(
      (jsonDecode(
                core.passkeyCreate(
                  inputJson: jsonEncode({
                    'rpId': 'example.com',
                    'rpName': null,
                    'userHandle': 'dXNlcg',
                    'username': 'alice',
                    'userDisplayName': null,
                    'algorithms': [algorithm],
                    'createdAt': '2026-12-16T10:20:30.000Z',
                  }),
                ),
              )
              as Map)['content']
          as Map,
    )..remove('customFields');
