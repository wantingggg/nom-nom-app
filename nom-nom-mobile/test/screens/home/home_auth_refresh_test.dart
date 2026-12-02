import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/screens/home/home_search_coordinator.dart';

void main() {
  test('no signed-in user skips profile refresh', () async {
    final guard = HomeAuthSessionGuard(null);
    var reads = 0;
    await runGuardedHomePreferenceRefresh<int>(
      guard: guard,
      currentUid: () => null,
      canApply: () => true,
      load: () async {
        reads++;
        return 1;
      },
      apply: (_) async {},
      onError: (_) => fail('Unexpected error'),
    );
    expect(reads, 0);
  });

  test(
    'logout during pending refresh discards the result and related search',
    () async {
      String? uid = 'first';
      final guard = HomeAuthSessionGuard(uid);
      final loading = Completer<int>();
      var applied = false;
      var errorShown = false;
      final pending = runGuardedHomePreferenceRefresh<int>(
        guard: guard,
        currentUid: () => uid,
        canApply: () => true,
        load: () => loading.future,
        apply: (_) async {
          applied = true;
        },
        onError: (_) {
          errorShown = true;
        },
      );
      uid = null;
      guard.update(uid);
      loading.completeError(StateError('signed out'));
      await pending;
      expect(applied, isFalse);
      expect(errorShown, isFalse);
      final search = HomeSearchCoordinator<List<String>>();
      final request = search.begin();
      search.invalidate();
      expect(
        search.completeSuccess(request, ['old result'], isEmpty: false),
        isFalse,
      );
      expect(search.completeFailure(request), isFalse);
    },
  );

  test(
    'account change and same-account sign-in invalidate previous sessions',
    () async {
      for (final next in ['other', 'first']) {
        String? uid = 'first';
        final guard = HomeAuthSessionGuard(uid);
        final pendingLoad = Completer<int>();
        var applied = false;
        var errorShown = false;
        final pending = runGuardedHomePreferenceRefresh<int>(
          guard: guard,
          currentUid: () => uid,
          canApply: () => true,
          load: () => pendingLoad.future,
          apply: (_) async {
            applied = true;
          },
          onError: (_) {
            errorShown = true;
          },
        );
        uid = null;
        guard.update(uid);
        uid = next;
        guard.update(uid);
        pendingLoad.complete(1);
        await pending;
        expect(applied, isFalse);
        expect(errorShown, isFalse);
        expect(guard.capture(uid), isNotNull);
      }
    },
  );

  test(
    'authenticated refresh failure is reported, but navigation away suppresses it',
    () async {
      final guard = HomeAuthSessionGuard('member');
      var visible = true;
      var errors = 0;
      Future<void> run() => runGuardedHomePreferenceRefresh<int>(
        guard: guard,
        currentUid: () => 'member',
        canApply: () => visible,
        load: () async => throw StateError('profile read failed'),
        apply: (_) async {},
        onError: (_) {
          errors++;
        },
      );
      await run();
      expect(errors, 1);
      final pendingLoad = Completer<int>();
      final pending = runGuardedHomePreferenceRefresh<int>(
        guard: guard,
        currentUid: () => 'member',
        canApply: () => visible,
        load: () => pendingLoad.future,
        apply: (_) async {},
        onError: (_) {
          errors++;
        },
      );
      visible = false;
      pendingLoad.completeError(StateError('late failure'));
      await pending;
      expect(errors, 1);
    },
  );
}
