import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/agents/domain/agent_pairing_metadata.dart';

/// Generated from the web panel's `pairing-metadata.ts` for the same inputs;
/// the CLI consumes both values, so clients must stay byte-identical.
const _webVectors = <(String, String?, String?, String)>[
  ('', null, null, 'PALLADIN_AGENT_SETUP_V1:eyJ2IjoxfQ'),
  ('   ', null, null, 'PALLADIN_AGENT_SETUP_V1:eyJ2IjoxfQ'),
  (
    'Build assistant',
    'Build assistant',
    'build-assistant',
    'PALLADIN_AGENT_SETUP_V1:eyJ2IjoxLCJ1c2VyUHJlZmVycmVkRGlzcGxheU5hbWUiOiJCdWlsZCBhc3Npc3RhbnQifQ',
  ),
  (
    '\u{141}agodny Borsuk',
    '\u{141}agodny Borsuk',
    'lagodny-borsuk',
    'PALLADIN_AGENT_SETUP_V1:eyJ2IjoxLCJ1c2VyUHJlZmVycmVkRGlzcGxheU5hbWUiOiLFgWFnb2RueSBCb3JzdWsifQ',
  ),
  (
    'Za\u{17c}\u{f3}\u{142}\u{107} g\u{119}\u{15b}l\u{105} ja\u{17a}\u{144} \u{1f680}',
    'Za\u{17c}\u{f3}\u{142}\u{107} g\u{119}\u{15b}l\u{105} ja\u{17a}\u{144} \u{1f680}',
    'zazolc-gesla-jazn',
    'PALLADIN_AGENT_SETUP_V1:eyJ2IjoxLCJ1c2VyUHJlZmVycmVkRGlzcGxheU5hbWUiOiJaYcW8w7PFgsSHIGfEmcWbbMSFIGphxbrFhCDwn5qAIn0',
  ),
  (
    'CON',
    'CON',
    'agent-con',
    'PALLADIN_AGENT_SETUP_V1:eyJ2IjoxLCJ1c2VyUHJlZmVycmVkRGlzcGxheU5hbWUiOiJDT04ifQ',
  ),
  (
    '  Caf\u{e9}\u{301} "quoted" \\ back  ',
    'Caf\u{e9}\u{301} "quoted" \\ back',
    'cafe-quoted-back',
    'PALLADIN_AGENT_SETUP_V1:eyJ2IjoxLCJ1c2VyUHJlZmVycmVkRGlzcGxheU5hbWUiOiJDYWbDqcyBIFwicXVvdGVkXCIgXFwgYmFjayJ9',
  ),
  (
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
    null,
    null,
    'PALLADIN_AGENT_SETUP_V1:eyJ2IjoxfQ',
  ),
  (
    '\u{ff26}\u{ff55}\u{ff4c}\u{ff4c}\u{ff57}\u{ff49}\u{ff44}\u{ff54}\u{ff48} \u{fb01}',
    '\u{ff26}\u{ff55}\u{ff4c}\u{ff4c}\u{ff57}\u{ff49}\u{ff44}\u{ff54}\u{ff48} \u{fb01}',
    'fullwidth-fi',
    'PALLADIN_AGENT_SETUP_V1:eyJ2IjoxLCJ1c2VyUHJlZmVycmVkRGlzcGxheU5hbWUiOiLvvKbvvZXvvYzvvYzvvZfvvYnvvYTvvZTvvYgg76yBIn0',
  ),
  ('bad\u{200b}name', null, null, 'PALLADIN_AGENT_SETUP_V1:eyJ2IjoxfQ'),
  (
    '\u{65e5}\u{672c}\u{8a9e}',
    '\u{65e5}\u{672c}\u{8a9e}',
    null,
    'PALLADIN_AGENT_SETUP_V1:eyJ2IjoxLCJ1c2VyUHJlZmVycmVkRGlzcGxheU5hbWUiOiLml6XmnKzoqp4ifQ',
  ),
];

void main() {
  for (final (input, normalized, profileId, descriptor) in _webVectors) {
    test('matches web metadata for "$input"', () {
      expect(AgentPairingMetadata.normalize(input), normalized);
      expect(AgentPairingMetadata.profileId(normalized ?? ''), profileId);
      expect(AgentPairingMetadata.setupDescriptor(input), descriptor);
    });
  }

  test('omits --host only for the production API', () {
    expect(
      AgentPairingMetadata.pairCommand(
        displayName: 'Build assistant',
        apiBaseUrl: 'https://api.palladin.io',
      ),
      'palladin pair-agent --id build-assistant --setup-descriptor '
      '${AgentPairingMetadata.setupDescriptor('Build assistant')}',
    );
    expect(
      AgentPairingMetadata.pairCommand(
        displayName: 'Build assistant',
        apiBaseUrl: 'https://api.stage.palladin.io/',
      ),
      contains('--host https://api.stage.palladin.io '),
    );
    expect(
      AgentPairingMetadata.pairingHost('http://10.0.2.2:5000'),
      'http://127.0.0.1:5000',
    );
    expect(
      AgentPairingMetadata.pairCommand(
        displayName: '日本語',
        apiBaseUrl: 'https://api.palladin.io',
      ),
      isNull,
    );
  });
}
