import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/vault/data/datasources/entry_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/export/canonical_export_service.dart';
import 'package:mobile_palladin/features/vault/data/export/export_models.dart';
import 'package:mobile_palladin/features/vault/data/export/export_serializers.dart';
import 'package:mobile_palladin/features/vault/data/export/export_sharer.dart';
import 'package:mobile_palladin/features/vault/data/export/protected_export_staging.dart';
import 'package:mobile_palladin/features/vault/data/services/canonical_entry_detail_service.dart';
import 'package:mobile_palladin/features/vault/data/services/member_entry_list_service.dart';
import 'package:mobile_palladin/features/vault/domain/entities/member_index_entry.dart';
import 'package:mobile_palladin/features/vault/presentation/cubit/export_cubit.dart';
import 'package:mocktail/mocktail.dart';

import '../../../../support/vector_helpers.dart';

class _Index extends Mock implements MemberEntryListLoader {}

class _Canonical extends Mock implements CanonicalEntryDetailService {}

class _Entries extends Mock implements EntryRemoteDatasource {}

class _Writer extends Mock implements ExportWriter {}

class _Sharer extends Mock implements ExportSharer {}

class _Staging extends Mock implements ProtectedExportStaging {}

void main() {
  setUpAll(() => registerFallbackValue(testMemberPrivateKey()));

  for (final count in [0, 2]) {
    test('an empty export keeps the count of $count skipped Entries', () async {
      final index = _Index();
      final sharer = _Sharer();
      when(
        () => index.load(
          vaultId: 'v',
          memberPrivateKey: any(named: 'memberPrivateKey'),
        ),
      ).thenAnswer(
        (_) async => [
          for (var i = 0; i < count; i++)
            MemberIndexEntry(
              entryId: '$i',
              entryType: -1,
              memberLabel: 'Entry $i',
              searchFields: const [],
              revision: '1',
              state: MemberEntryState.active,
            ),
        ],
      );
      final cubit = ExportCubit(
        service: CanonicalExportService(
          index: index,
          canonical: _Canonical(),
          entries: _Entries(),
          writerFactory: (_) => _Writer(),
        ),
        sharer: sharer,
        staging: _Staging(),
      );
      addTearDown(cubit.close);

      await cubit.export(
        vaultId: 'v',
        vaultName: 'Vault',
        options: const ExportOptions(format: ExportFormat.csv),
        privateKey: testMemberPrivateKey(),
      );

      expect(
        cubit.state,
        isA<ExportFailure>()
            .having((s) => s.reason, 'reason', ExportErrorKind.empty)
            .having((s) => s.unsupportedCount, 'unsupportedCount', count),
      );
      verifyZeroInteractions(sharer);
    });
  }
}
