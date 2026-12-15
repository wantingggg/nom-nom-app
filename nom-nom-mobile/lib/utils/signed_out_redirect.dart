import 'package:flutter/material.dart';

import '../screens/splash_screen.dart';

/// Returns the app to Splash after Log Out or Account Deletion, exactly once.
///
/// Several places react to the same sign-out: Home's auth state listener, and
/// Profile once Log Out or Delete Account finishes. Each asks for the
/// redirect; only the first one navigates. A request is ignored when:
/// - the caller's route has already been removed, so it comes from a screen
///   that is going away (a stale callback), or
/// - the Splash route opened by an earlier request is still the current
///   screen (an overlapping or repeated request).
///
/// Callers pass their own route, captured in `didChangeDependencies`, so no
/// inherited widget is looked up from an asynchronous callback.
class SignedOutRedirect {
  SignedOutRedirect._();

  static Route<void>? _splashRoute;

  /// Builds the screen shown after sign-out. Replaced only in tests.
  @visibleForTesting
  static WidgetBuilder splashBuilder = (_) => const SplashScreen();

  /// Forgets the last redirect. Tests only.
  @visibleForTesting
  static void reset() {
    _splashRoute = null;
    splashBuilder = (_) => const SplashScreen();
  }

  /// Opens Splash on [navigator] and removes every other route, unless the
  /// request is stale or a redirect is already showing. Returns whether it
  /// navigated.
  ///
  /// [navigator] is only called once the request is known not to be stale,
  /// so a screen that is being removed never looks up its ancestors.
  static bool go(
    NavigatorState Function() navigator, {
    required Route<dynamic>? from,
  }) {
    if (from != null && !from.isActive) return false;
    final previous = _splashRoute;
    if (previous != null && previous.isActive && previous.isCurrent) {
      return false;
    }
    final route = MaterialPageRoute<void>(
      builder: splashBuilder,
      settings: const RouteSettings(name: 'signed-out-splash'),
    );
    final nav = navigator();
    if (!nav.mounted) return false;
    _splashRoute = route;
    nav.pushAndRemoveUntil(route, (_) => false);
    return true;
  }
}
