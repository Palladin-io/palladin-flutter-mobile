import plistlib
import re
import unittest
from pathlib import Path

IOS = Path(__file__).resolve().parents[2] / 'ios'
APP_DEFAULT = '$(AppIdentifierPrefix)$(PRODUCT_BUNDLE_IDENTIFIER)'
SECRET_KEY = '$(AppIdentifierPrefix)$(PALLADIN_SECRET_KEY_KEYCHAIN_GROUP)'
PROVIDER_KEY = '$(AppIdentifierPrefix)$(PALLADIN_PROVIDER_KEY_KEYCHAIN_GROUP)'


def keychain_groups(path):
    with (IOS / path).open('rb') as source:
        return plistlib.load(source)['keychain-access-groups']


class IOSSecretKeyKeychainGroupTest(unittest.TestCase):
    def test_entitlements_share_only_the_dedicated_groups(self):
        # The first entry stays each target's own default group, so items
        # written without an explicit group never land in the shared group.
        self.assertEqual(keychain_groups('Runner/Runner.entitlements'), [APP_DEFAULT, SECRET_KEY, PROVIDER_KEY])
        # In the extension APP_DEFAULT expands to its own bundle identifier,
        # never the app's general group.
        self.assertEqual(
            keychain_groups('CredentialProvider/CredentialProvider.entitlements'),
            [APP_DEFAULT, SECRET_KEY, PROVIDER_KEY])

    def test_every_flavor_configuration_uses_its_own_secret_key_group(self):
        project = (IOS / 'Runner.xcodeproj/project.pbxproj').read_text()
        configured = 0
        for settings in re.findall(r'buildSettings = \{(.*?)\n\t\t\t\};', project, re.S):
            group = re.search(r'PALLADIN_SECRET_KEY_KEYCHAIN_GROUP = ([^;]+);', settings)
            provider = re.search(r'PALLADIN_PROVIDER_KEY_KEYCHAIN_GROUP = ([^;]+);', settings)
            app_group = re.search(r'APP_GROUP_IDENTIFIER = group\.([^;]+);', settings)
            if not app_group:
                self.assertIsNone(group)
                self.assertIsNone(provider)
                continue
            bundle = re.search(r'PRODUCT_BUNDLE_IDENTIFIER = ([^;]+);', settings).group(1)
            self.assertEqual(bundle.removesuffix('.CredentialProvider'), app_group.group(1))
            self.assertEqual(group.group(1), app_group.group(1) + '.secret-key')
            self.assertEqual(provider.group(1), app_group.group(1) + '.provider-key')
            configured += 1
        self.assertEqual(configured, 18)


if __name__ == '__main__':
    unittest.main()
