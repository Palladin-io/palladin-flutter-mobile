import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/submissions/data/services/submission_secret.dart';
import 'package:mobile_palladin/features/submissions/domain/entities/submission_review.dart';
import 'package:mobile_palladin/features/vault/domain/entities/agent_visibility_policy.dart'
    as visibility;
import 'package:mobile_palladin/features/vault/domain/entities/vault_plaintext.dart';

SubmissionPayload _payload({
  String schema = submissionPayloadV2Schema,
  int entryType = 1,
  String? label,
  Map<String, dynamic> content = const {},
}) => SubmissionPayload({
  'schema': schema,
  'identity': {'entryType': entryType},
  'label': ?label,
  'content': content,
});

visibility.AgentVisibilityPolicy _policy() => visibility.AgentVisibilityPolicy(
  discoverable: true,
  fields: const {
    'agentLabel': visibility.AgentFieldAccess.discovery,
    'existing': visibility.AgentFieldAccess.onGrantValue,
  },
);

void main() {
  group('payload schema', () {
    const content = {
      'username': 'alice',
      'password': 'pw',
      'customFields': [
        {
          'id': 'custom:0b0b0b0b-0b0b-4b0b-8b0b-0b0b0b0b0b0b',
          'label': 'PIN',
          'type': 'concealed',
          'value': '1234',
        },
      ],
    };

    test('v4 maps exactly like v2', () {
      Map<String, Object?> saved(String schema) => newEntrySecretFromSubmission(
        _payload(schema: schema, label: 'Example', content: content),
        label: 'Example',
      ).toJson();
      expect(
        saved(submissionPayloadV4Schema),
        saved(submissionPayloadV2Schema),
      );
      final sparse = _payload(
        schema: submissionPayloadV4Schema,
        content: {'username': 'alice'},
      );
      expect(sparse.canCreateEntry, isFalse);
      expect(sparse.replacesSecret, isFalse);
    });

    test('v4 keeps any address as text but never as a website', () {
      for (final url in [
        'ssh://git.example.com',
        'mailto:ops@example.com',
        'android://hash@com.example',
        'javascript:alert(1)',
        'printer room 4 %zz',
      ]) {
        final secret = newEntrySecretFromSubmission(
          _payload(
            schema: submissionPayloadV4Schema,
            content: {...content, 'url': url},
          ),
          label: 'Example',
        );
        final credential = secret.content as CredentialSecretContent;
        expect(credential.url, url);
        expect(credential.urlDomain, isNull, reason: url);
        expect(submissionHost(url), isNull, reason: url);
      }
    });

    test('unknown schemas and MCP payloads are rejected', () {
      for (final schema in [
        '',
        'palladin.agent-submission-payload.v3',
        'palladin.agent-submission-payload.v5',
      ]) {
        expect(
          () => _payload(schema: schema, content: content),
          throwsA(
            isA<SubmissionException>().having(
              (error) => error.kind,
              'kind',
              SubmissionErrorKind.unverified,
            ),
          ),
          reason: schema,
        );
      }
    });
  });

  group('new Entry', () {
    test('builds a complete credential with the host as urlDomain', () {
      final secret = newEntrySecretFromSubmission(
        _payload(
          content: {
            'username': 'alice',
            'password': 'pw',
            'url': 'https://login.example.com/a',
          },
        ),
        label: '  Example ',
      );
      expect(secret.memberLabel, 'Example');
      final content = secret.content as CredentialSecretContent;
      expect(content.username, 'alice');
      expect(content.urlDomain, 'login.example.com');
    });

    test('never shares proposed custom fields with Agents', () {
      final secret = newEntrySecretFromSubmission(
        _payload(
          content: {
            'username': 'alice',
            'password': 'pw',
            'customFields': [
              {
                'id': 'custom:0b0b0b0b-0b0b-4b0b-8b0b-0b0b0b0b0b0b',
                'label': 'PIN',
                'type': 'concealed',
                'value': '1234',
              },
            ],
          },
        ),
        label: 'Example',
      );
      expect(
        secret.agentFieldAccess['custom:0b0b0b0b-0b0b-4b0b-8b0b-0b0b0b0b0b0b'],
        AgentFieldAccess.never,
      );
    });

    test('a sparse v2 proposal cannot become a new Entry', () {
      final payload = _payload(content: {'password': 'pw'});
      expect(payload.canCreateEntry, isFalse);
      expect(
        () => newEntrySecretFromSubmission(payload, label: 'Example'),
        throwsA(isA<SubmissionException>()),
      );
    });

    test('refuses a secret that is not NFC instead of altering it', () {
      expect(
        () => newEntrySecretFromSubmission(
          _payload(content: {'username': 'alice', 'password': 'café'}),
          label: 'Example',
        ),
        throwsA(
          isA<SubmissionException>().having(
            (error) => error.kind,
            'kind',
            SubmissionErrorKind.secretNotNfc,
          ),
        ),
      );
    });
  });

  group('update', () {
    final current = {
      'username': 'alice',
      'password': 'old',
      'url': 'https://example.com',
      'notes': 'keep',
      'fields': [
        {
          'id': 'existing',
          'label': 'Token',
          'type': 'text',
          'value': 'a',
          'agentVisible': false,
        },
      ],
    };

    SubmissionUpdate merge(
      SubmissionPayload payload, {
      SubmissionEntryType type = SubmissionEntryType.credential,
    }) => mergeSubmissionUpdate(
      payload: payload,
      currentType: type,
      currentLabel: 'Example',
      currentDescription: null,
      currentContent: current,
      currentPolicy: _policy(),
    );

    test('changes only the proposed fields', () {
      final merged = merge(_payload(content: {'password': 'new'}));
      expect(merged.content['password'], 'new');
      expect(merged.content['username'], 'alice');
      expect(merged.content['notes'], 'keep');
      expect(merged.label, 'Example');
      expect(
        merged.policy.fields['existing'],
        visibility.AgentFieldAccess.onGrantValue,
      );
    });

    test(
      'a new custom field is never shared, an existing one keeps access',
      () {
        final merged = merge(
          _payload(
            content: {
              'customFields': [
                {'id': 'custom:existing', 'type': 'text', 'value': 'b'},
                {
                  'id': 'custom:added',
                  'label': 'Added',
                  'type': 'text',
                  'value': 'c',
                },
              ],
            },
          ),
        );
        final fields = merged.content['fields'] as List;
        expect(fields.first['value'], 'b');
        expect(fields.first['label'], 'Token');
        expect(
          merged.policy.fields['added'],
          visibility.AgentFieldAccess.never,
        );
        expect(
          merged.policy.fields['existing'],
          visibility.AgentFieldAccess.onGrantValue,
        );
      },
    );

    test('only a web address changes the AutoFill domain', () {
      String? domain(String url) =>
          merge(_payload(content: {'url': url})).content['urlDomain']
              as String?;
      expect(domain('https://example.com/login'), 'example.com');
      expect(domain('example.com'), isNull);
      expect(domain('vnc://example.com'), isNull);
      expect(
        merge(_payload(content: {'password': 'new'})).content,
        isNot(contains('urlDomain')),
      );
    });

    test('refuses a proposal for another Entry type', () {
      expect(
        () => merge(_payload(entryType: 0, content: {'value': 'v'})),
        throwsA(
          isA<SubmissionException>().having(
            (error) => error.kind,
            'kind',
            SubmissionErrorKind.typeMismatch,
          ),
        ),
      );
    });

    test('applies an Agent-proposed rename', () {
      final merged = merge(_payload(label: 'Renamed', content: {}));
      expect(merged.label, 'Renamed');
    });
  });

  test('only http(s) URLs yield a website host', () {
    expect(submissionHost('https://www.example.com/x'), 'www.example.com');
    expect(submissionHost('javascript:alert(1)'), isNull);
    expect(submissionHost(null), isNull);
  });
}
