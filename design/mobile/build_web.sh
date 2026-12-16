#!/usr/bin/env bash
# Builds the offline mobile preview for the browser. The Rust crypto core has
# no browser loader, so the build runs in a staging copy whose
# pubspec_overrides.yaml points palladin_crypto at a copy with a web-safe
# entry file. The preview never calls the core on the web; the app, its
# native builds and the checked-in resolution are untouched.
set -euo pipefail
cd "$(dirname "$0")/../.."
root="$PWD"
stage="$root/build/mobile-preview-src"
crypto=$(python3 -c "import json;d=json.load(open('.dart_tool/package_config.json'));print([p['rootUri'] for p in d['packages'] if p['name']=='palladin_crypto'][0].removeprefix('file://'))")
rm -rf "$stage"
mkdir -p "$stage/.preview"
rsync -a --exclude build --exclude .dart_tool --exclude ios --exclude android \
  --exclude macos --exclude windows --exclude linux --exclude test --exclude .git \
  ./ "$stage/"
rsync -a --exclude rust/target "$crypto/" "$stage/.preview/palladin_crypto/"
cp design/mobile/palladin_crypto_web.dart.txt \
  "$stage/.preview/palladin_crypto/lib/palladin_crypto.dart"
cat > "$stage/pubspec_overrides.yaml" <<YAML
dependency_overrides:
  palladin_crypto:
    path: .preview/palladin_crypto
YAML
cd "$stage"
flutter pub get --offline >/dev/null
flutter build web --no-pub -t design/mobile/main.dart --output "$root/build/mobile-preview"
