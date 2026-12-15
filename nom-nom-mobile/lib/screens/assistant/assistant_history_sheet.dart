import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';

import '../../models/assistant_models.dart';
import '../../theme/app_theme.dart';
import '../../widgets/nom_nom_empty_state.dart';
import '../../widgets/nom_nom_mascot.dart';
import '../../widgets/nom_nom_page_header.dart';
import 'assistant_controller.dart';

const _destructiveRed = Color(0xFFBA4E49);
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
    final title = await showDialog<String>(
      context: context,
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
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => _HistoryDialog(
        title: 'Delete chat?',
        content: Text(
          'This conversation will be deleted.',
          style: AppTheme.splashDescription.copyWith(
            fontSize: 14,
            height: 1.55,
          ),
        ),
        confirm: 'Delete',
        destructive: true,
        onConfirm: () => Navigator.pop(dialogContext, true),
      ),
    );
    if (!_current(request)) return;
    if (confirmed != true) {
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
            const NomNomPageHeader(
              title: 'Chat History',
              subtitle: 'Revisit your previous conversations.',
            ),
            const SizedBox(height: 12),
            Expanded(child: _content(valid)),
          ],
        ),
      ),
    ),
  );

  Widget _content(bool valid) {
    if (!valid) {
      return const Center(
        child: Text('Please sign in to view chat history.', style: _note),
      );
    }
    if (loading) {
      return const Center(
        child: CircularProgressIndicator(color: AppTheme.brown),
      );
    }
    if (error != null && widget.controller.sessions.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(error!, textAlign: TextAlign.center, style: _note),
              TextButton(
                onPressed: pageError ? _loadMore : _load,
                style: TextButton.styleFrom(foregroundColor: AppTheme.brown),
                child: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }
    final sessions = widget.controller.sessions;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (error != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                Expanded(child: Text(error!, style: _note)),
                TextButton(
                  onPressed: busy ? null : (pageError ? _loadMore : _load),
                  style: TextButton.styleFrom(foregroundColor: AppTheme.brown),
                  child: const Text('Retry'),
                ),
              ],
            ),
          ),
        if (busy)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 20),
            child: Text('Please wait...', style: _note),
          ),
        Expanded(
          child: sessions.isEmpty
              ? const Center(
                  child: SingleChildScrollView(
                    child: NomNomEmptyState(
                      mascot: NomNomChatHistoryMascot(size: 92),
                      title: 'No conversations yet',
                      message:
                          'Your conversations with Nom Nom will appear here '
                          'once you start chatting.',
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                  children: _listItems(sessions),
                ),
        ),
      ],
    );
  }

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
                      color: _destructiveRed,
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

/// Rename and Delete dialogs, styled like the Log out confirmation dialog.
class _HistoryDialog extends StatelessWidget {
  const _HistoryDialog({
    required this.title,
    required this.content,
    required this.confirm,
    required this.onConfirm,
    this.destructive = false,
  });
  final String title;
  final Widget content;
  final String confirm;
  final VoidCallback onConfirm;
  final bool destructive;
  @override
  Widget build(BuildContext context) => Dialog(
    backgroundColor: Colors.white,
    surfaceTintColor: Colors.transparent,
    insetPadding: const EdgeInsets.symmetric(horizontal: 28),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: AppTheme.brandName.copyWith(
              fontSize: 30,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 18),
          SizedBox(width: double.infinity, child: content),
          const SizedBox(height: 28),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 48,
                  child: OutlinedButton(
                    onPressed: () => Navigator.pop(context),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppTheme.darkText,
                      side: const BorderSide(color: _warmBorder),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      textStyle: AppTheme.primaryButtonLabel.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    child: const Text('Cancel'),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: SizedBox(
                  height: 48,
                  child: FilledButton(
                    onPressed: onConfirm,
                    style: FilledButton.styleFrom(
                      backgroundColor: destructive
                          ? _destructiveRed
                          : AppTheme.brown,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      textStyle: AppTheme.primaryButtonLabel.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    child: Text(confirm),
                  ),
                ),
              ),
            ],
          ),
        ],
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
  Widget build(BuildContext context) => _HistoryDialog(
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
              ),
            )
          : const Text('Please sign in to rename this chat.'),
    ),
    confirm: 'Save',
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