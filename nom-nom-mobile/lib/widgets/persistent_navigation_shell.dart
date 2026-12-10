import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'bottom_navigation_bar.dart';

/// The selected bottom-navigation destination, independent of covered routes.
class AssistantDestinationVisibility extends InheritedWidget {
  const AssistantDestinationVisibility({
    super.key,
    required this.visible,
    required super.child,
  });
  final ValueListenable<bool> visible;
  static ValueListenable<bool>? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<AssistantDestinationVisibility>()
      ?.visible;
  @override
  bool updateShouldNotify(AssistantDestinationVisibility oldWidget) =>
      visible != oldWidget.visible;
}

/// Keeps visited destinations mounted while retaining the current navigation bar.
class PersistentNavigationShell extends StatefulWidget {
  const PersistentNavigationShell({
    super.key,
    required this.directory,
    required this.groupBuilder,
    required this.assistantBuilder,
    required this.favouritesBuilder,
    required this.profileBuilder,
    required this.onDestinationChanged,
    this.selectionRequest,
  });

  final Widget directory;
  final WidgetBuilder groupBuilder;
  final WidgetBuilder assistantBuilder;
  final WidgetBuilder favouritesBuilder;
  final WidgetBuilder profileBuilder;
  final void Function(int previous, int next) onDestinationChanged;
  final ValueNotifier<int?>? selectionRequest;

  @override
  State<PersistentNavigationShell> createState() =>
      _PersistentNavigationShellState();
}

class _PersistentNavigationShellState extends State<PersistentNavigationShell> {
  int _destination = 0;
  final Set<int> _visited = {0};
  final _groupNavigator = GlobalKey<NavigatorState>();
  final ValueNotifier<bool> _assistantVisible = ValueNotifier(false);

  @override
  void initState() {
    super.initState();
    widget.selectionRequest?.addListener(_selectRequested);
  }

  @override
  void didUpdateWidget(covariant PersistentNavigationShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectionRequest != widget.selectionRequest) {
      oldWidget.selectionRequest?.removeListener(_selectRequested);
      widget.selectionRequest?.addListener(_selectRequested);
    }
  }

  @override
  void dispose() {
    widget.selectionRequest?.removeListener(_selectRequested);
    _assistantVisible.dispose();
    super.dispose();
  }

  void _selectRequested() {
    final request = widget.selectionRequest;
    final index = request?.value;
    if (index == null) return;
    request!.value = null;
    if (index >= 0 && index < 5) _select(index);
  }

  void _select(int index) {
    final next = index;
    final previous = _destination;
    if (next == previous) return;
    setState(() {
      _destination = next;
      _visited.add(next);
    });
    _assistantVisible.value = next == 2;
    widget.onDestinationChanged(previous, next);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: _destination == 0,
    onPopInvokedWithResult: (didPop, _) {
      if (didPop || _destination == 0) return;
      if (_destination == 1 &&
          (_groupNavigator.currentState?.canPop() ?? false)) {
        _groupNavigator.currentState!.maybePop();
      } else {
        _select(0);
      }
    },
    child: Scaffold(
      backgroundColor: AppTheme.background,
      body: IndexedStack(
        index: _destination,
        children: [
          KeyedSubtree(
            key: const ValueKey('directory'),
            child: widget.directory,
          ),
          KeyedSubtree(
            key: const ValueKey('group-dining'),
            child: _visited.contains(1)
                ? TickerMode(
                    enabled: _destination == 1,
                    child: Navigator(
                      key: _groupNavigator,
                      onGenerateRoute: (_) =>
                          MaterialPageRoute<void>(builder: widget.groupBuilder),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
          KeyedSubtree(
            key: const ValueKey('assistant'),
            child: _visited.contains(2)
                ? AssistantDestinationVisibility(
                    visible: _assistantVisible,
                    child: TickerMode(
                      enabled: _destination == 2,
                      child: Builder(builder: widget.assistantBuilder),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
          KeyedSubtree(
            key: const ValueKey('favourites'),
            child: _visited.contains(3)
                ? widget.favouritesBuilder(context)
                : const SizedBox.shrink(),
          ),
          KeyedSubtree(
            key: const ValueKey('profile'),
            child: _visited.contains(4)
                ? widget.profileBuilder(context)
                : const SizedBox.shrink(),
          ),
        ],
      ),
      bottomNavigationBar: AppBottomNavigation(
        selectedIndex: _destination,
        onSelected: _select,
      ),
    ),
  );
}
