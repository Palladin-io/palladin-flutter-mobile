import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/crypto/member_key_authority.dart';

import '../../support/vector_helpers.dart';

const _organizationId = '11111111-1111-4111-8111-111111111111';

void main() {
  test('an unbound Member key has no authority', () {
    expect(
      () => MemberKeyAuthority.of(testMemberPrivateKey()),
      throwsStateError,
    );
  });

  test('a bound Member key cannot be rebound to another authority', () {
    final key = testMemberPrivateKey();
    MemberKeyAuthority.bind(
      key,
      organizationId: _organizationId,
      keyVersion: 2,
    );
    MemberKeyAuthority.bind(
      key,
      organizationId: _organizationId,
      keyVersion: 2,
    );

    expect(
      () => MemberKeyAuthority.bind(
        key,
        organizationId: _organizationId,
        keyVersion: 3,
      ),
      throwsStateError,
    );
    expect(MemberKeyAuthority.of(key).keyVersion, 2);
    expect(MemberKeyAuthority.of(key).organizationId, _organizationId);
  });
}
