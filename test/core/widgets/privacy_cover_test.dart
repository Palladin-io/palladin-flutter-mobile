import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/utils/app_auth_prompt.dart';
import 'package:mobile_palladin/core/widgets/privacy_cover.dart';

void main() {
  test(
    'inactive covers the app unless an in-app auth prompt is open',
    () async {
      expect(PrivacyCover.covers(AppLifecycleState.resumed), isFalse);
      expect(PrivacyCover.covers(AppLifecycleState.inactive), isTrue);

      final prompt = Completer<void>();
      final guarded = AppAuthPrompt.guard(() => prompt.future);
      expect(PrivacyCover.covers(AppLifecycleState.inactive), isFalse);
      // Leaving the app during the prompt must still mask the snapshot.
      expect(PrivacyCover.covers(AppLifecycleState.hidden), isTrue);
      expect(PrivacyCover.covers(AppLifecycleState.paused), isTrue);

      prompt.complete();
      await guarded;
      expect(PrivacyCover.covers(AppLifecycleState.inactive), isTrue);
    },
  );

  test('a failed prompt releases the hold', () async {
    await expectLater(
      AppAuthPrompt.guard<void>(() => Future.error(StateError('canceled'))),
      throwsStateError,
    );
    expect(PrivacyCover.covers(AppLifecycleState.inactive), isTrue);
  });
}
