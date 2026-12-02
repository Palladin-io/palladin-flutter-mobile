import sys
import unittest
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from verify_ios_ipa import validate_entries

HOST = [
    'Payload/Runner.app/Runner',
    'Payload/Runner.app/Frameworks/App.framework/App',
    'Payload/Runner.app/Frameworks/Flutter.framework/Flutter',
    'Payload/Runner.app/Frameworks/objective_c.framework/objective_c',
    'Payload/Runner.app/PlugIns/CredentialProvider.appex/CredentialProvider',
    'Payload/Runner.app/PlugIns/CredentialProvider.appex/Info.plist',
    'Payload/Runner.app/PlugIns/CredentialProvider.appex/en.lproj/Localizable.strings',
]


class IpaLayoutTest(unittest.TestCase):
    def test_accepts_extension_without_frameworks(self):
        validate_entries(HOST)

    def test_rejects_extension_frameworks_directory(self):
        with self.assertRaisesRegex(ValueError, 'Frameworks directory'):
            validate_entries(HOST + ['Payload/Runner.app/PlugIns/CredentialProvider.appex/Frameworks/Flutter.framework/Flutter'])

    def test_rejects_nested_bundle_elsewhere_in_extension(self):
        with self.assertRaisesRegex(ValueError, 'nested bundle'):
            validate_entries(HOST + ['Payload/Runner.app/PlugIns/CredentialProvider.appex/Lib/X.framework/X'])

    def test_requires_host_flutter_runtime(self):
        with self.assertRaisesRegex(ValueError, 'App.framework'):
            validate_entries([n for n in HOST if 'App.framework' not in n])


if __name__ == '__main__':
    unittest.main()
