import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import '../../models/assistant_models.dart';
import '../../theme/app_theme.dart';
import '../../widgets/nom_nom_confirmation_dialog.dart';
import '../../widgets/nom_nom_empty_state.dart';
import '../../widgets/nom_nom_mascot.dart';
import '../../widgets/nom_nom_page_header.dart';
import '../../widgets/scrolling_page.dart';
import 'assistant_controller.dart';

const _warmBorder = Color(0xFFE5E0DA);

/// Chat History as a full-screen page over the AI Guide. Choosing a
/// conversation resumes it and closes the page; Back closes the page and
/// leaves the current conversation untouched.
class AssistantHistoryScreen extends StatefulWidget {
  const AssistantHistoryScreen({
    super.key,
    required this.controller,
    required this.sessionValid,
    required this.onChanged,
    this.now,
  });
  final AssistantController controller;
  final ValueListenable<bool> sessionValid;
  final VoidCallback onChanged;

  /// Test seam for the Today and Yesterday headings.
  final DateTime Function()? now;
  @override
  State<AssistantHistoryScreen> createState() => _AssistantHistoryScreenState();
}

class _AssistantHistoryScreenState extends State<AssistantHistoryScreen> {
  bool loading = true;
  bool busy = false;
  String? error;
  bool pageError = false;
  int generation = 0;
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    generation++;
    super.dispose();
  }

  bool _current(int value) =>
      mounted && widget.sessionValid.value && generation == value;
  Future<void> _load() async {
    final request = ++generation;
    setState(() {
      loading = true;
      error = null;
      pageError = false;
    });
    try {
      await widget.controller.refreshSessions();
    } catch (_) {
      if (_current(request)) {
        error = 'Unable to load chat history. Please try again.';
      }
    } finally {
      if (_current(request)) setState(() => loading = false);
    }
  }

  Future<void> _loadMore() async {
    if (busy ||
        widget.controller.isLoadingMoreSessions ||
        !widget.sessionValid.value) {
      return;
    }
    final request = generation;
    setState(() {
      busy = true;
      error = null;
      pageError = false;
    });
    try {
      await widget.controller.loadMoreSessions();
    } catch (_) {
      if (_current(request)) {
        error = 'Unable to load more conversations. Please try again.';
        pageError = true;
      }
    } finally {
      if (_current(request)) setState(() => busy = false);
    }
  }

  Future<void> _rename(AssistantSessionSummary session) async {
    if (busy || !widget.sessionValid.value) return;
    final request = generation;
    setState(() {
      busy = true;
      error = null;
      pageError = false;
    });
    final title = await showNomNomDialog<String>(
      context,
      builder: (_) => _RenameDialog(
        initialTitle: session.title ?? '',
        sessionValid: widget.sessionValid,
      ),
    );
    if (!_current(request)) return;
    if (title == null) {
      setState(() => busy = false);
      return;
    }
    try {
      final updated = await widget.controller.renameChat(
        session.sessionId,
        title,
      );
      if (_current(request)) {
        if (updated) {
          widget.onChanged();
        } else {
          error = 'Unable to rename this chat. Please try again.';
        }
      }
    } catch (_) {
      if (_current(request)) {
        error = 'Unable to rename this chat. Please try again.';
      }
    } finally {
      if (_current(request)) setState(() => busy = false);
    }
  }

  Future<void> _delete(AssistantSessionSummary session) async {
    if (busy || !widget.sessionValid.value) return;
    final request = generation;
    setState(() {
      busy = true;
      error = null;
      pageError = false;
    });
    final confirmed = await showNomNomConfirmationDialog(
      context,
      title: 'Delete chat?',
      description: 'This conversation will be deleted.',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (!_current(request)) return;
    if (!confirmed) {
      setState(() => busy = false);
      return;
    }
    try {
      await widget.controller.deleteChat(session.sessionId);
      if (_current(request)) widget.onChanged();
    } catch (_) {
      if (_current(request)) {
        error = 'Unable to delete this chat. Please try again.';
      }
    } finally {
      if (_current(request)) setState(() => busy = false);
    }
  }

  Future<void> _open(AssistantSessionSummary session) async {
    if (busy) return;
    final request = generation;
    setState(() {
      busy = true;
      error = null;
      pageError = false;
    });
    try {
      await widget.controller.resume(session.sessionId);
      if (mounted && _current(request)) {
        widget.onChanged();
        Navigator.pop(context);
      }
    } catch (_) {
      if (_current(request)) {
        error = 'Unable to open this chat. Please try again.';
      }
    } finally {
      if (_current(request)) setState(() => busy = false);
    }
  }

  static const _months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  String _day(DateTime time) {
    final value = time.toLocal();
    final now = (widget.now ?? DateTime.now)().toLocal();
    final day = DateTime(value.year, value.month, value.day);
    final today = DateTime(now.year, now.month, now.day);
    final difference = today.difference(day).inDays;
    if (difference == 0) return 'Today';
    if (difference == 1) return 'Yesterday';
    return '${value.day} ${_months[value.month - 1]} ${value.year}';
  }

  String _time(DateTime time) {
    final value = time.toLocal();
    return '${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}';
  }

  static const _note = TextStyle(
    fontFamily: AppTheme.poppinsFont,
    fontSize: 12,
    color: AppTheme.mutedText,
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: AppTheme.background,
    body: SafeArea(
      child: ValueListenableBuilder<bool>(
        valueListenable: widget.sessionValid,
        builder: (context, valid, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: ScrollingPage(
                header: const Padding(
                  padding: EdgeInsets.only(bottom: 12),
                  child: NomNomPageHeader.list(
                    title: 'Chat History',
                    subtitle: 'Revisit your previous conversations.',
                  ),
                ),
                sliver: _content(valid),
              ),
            ),
            if (valid && !loading && !_loadFailed) ..._status(),
          ],
        ),
      ),
    ),
  );

  /// Nothing could be loaded, so the page shows only the error.
  bool get _loadFailed => error != null && widget.controller.sessions.isEmpty;

  Widget _content(bool valid) {
    if (!valid) {
      return const SliverCentered(
        child: Text('Please sign in to view chat history.', style: _note),
      );
    }
    if (loading) {
      return const SliverCentered(
        child: CircularProgressIndicator(color: AppTheme.brown),
      );
    }
    if (_loadFailed) {
      return SliverCentered(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(error!, textAlign: TextAlign.center, style: _note),
              TextButton(
                onPressed: pageError ? _loadMore : _load,
                style: TextButton.styleFrom(foregroundColor: AppTheme.brown),
                child: const Text('Try again'),
              ),
            ],
          ),
        ),
      );
    }
    final sessions = widget.controller.sessions;
    if (sessions.isEmpty) {
      return const SliverCentered(
        child: NomNomEmptyState(
          mascot: NomNomChatHistoryMascot(size: 92),
          title: 'No conversations yet',
          message:
              'Your conversations with Nom Nom will appear here '
              'once you start chatting.',
        ),
      );
    }
    return SliverPaddedList(
      padding: const EdgeInsets.fromLTRB(24, 4, 24, 24),
      children: _listItems(sessions),
    );
  }

  /// Below the list rather than above it, where it could be scrolled out of
  /// sight.
  List<Widget> _status() => [
    if (error != null)
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Row(
          children: [
            Expanded(child: Text(error!, style: _note)),
            TextButton(
              onPressed: busy ? null : (pageError ? _loadMore : _load),
              style: TextButton.styleFrom(foregroundColor: AppTheme.brown),
              child: const Text('Try again'),
            ),
          ],
        ),
      ),
    if (busy)
      const Padding(
        padding: EdgeInsets.symmetric(horizontal: 24, vertical: 8),
        child: Text('Please wait...', style: _note),
      ),
  ];

  /// Conversations in their existing order, with a heading whenever the day
  /// changes.
  List<Widget> _listItems(List<AssistantSessionSummary> sessions) {
    final items = <Widget>[];
    String? lastDay;
    for (var index = 0; index < sessions.length; index++) {
      final session = sessions[index];
      final day = _day(session.updatedAt);
      if (day != lastDay) {
        items.add(
          Padding(
            padding: EdgeInsets.only(top: lastDay == null ? 4 : 16, bottom: 8),
            child: Text(
              day,
              style: const TextStyle(
                fontFamily: AppTheme.poppinsFont,
                fontSize: 12,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.3,
                color: AppTheme.mutedText,
              ),
            ),
          ),
        );
        lastDay = day;
      } else {
        items.add(const SizedBox(height: 10));
      }
      items.add(
        _ConversationCard(
          title: session.title?.trim().isNotEmpty == true
              ? session.title!
              : 'Chat ${sessions.length - index}',
          time: _time(session.updatedAt),
          busy: busy,
          onOpen: () => _open(session),
          onRename: () => _rename(session),
          onDelete: () => _delete(session),
        ),
      );
    }
    if (widget.controller.nextSessionCursor != null) {
      items.add(
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Center(
            child: TextButton(
              onPressed: busy ? null : _loadMore,
              child: Text(
                busy && widget.controller.isLoadingMoreSessions
                    ? 'Loading...'
                    : 'Load More Conversations',
                style: const TextStyle(
                  fontFamily: AppTheme.poppinsFont,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.brown,
                ),
              ),
            ),
          ),
        ),
      );
    }
    return items;
  }
}

enum _ChatAction { rename, delete }

class _ConversationCard extends StatelessWidget {
  const _ConversationCard({
    required this.title,
    required this.time,
    required this.busy,
    required this.onOpen,
    required this.onRename,
    required this.onDelete,
  });

  final String title;
  final String time;
  final bool busy;
  final VoidCallback onOpen;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: const BorderSide(color: _warmBorder),
    ),
    child: InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: busy ? null : onOpen,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 4, 12),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: const Color(0xFFFFF3D6),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(
                Icons.chat_bubble_outline_rounded,
                size: 20,
                color: AppTheme.brown,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: AppTheme.poppinsFont,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.darkText,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    time,
                    style: const TextStyle(
                      fontFamily: AppTheme.poppinsFont,
                      fontSize: 11,
                      color: AppTheme.mutedText,
                    ),
                  ),
                ],
              ),
            ),
            PopupMenuButton<_ChatAction>(
              tooltip: 'Chat options',
              enabled: !busy,
              style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
              icon: Icon(
                Icons.more_vert_rounded,
                color: busy ? const Color(0xFFC7B8AE) : AppTheme.brown,
              ),
              color: Colors.white,
              surfaceTintColor: Colors.transparent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: const BorderSide(color: _warmBorder),
              ),
              onSelected: (action) => switch (action) {
                _ChatAction.rename => onRename(),
                _ChatAction.delete => onDelete(),
              },
              itemBuilder: (_) => const [
                PopupMenuItem(
                  value: _ChatAction.rename,
                  child: Text(
                    'Rename',
                    style: TextStyle(
                      fontFamily: AppTheme.poppinsFont,
                      fontSize: 14,
                      color: AppTheme.darkText,
                    ),
                  ),
                ),
                PopupMenuItem(
                  value: _ChatAction.delete,
                  child: Text(
                    'Delete',
                    style: TextStyle(
                      fontFamily: AppTheme.poppinsFont,
                      fontSize: 14,
                      color: NomNomConfirmationDialog.destructiveRed,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.initialTitle, required this.sessionValid});
  final String initialTitle;
  final ValueListenable<bool> sessionValid;
  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  String? _error;
  late final TextEditingController text = TextEditingController(
    text: widget.initialTitle,
  );
  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => NomNomConfirmationDialog(
    title: 'Rename chat?',
    content: ValueListenableBuilder<bool>(
      valueListenable: widget.sessionValid,
      builder: (context, valid, _) => valid
          ? TextField(
              controller: text,
              maxLength: 60,
              autofocus: true,
              decoration: InputDecoration(
                hintText: 'Chat title',
                errorText: _error,
                focusedBorder: const UnderlineInputBorder(
                  borderSide: BorderSide(color: AppTheme.brown, width: 2),
                ),
                errorBorder: const UnderlineInputBorder(
                  borderSide: BorderSide(color: AppTheme.error),
                ),
                focusedErrorBorder: const UnderlineInputBorder(
                  borderSide: BorderSide(color: AppTheme.error, width: 2),
                ),
              ),
            )
          : const Text(
              'Please sign in to rename this chat.',
              style: NomNomConfirmationDialog.descriptionStyle,
            ),
    ),
    confirmLabel: 'Save',
    onConfirm: () {
      final value = text.text.trim();
      if (!widget.sessionValid.value) return;
      if (value.isEmpty || value.length > 60) {
        setState(() => _error = 'Enter a title of up to 60 characters.');
        return;
      }
      Navigator.pop(context, value);
    },
  );
}
