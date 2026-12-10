import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';

import '../../models/assistant_models.dart';
import '../../theme/app_theme.dart';
import 'assistant_controller.dart';

class AssistantHistorySheet extends StatefulWidget {
  const AssistantHistorySheet({
    super.key,
    required this.controller,
    required this.sessionValid,
    required this.onChanged,
  });
  final AssistantController controller;
  final ValueListenable<bool> sessionValid;
  final VoidCallback onChanged;
  @override
  State<AssistantHistorySheet> createState() => _AssistantHistorySheetState();
}

class _AssistantHistorySheetState extends State<AssistantHistorySheet> {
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
        content: const Text(
          'This conversation will be deleted.',
          style: TextStyle(
            fontFamily: AppTheme.poppinsFont,
            fontSize: 12,
            color: AppTheme.mutedText,
          ),
        ),
        confirm: 'Delete',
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

  String _date(DateTime time) {
    final value = time.toLocal();
    return '${value.day}/${value.month}/${value.year} ${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: widget.sessionValid,
    builder: (context, valid, _) => SafeArea(
      child: SizedBox(
        height: 390,
        child: Column(
          children: [
            const Text(
              'Chat History',
              style: TextStyle(
                fontFamily: AppTheme.displayFont,
                fontSize: 22,
                color: AppTheme.darkText,
              ),
            ),
            const SizedBox(height: 8),
            if (!valid)
              const Expanded(
                child: Center(
                  child: Text('Please sign in to view chat history.'),
                ),
              )
            else if (loading)
              const Expanded(
                child: Center(
                  child: CircularProgressIndicator(color: AppTheme.brown),
                ),
              )
            else if (error != null && widget.controller.sessions.isEmpty)
              Expanded(
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(error!),
                      TextButton(
                        onPressed: pageError ? _loadMore : _load,
                        child: const Text('Retry'),
                      ),
                    ],
                  ),
                ),
              )
            else ...[
              if (error != null)
                Row(
                  children: [
                    Expanded(child: Text(error!)),
                    TextButton(
                      onPressed: busy ? null : (pageError ? _loadMore : _load),
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              if (busy)
                const Text(
                  'Please wait...',
                  style: TextStyle(
                    fontFamily: AppTheme.poppinsFont,
                    fontSize: 12,
                    color: AppTheme.mutedText,
                  ),
                ),
              Expanded(
                child: widget.controller.sessions.isEmpty
                    ? const Center(child: Text('No chats yet.'))
                    : ListView.builder(
                        itemCount: widget.controller.sessions.length,
                        itemBuilder: (_, index) {
                          final session = widget.controller.sessions[index];
                          return ListTile(
                            leading: const Icon(
                              Icons.chat_bubble_outline_rounded,
                            ),
                            title: Text(
                              session.title?.trim().isNotEmpty == true
                                  ? session.title!
                                  : 'Chat ${widget.controller.sessions.length - index}',
                            ),
                            subtitle: Text(_date(session.updatedAt)),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: 'Rename chat',
                                  onPressed: busy
                                      ? null
                                      : () => _rename(session),
                                  icon: const Icon(Icons.edit_outlined),
                                ),
                                IconButton(
                                  tooltip: 'Delete chat',
                                  onPressed: busy
                                      ? null
                                      : () => _delete(session),
                                  icon: const Icon(
                                    Icons.delete_outline_rounded,
                                  ),
                                ),
                              ],
                            ),
                            onTap: busy ? null : () => _open(session),
                          );
                        },
                      ),
              ),
              if (widget.controller.nextSessionCursor != null)
                TextButton(
                  onPressed: busy ? null : _loadMore,
                  child: Text(
                    busy && widget.controller.isLoadingMoreSessions
                        ? 'Loading...'
                        : 'Load More Conversations',
                  ),
                ),
            ],
          ],
        ),
      ),
    ),
  );
}

class _HistoryDialog extends StatelessWidget {
  const _HistoryDialog({
    required this.title,
    required this.content,
    required this.confirm,
    required this.onConfirm,
  });
  final String title;
  final Widget content;
  final String confirm;
  final VoidCallback onConfirm;
  @override
  Widget build(BuildContext context) => AlertDialog(
    backgroundColor: Colors.white,
    surfaceTintColor: Colors.transparent,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    title: Text(
      title,
      style: const TextStyle(
        fontFamily: AppTheme.displayFont,
        fontSize: 25,
        color: AppTheme.darkText,
      ),
    ),
    content: SingleChildScrollView(
      child: SizedBox(width: double.infinity, child: content),
    ),
    actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
    actions: [
      Row(
        children: [
          Expanded(
            child: TextButton(
              onPressed: () => Navigator.pop(context),
              style: TextButton.styleFrom(
                backgroundColor: const Color(0xFFF3F0EB),
                foregroundColor: AppTheme.darkText,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: Text(
                'Cancel',
                style: AppTheme.primaryButtonLabel.copyWith(fontSize: 13),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: FilledButton(
              onPressed: onConfirm,
              style: FilledButton.styleFrom(
                backgroundColor: AppTheme.brown,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: Text(
                confirm,
                style: AppTheme.primaryButtonLabel.copyWith(fontSize: 13),
              ),
            ),
          ),
        ],
      ),
    ],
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
