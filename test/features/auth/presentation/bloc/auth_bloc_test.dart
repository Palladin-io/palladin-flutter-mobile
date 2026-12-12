import 'package:mobile_palladin/core/storage/biometric_key_store.dart';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:mobile_palladin/features/auth/data/repositories/auth_repository_impl.dart';
import 'package:mobile_palladin/features/auth/domain/repositories/auth_repository.dart';
import 'package:mobile_palladin/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:mobile_palladin/core/crypto/member_key_authority.dart';
import 'package:mobile_palladin/core/crypto/vault_session_store.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../../../support/vector_helpers.dart';

class MockAuthRepository extends Mock implements AuthRepository {}

const _organizationId = '11111111-1111-4111-8111-111111111111';

void main() {
  late MockAuthRepository mockRepo;
  late VaultSessionStore vaultSessionStore;

  setUp(() {
    mockRepo = MockAuthRepository();
    vaultSessionStore = VaultSessionStore()
      ..setMemberPrivateKey(testMemberPrivateKey());
    // Default permissions / email stubs — most tests don't care about
    // the value but every successful auth path queries them. Override
    // per test when a specific bitmask or identity matters.
    when(() => mockRepo.getPermissions()).thenAnswer((_) async => 0);
    when(() => mockRepo.getUserId()).thenAnswer((_) async => 'user-789');
    when(() => mockRepo.isOnboarded()).thenAnswer((_) async => true);
    when(() => mockRepo.getEmail()).thenAnswer((_) async => null);
    when(() => mockRepo.isEmailVerified()).thenAnswer((_) async => true);
    when(() => mockRepo.getAuthProvider()).thenAnswer((_) async => null);
    when(
      () => mockRepo.getOrganizationId(),
    ).thenAnswer((_) async => _organizationId);
  });

  group('AuthBloc', () {
    blocTest<AuthBloc, AuthState>(
      'password registration retains the email verification gate',
      build: () {
        when(() => mockRepo.isEmailVerified()).thenAnswer((_) async => false);
        return AuthBloc(authRepository: mockRepo);
      },
      act: (bloc) => bloc.add(
        PasswordSessionEstablished(
          masterKey: testMasterKey(),
          privateKey: testMemberPrivateKey(),
          memberKeyVersion: 1,
        ),
      ),
      expect: () => [
        isA<AuthAuthenticated>().having(
          (state) => state.emailVerified,
          'verification required',
          false,
        ),
      ],
    );
    late core.SecretKeyHandle orphanMasterKey;
    late core.SecretKeyHandle orphanPrivateKey;
    blocTest<AuthBloc, AuthState>(
      'a password session without a stored user drops its keys',
      build: () {
        when(() => mockRepo.getUserId()).thenAnswer((_) async => null);
        return AuthBloc(authRepository: mockRepo);
      },
      act: (bloc) => bloc.add(
        PasswordSessionEstablished(
          masterKey: orphanMasterKey = testMasterKey(),
          privateKey: orphanPrivateKey = testMemberPrivateKey(),
          memberKeyVersion: 1,
        ),
      ),
      expect: () => [isA<AuthUnauthenticated>()],
      verify: (_) {
        expect(orphanMasterKey.isDisposed, isTrue);
        expect(orphanPrivateKey.isDisposed, isTrue);
      },
    );

    blocTest<AuthBloc, AuthState>(
      'initial storage failure exits restoration without deleting the session',
      build: () {
        when(
          () => mockRepo.isAuthenticated(),
        ).thenThrow(StateError('storage unavailable'));
        return AuthBloc(authRepository: mockRepo);
      },
      act: (bloc) => bloc.add(const AuthCheckRequested()),
      expect: () => [isA<AuthError>()],
      verify: (_) => verifyNever(() => mockRepo.logout()),
    );

    test('initial state is AuthInitial', () {
      final bloc = AuthBloc(authRepository: mockRepo);
      expect(bloc.state, isA<AuthInitial>());
      bloc.close();
    });

    blocTest<AuthBloc, AuthState>(
      'emits [AuthLoading, AuthUnauthenticated] on logout',
      build: () {
        when(() => mockRepo.logout()).thenAnswer((_) async {});
        return AuthBloc(
          authRepository: mockRepo,
          vaultSessionStore: vaultSessionStore,
        );
      },
      act: (bloc) => bloc.add(const AuthLogoutRequested()),
      expect: () => [isA<AuthLoading>(), isA<AuthUnauthenticated>()],
      verify: (_) {
        verify(() => mockRepo.logout()).called(1);
        expect(vaultSessionStore.memberPrivateKey, throwsA(isA<StateError>()));
      },
    );

    late core.SecretKeyHandle loggedOutMasterKey;
    late core.SecretKeyHandle loggedOutPrivateKey;
    blocTest<AuthBloc, AuthState>(
      'logout drops the session Master Key and Member private key',
      build: () {
        when(() => mockRepo.logout()).thenAnswer((_) async {});
        return AuthBloc(authRepository: mockRepo);
      },
      seed: () => AuthAuthenticated(
        userId: 'user-789',
        isOnboarded: true,
        isVaultLocked: false,
        masterKey: loggedOutMasterKey = testMasterKey(),
        privateKey: loggedOutPrivateKey = testMemberPrivateKey(),
      ),
      act: (bloc) => bloc.add(const AuthLogoutRequested()),
      expect: () => [isA<AuthLoading>(), isA<AuthUnauthenticated>()],
      verify: (_) {
        expect(loggedOutMasterKey.isDisposed, isTrue);
        expect(loggedOutPrivateKey.isDisposed, isTrue);
      },
    );

    blocTest<AuthBloc, AuthState>(
      'clears session memory and exposes failed biometric cleanup after token revocation',
      build: () {
        when(
          () => mockRepo.logout(),
        ).thenThrow(const BiometricKeyCleanupException());
        return AuthBloc(
          authRepository: mockRepo,
          vaultSessionStore: vaultSessionStore,
        );
      },
      seed: () => const AuthAuthenticated(userId: 'user', isOnboarded: true),
      act: (bloc) => bloc.add(const AuthLogoutRequested()),
      expect: () => [isA<AuthLoading>(), isA<AuthError>()],
      verify: (_) =>
          expect(vaultSessionStore.memberPrivateKey, throwsStateError),
    );

    late core.SecretKeyHandle keptMasterKey;
    late core.SecretKeyHandle keptPrivateKey;
    blocTest<AuthBloc, AuthState>(
      'keeps the authenticated session when local logout cleanup fails',
      build: () {
        when(() => mockRepo.logout()).thenThrow(Exception('wipe failed'));
        keptPrivateKey = testMemberPrivateKey();
        vaultSessionStore.setMemberPrivateKey(keptPrivateKey);
        return AuthBloc(
          authRepository: mockRepo,
          vaultSessionStore: vaultSessionStore,
        );
      },
      seed: () => AuthAuthenticated(
        userId: 'user-789',
        isOnboarded: true,
        isVaultLocked: false,
        masterKey: keptMasterKey = testMasterKey(),
        privateKey: keptPrivateKey,
      ),
      // Closing the bloc releases the keys, so they are checked before it.
      act: (bloc) async {
        bloc.add(const AuthLogoutRequested());
        await bloc.stream.firstWhere((state) => state is AuthAuthenticated);
        expect(vaultSessionStore.memberPrivateKey(), same(keptPrivateKey));
        expect(keptMasterKey.isDisposed, isFalse);
        expect(keptPrivateKey.isDisposed, isFalse);
      },
      expect: () => [
        isA<AuthLoading>(),
        isA<AuthAuthenticated>().having(
          (state) => state.userId,
          'userId',
          'user-789',
        ),
      ],
    );

    blocTest<AuthBloc, AuthState>(
      'emits [AuthAuthenticated] when check finds stored session',
      build: () {
        when(() => mockRepo.isAuthenticated()).thenAnswer((_) async => true);
        when(() => mockRepo.getUserId()).thenAnswer((_) async => 'user-789');
        when(() => mockRepo.isOnboarded()).thenAnswer((_) async => true);
        return AuthBloc(authRepository: mockRepo);
      },
      act: (bloc) => bloc.add(const AuthCheckRequested()),
      expect: () => [
        isA<AuthAuthenticated>()
            .having((s) => s.userId, 'userId', 'user-789')
            .having((s) => s.isOnboarded, 'isOnboarded', true),
      ],
    );

    blocTest<AuthBloc, AuthState>(
      'emits [AuthUnauthenticated] when check finds no stored session',
      build: () {
        when(() => mockRepo.isAuthenticated()).thenAnswer((_) async => false);
        return AuthBloc(
          authRepository: mockRepo,
          vaultSessionStore: vaultSessionStore,
        );
      },
      act: (bloc) => bloc.add(const AuthCheckRequested()),
      expect: () => [isA<AuthUnauthenticated>()],
      verify: (_) {
        expect(vaultSessionStore.memberPrivateKey, throwsStateError);
      },
    );

    blocTest<AuthBloc, AuthState>(
      'emits [AuthAuthenticated] on successful token refresh',
      build: () {
        when(() => mockRepo.refreshToken()).thenAnswer((_) async {});
        return AuthBloc(authRepository: mockRepo);
      },
      act: (bloc) => bloc.add(const AuthRefreshRequested()),
      expect: () => [
        isA<AuthAuthenticated>().having((s) => s.userId, 'userId', 'user-789'),
      ],
    );

    blocTest<AuthBloc, AuthState>(
      'emits [AuthUnauthenticated] when token refresh fails',
      build: () {
        when(
          () => mockRepo.refreshToken(),
        ).thenThrow(AuthNoRefreshTokenException());
        return AuthBloc(
          authRepository: mockRepo,
          vaultSessionStore: vaultSessionStore,
        );
      },
      act: (bloc) => bloc.add(const AuthRefreshRequested()),
      expect: () => [isA<AuthUnauthenticated>()],
      verify: (_) {
        expect(vaultSessionStore.memberPrivateKey, throwsStateError);
      },
    );

    blocTest<AuthBloc, AuthState>(
      'email verification skips a second refresh when the claim is current',
      build: () => AuthBloc(authRepository: mockRepo),
      seed: () => const AuthAuthenticated(
        userId: 'user-789',
        isOnboarded: true,
        emailVerified: false,
      ),
      act: (bloc) => bloc.add(const AuthEmailVerified()),
      expect: () => [
        isA<AuthAuthenticated>().having(
          (state) => state.emailVerified,
          'emailVerified',
          true,
        ),
      ],
      verify: (_) {
        verifyNever(() => mockRepo.refreshToken());
      },
    );

    blocTest<AuthBloc, AuthState>(
      'email verification refreshes a stale claim before continuing',
      build: () {
        when(() => mockRepo.isEmailVerified()).thenAnswer((_) async => false);
        when(() => mockRepo.refreshToken()).thenAnswer((_) async {});
        return AuthBloc(authRepository: mockRepo);
      },
      seed: () => const AuthAuthenticated(
        userId: 'user-789',
        isOnboarded: true,
        emailVerified: false,
      ),
      act: (bloc) => bloc.add(const AuthEmailVerified()),
      expect: () => [
        isA<AuthAuthenticated>().having(
          (state) => state.emailVerified,
          'emailVerified',
          true,
        ),
      ],
      verify: (_) {
        verify(() => mockRepo.refreshToken()).called(1);
      },
    );

    blocTest<AuthBloc, AuthState>(
      'VaultUnlocked carries keys into AuthAuthenticated state',
      build: () => AuthBloc(authRepository: mockRepo),
      seed: () =>
          const AuthAuthenticated(userId: 'user-789', isOnboarded: true),
      act: (bloc) => bloc.add(
        VaultUnlocked(
          masterKey: testMasterKey(0xAA),
          privateKey: testMemberPrivateKey(0xBB),
          memberKeyVersion: 1,
        ),
      ),
      expect: () => [
        isA<AuthAuthenticated>()
            .having((s) => s.isVaultLocked, 'isVaultLocked', false)
            .having((s) => s.masterKey, 'masterKey', isNotNull)
            .having((s) => s.privateKey, 'privateKey', isNotNull),
      ],
    );

    late core.SecretKeyHandle ignoredMasterKey;
    late core.SecretKeyHandle ignoredPrivateKey;
    blocTest<AuthBloc, AuthState>(
      'VaultUnlocked is ignored when not authenticated and drops its keys',
      build: () => AuthBloc(authRepository: mockRepo),
      seed: () => const AuthUnauthenticated(),
      act: (bloc) => bloc.add(
        VaultUnlocked(
          masterKey: ignoredMasterKey = testMasterKey(0xAA),
          privateKey: ignoredPrivateKey = testMemberPrivateKey(0xBB),
          memberKeyVersion: 1,
        ),
      ),
      expect: () => const <AuthState>[],
      verify: (_) {
        expect(ignoredMasterKey.isDisposed, isTrue);
        expect(ignoredPrivateKey.isDisposed, isTrue);
      },
    );

    late core.SecretKeyHandle previousMasterKey;
    late core.SecretKeyHandle nextMasterKey;
    late core.SecretKeyHandle previousPrivateKey;
    late core.SecretKeyHandle nextPrivateKey;
    blocTest<AuthBloc, AuthState>(
      'a new unlock drops the previous keys and keeps the new ones',
      build: () => AuthBloc(
        authRepository: mockRepo,
        vaultSessionStore: vaultSessionStore,
      ),
      seed: () => AuthAuthenticated(
        userId: 'user-789',
        isOnboarded: true,
        isVaultLocked: false,
        masterKey: previousMasterKey = testMasterKey(1),
        privateKey: previousPrivateKey = testMemberPrivateKey(1),
      ),
      act: (bloc) async {
        bloc.add(
          VaultUnlocked(
            masterKey: nextMasterKey = testMasterKey(2),
            privateKey: nextPrivateKey = testMemberPrivateKey(2),
            memberKeyVersion: 1,
          ),
        );
        final state = await bloc.stream.first as AuthAuthenticated;
        expect(previousMasterKey.isDisposed, isTrue);
        expect(previousPrivateKey.isDisposed, isTrue);
        expect(nextMasterKey.isDisposed, isFalse);
        expect(nextPrivateKey.isDisposed, isFalse);
        expect(state.masterKey, same(nextMasterKey));
        expect(state.privateKey, same(nextPrivateKey));
        expect(vaultSessionStore.memberPrivateKey(), same(nextPrivateKey));
      },
      verify: (_) {
        expect(nextMasterKey.isDisposed, isTrue);
        expect(nextPrivateKey.isDisposed, isTrue);
      },
    );

    late core.SecretKeyHandle sessionPrivateKey;
    blocTest<AuthBloc, AuthState>(
      'a repeated unlock with the same Member key keeps it',
      build: () => AuthBloc(authRepository: mockRepo),
      seed: () => AuthAuthenticated(
        userId: 'user-789',
        isOnboarded: true,
        isVaultLocked: false,
        masterKey: testMasterKey(1),
        privateKey: sessionPrivateKey = testMemberPrivateKey(),
      ),
      act: (bloc) async {
        bloc.add(
          VaultUnlocked(
            masterKey: testMasterKey(2),
            privateKey: sessionPrivateKey,
            memberKeyVersion: 1,
          ),
        );
        await bloc.stream.first;
        expect(sessionPrivateKey.isDisposed, isFalse);
      },
    );

    late core.SecretKeyHandle refreshedMasterKey;
    late core.SecretKeyHandle refreshedPrivateKey;
    blocTest<AuthBloc, AuthState>(
      'a refresh that replaces an unlocked session drops its keys',
      build: () {
        when(() => mockRepo.refreshToken()).thenAnswer((_) async {});
        when(() => mockRepo.getUserId()).thenAnswer((_) async => 'user-789');
        when(() => mockRepo.isOnboarded()).thenAnswer((_) async => true);
        refreshedPrivateKey = testMemberPrivateKey();
        vaultSessionStore.setMemberPrivateKey(refreshedPrivateKey);
        return AuthBloc(
          authRepository: mockRepo,
          vaultSessionStore: vaultSessionStore,
        );
      },
      seed: () => AuthAuthenticated(
        userId: 'user-789',
        isOnboarded: true,
        isVaultLocked: false,
        masterKey: refreshedMasterKey = testMasterKey(),
        privateKey: refreshedPrivateKey,
      ),
      act: (bloc) => bloc.add(const AuthRefreshRequested()),
      expect: () => [
        isA<AuthAuthenticated>().having(
          (s) => s.masterKey,
          'masterKey',
          isNull,
        ),
      ],
      verify: (_) {
        expect(refreshedMasterKey.isDisposed, isTrue);
        expect(refreshedPrivateKey.isDisposed, isTrue);
        expect(vaultSessionStore.memberPrivateKey, throwsStateError);
      },
    );

    test('an unlock binds the account Member key version and session '
        'organization to the Member key', () async {
      final privateKey = testMemberPrivateKey();
      final bloc = AuthBloc(authRepository: mockRepo)
        ..emit(const AuthAuthenticated(userId: 'user-789', isOnboarded: true));
      bloc.add(
        VaultUnlocked(
          masterKey: testMasterKey(),
          privateKey: privateKey,
          memberKeyVersion: 3,
        ),
      );
      await bloc.stream.first;
      final authority = MemberKeyAuthority.of(privateKey);
      expect(authority.keyVersion, 3);
      expect(authority.organizationId, _organizationId);
      await bloc.close();
    });

    test('an unlock without an authenticated Member key version leaves the '
        'Member key unable to open Vault keys', () async {
      final privateKey = testMemberPrivateKey();
      final bloc = AuthBloc(authRepository: mockRepo)
        ..emit(const AuthAuthenticated(userId: 'user-789', isOnboarded: true));
      bloc.add(
        VaultUnlocked(
          masterKey: testMasterKey(),
          privateKey: privateKey,
          memberKeyVersion: null,
        ),
      );
      await bloc.stream.first;
      expect(() => MemberKeyAuthority.of(privateKey), throwsStateError);
      await bloc.close();
    });

    test('closing the bloc drops the session keys', () async {
      when(() => mockRepo.isAuthenticated()).thenAnswer((_) async => true);
      when(() => mockRepo.getUserId()).thenAnswer((_) async => 'user-789');
      when(() => mockRepo.isOnboarded()).thenAnswer((_) async => true);
      final masterKey = testMasterKey();
      final privateKey = testMemberPrivateKey();
      final bloc = AuthBloc(
        authRepository: mockRepo,
        vaultSessionStore: vaultSessionStore,
      )..add(const AuthCheckRequested());
      await bloc.stream.firstWhere((state) => state is AuthAuthenticated);
      bloc.add(
        VaultUnlocked(
          masterKey: masterKey,
          privateKey: privateKey,
          memberKeyVersion: 1,
        ),
      );
      await bloc.stream.first;
      expect(vaultSessionStore.memberPrivateKey(), same(privateKey));
      await bloc.close();
      expect(masterKey.isDisposed, isTrue);
      expect(privateKey.isDisposed, isTrue);
      expect(vaultSessionStore.memberPrivateKey, throwsStateError);
    });

    late core.SecretKeyHandle lockedMasterKey;
    late core.SecretKeyHandle lockedPrivateKey;
    blocTest<AuthBloc, AuthState>(
      'VaultLockRequested clears keys and re-locks the vault',
      build: () => AuthBloc(authRepository: mockRepo),
      seed: () => AuthAuthenticated(
        userId: 'user-789',
        isOnboarded: true,
        isVaultLocked: false,
        masterKey: lockedMasterKey = testMasterKey(0xAA),
        privateKey: lockedPrivateKey = testMemberPrivateKey(0xBB),
      ),
      act: (bloc) => bloc.add(const VaultLockRequested()),
      expect: () => [
        isA<AuthAuthenticated>()
            .having((s) => s.isVaultLocked, 'isVaultLocked', true)
            .having((s) => s.masterKey, 'masterKey', isNull)
            .having((s) => s.privateKey, 'privateKey', isNull),
      ],
      verify: (_) {
        expect(lockedMasterKey.isDisposed, isTrue);
        expect(lockedPrivateKey.isDisposed, isTrue);
      },
    );
  });
}
