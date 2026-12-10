import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../services/group_dining_service.dart';

// On web, inactive can mean the browser lost focus while the page is visible.
bool assistantLifecycleIsForeground(
  AppLifecycleState? state, {
  bool isWeb = kIsWeb,
}) =>
    state == null ||
    state == AppLifecycleState.resumed ||
    (isWeb && state == AppLifecycleState.inactive);

/// Owns Assistant watch activity for one authenticated screen session.
class AssistantGroupActivity extends ValueNotifier<bool>
    with WidgetsBindingObserver {
  AssistantGroupActivity(this._service) : super(false) {
    WidgetsBinding.instance.addObserver(this);
    _foreground = assistantLifecycleIsForeground(
      WidgetsBinding.instance.lifecycleState,
    );
    try {
      final uid = _service.uid;
      _accountSubscription = _service.accountChanges.listen(
        (current) {
          if (current != uid) {
            _sessionValid = false;
            _sync();
          }
        },
        onError: (_) {
          _sessionValid = false;
          _sync();
        },
      );
    } catch (_) {
      // The personal Assistant may still be usable without group access.
    }
  }

  final GroupDiningService _service;
  StreamSubscription<String?>? _accountSubscription;
  ValueListenable<bool>? _destination;
  bool _foreground = true;
  bool _sessionValid = true;

  void setDestination(ValueListenable<bool>? destination) {
    if (_destination != destination) {
      _destination?.removeListener(_sync);
      _destination = destination;
      _destination?.addListener(_sync);
    }
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = assistantLifecycleIsForeground(state);
    _sync();
  }

  void _sync() {
    final active =
        _foreground && _sessionValid && (_destination?.value ?? true);
    if (value == active) return;
    value = active;
    if (!active) _service.suspendAssistantWatches();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _destination?.removeListener(_sync);
    _accountSubscription?.cancel();
    _service.suspendAssistantWatches();
    super.dispose();
  }
}
