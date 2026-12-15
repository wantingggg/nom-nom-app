import 'dart:math';
import 'package:flutter/material.dart';
import '../../services/group_dining_service.dart';
import '../../services/group_vote_request.dart';
import '../../theme/app_theme.dart';
import '../../widgets/nom_nom_mascot.dart';
import 'group_session.dart';

class GroupVotingPanel extends StatefulWidget {
  const GroupVotingPanel({
    super.key,
    required this.service,
    required this.groupId,
    required this.selection,
    required this.members,
    required this.isHost,
    this.sessionIsCurrent,
  });
  final GroupDiningService service;
  final String groupId;
  final Map selection;
  final List<Map<String, String>> members;
  final bool isHost;
  final bool Function()? sessionIsCurrent;
  @override
  State<GroupVotingPanel> createState() => _GroupVotingPanelState();
}

class _GroupVotingPanelState extends State<GroupVotingPanel> {
  late final GroupSession _session;
  bool get currentSession =>
      mounted &&
      _session.isCurrent &&
      (widget.sessionIsCurrent?.call() ?? true);
  bool busy = false;
  String? error;
  GroupVoteRequest? retry;
  String? reopenRequestId;
  int? reopenRound;
  int get round => widget.selection['votingRound'] is int
      ? widget.selection['votingRound'] as int
      : 0;

  @override
  void initState() {
    super.initState();
    _session = GroupSession(widget.service);
  }

  Future<void> vote(String value) async {
    if (busy || !currentSession) return;
    final uid = _session.uid;
    final revisions = widget.selection['voteRevisions'];
    final revision = revisions is Map && revisions[uid] is int
        ? revisions[uid] as int
        : 0;
    final previous = retry;
    final request =
        previous != null &&
            previous.vote == value &&
            previous.expectedVoteRevision == revision &&
            previous.selectionId == widget.selection['selectionId'] &&
            previous.expectedVotingRound == round
        ? previous
        : GroupVoteRequest(
            groupId: widget.groupId,
            selectionId: widget.selection['selectionId'] as String,
            vote: value,
            expectedVoteRevision: revision,
            expectedVotingRound: round,
          );
    retry = request;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.service.vote(request);
    } catch (_) {
      if (currentSession) {
        setState(
          () => error = 'Unable to save your vote. Refresh and try again.',
        );
      }
    } finally {
      if (currentSession) setState(() => busy = false);
    }
  }

  Future<void> confirm() async {
    if (busy || !currentSession) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.service.confirmVotingRound(
        widget.groupId,
        widget.selection['selectionId'] as String,
        round,
      );
    } catch (_) {
      if (currentSession) {
        setState(() => error = 'Unable to confirm. Refresh and try again.');
      }
    } finally {
      if (currentSession) setState(() => busy = false);
    }
  }

  Future<void> reopen() async {
    if (busy || !currentSession) return;
    final requestedRound = round;
    final selectionId = widget.selection['selectionId'];
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Reopen Voting?'),
        content: const Text(
          'This will reopen voting for the selected restaurant. All group members will be able to change their votes again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Reopen Voting'),
          ),
        ],
      ),
    );
    if (!currentSession ||
        confirmed != true ||
        round != requestedRound ||
        widget.selection['selectionId'] != selectionId ||
        widget.selection['state'] != 'confirmed') {
      return;
    }
    if (reopenRound != requestedRound || reopenRequestId == null) {
      final random = Random.secure();
      reopenRequestId = List.generate(
        32,
        (_) => random.nextInt(16).toRadixString(16),
      ).join();
      reopenRound = requestedRound;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.service.reopenVoting(
        widget.groupId,
        selectionId as String,
        requestedRound,
        reopenRequestId!,
      );
    } catch (_) {
      if (currentSession) {
        setState(
          () => error = 'Unable to reopen voting. Refresh and try again.',
        );
      }
    } finally {
      if (currentSession) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final votes = widget.selection['votes'] is Map
        ? widget.selection['votes'] as Map
        : const {};
    final memberIds = widget.members.map((member) => member['id']).toList();
    final yes = memberIds.where((id) => votes[id] == 'yes').length;
    final no = memberIds.where((id) => votes[id] == 'no').length;
    final total = memberIds.length;
    final pending = total - yes - no;
    final confirmed = widget.selection['state'] == 'confirmed';
    final eligible = total >= 2 && pending == 0 && yes > total / 2;
    final myVote = votes[_session.uid];
    Widget button(
      String value,
      Color background,
      Color border,
      Color foreground,
    ) {
      final selected = myVote == value;
      return Expanded(
        child: OutlinedButton.icon(
          onPressed: busy || selected ? null : () => vote(value),
          style: OutlinedButton.styleFrom(
            backgroundColor: selected ? background : Colors.white,
            foregroundColor: selected ? foreground : const Color(0xFF64748B),
            disabledForegroundColor: selected
                ? foreground
                : const Color(0xFF64748B),
            side: BorderSide(
              color: selected ? border : const Color(0xFFDCE4ED),
            ),
            shape: const StadiumBorder(),
          ),
          icon: Icon(value == 'yes' ? Icons.check : Icons.close, size: 18),
          label: Text(
            value == 'yes' ? 'Yes' : 'No',
            style: const TextStyle(
              fontFamily: AppTheme.poppinsFont,
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 8),
        const Divider(),
        const SizedBox(height: 8),
        if (!confirmed) ...[
          const Text(
            'Would you like to dine here?',
            style: TextStyle(
              fontFamily: AppTheme.poppinsFont,
              fontWeight: FontWeight.w700,
              fontSize: 12,
              letterSpacing: 0.4,
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              button(
                'yes',
                const Color(0xFFF1F8F3), // Background
                const Color(0xFFC5DECC), // Border
                const Color(0xFF367A50), // Text and icon
              ),
              const SizedBox(width: 8),
              button(
                'no',
                const Color(0xFFFDF3F3), // Background
                const Color(0xFFEBD0D0), // Border
                const Color(0xFFB65B5B), // Text and icon
              ),
            ],
          ),
        ],
        const SizedBox(height: 18),
        Row(
          children: [
            const Expanded(
              child: Text(
                'Voting Results',
                style: TextStyle(
                  fontFamily: AppTheme.poppinsFont,
                  fontWeight: FontWeight.w600,
                  fontSize: 12,
                  letterSpacing: 0.4,
                ),
              ),
            ),
            Text(
              '${yes + no}/$total voted',
              style: const TextStyle(
                fontFamily: AppTheme.poppinsFont,
                fontSize: 12,
                letterSpacing: 0.4,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (total > 0)
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: SizedBox(
              height: 8,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (yes > 0)
                    Expanded(
                      flex: yes,
                      child: const ColoredBox(
                        key: ValueKey('vote-bar-yes'),
                        color: Color(0xFF90B8A1),
                      ),
                    ),
                  if (no > 0)
                    Expanded(
                      flex: no,
                      child: const ColoredBox(
                        key: ValueKey('vote-bar-no'),
                        color: Color(0xFFD8A09A),
                      ),
                    ),
                  if (pending > 0)
                    Expanded(
                      flex: pending,
                      child: const ColoredBox(
                        key: ValueKey('vote-bar-pending'),
                        color: Color(0xFFE2E8F0),
                      ),
                    ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: Text(
                '$yes Yes',
                style: const TextStyle(
                  color: Color(0xFF397548),
                  fontSize: 12,
                  fontFamily: AppTheme.poppinsFont,
                ),
              ),
            ),
            Expanded(
              child: Text(
                '$no No',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Color(0xFFB42345),
                  fontSize: 12,
                  fontFamily: AppTheme.poppinsFont,
                ),
              ),
            ),
            Expanded(
              child: Text(
                '$pending Pending',
                textAlign: TextAlign.end,
                style: const TextStyle(
                  color: Color(0xFFF29339),
                  fontSize: 12,
                  fontFamily: AppTheme.poppinsFont,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        for (final member in widget.members)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              visualDensity: VisualDensity.compact,
              leading: Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF3C9),
                  shape: BoxShape.circle,
                  border: Border.all(color: const Color(0xFFFFBF00)),
                ),
                child: const NomNomProfileMascot(size: 28),
              ),
              title: Text(
                '${member['name'] ?? 'Member'}${member['id'] == _session.uid ? ' (You)' : ''}',
                style: const TextStyle(
                  fontFamily: AppTheme.poppinsFont,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.darkText,
                ),
              ),
              trailing: Builder(
                builder: (context) {
                  final value = votes[member['id']];
                  final color = value == 'yes'
                      ? const Color(0xFF367A50)
                      : value == 'no'
                      ? const Color(0xFFB65B5B)
                      : const Color(0xFFF29339);
                  return Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        value == 'yes'
                            ? Icons.check_circle_outline
                            : value == 'no'
                            ? Icons.highlight_off
                            : Icons.access_time,
                        size: 16,
                        color: color,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        value == 'yes'
                            ? 'Yes'
                            : value == 'no'
                            ? 'No'
                            : 'Pending',
                        style: TextStyle(
                          color: color,
                          fontFamily: AppTheme.poppinsFont,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        if (error != null)
          Text(error!, style: const TextStyle(color: Colors.red)),
        if (busy) const LinearProgressIndicator(),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            color: confirmed
                ? const Color(0xFFE7F1E8)
                : const Color(0xFFFFFAE8),
            border: Border.all(
              color: confirmed
                  ? const Color(0xFF63966B)
                  : const Color(0xFFFFD66B),
            ),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            confirmed
                ? 'Restaurant confirmed by the host.'
                : pending > 0
                ? 'Waiting for all members to vote.'
                : !eligible
                ? 'Majority approval not reached. Please consider another restaurant.'
                : widget.isHost
                ? 'Majority approval reached.'
                : 'Waiting for the host to confirm.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: AppTheme.poppinsFont,
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: confirmed ? const Color(0xFF397548) : AppTheme.brown,
            ),
          ),
        ),
        const SizedBox(height: 12),
        if (confirmed && widget.isHost)
          OutlinedButton(
            onPressed: busy ? null : reopen,
            style: OutlinedButton.styleFrom(
              foregroundColor: AppTheme.brown,
              side: const BorderSide(color: AppTheme.brown),
              shape: const StadiumBorder(),
            ),
            child: const Text('Reopen Voting'),
          ),
        if (!confirmed && widget.isHost)
          SizedBox(
            height: 40,
            child: FilledButton(
              onPressed: eligible && !busy ? confirm : null,
              style: FilledButton.styleFrom(
                backgroundColor: AppTheme.brown,
                foregroundColor: Colors.white,
                shape: const StadiumBorder(),
                textStyle: const TextStyle(
                  fontFamily: AppTheme.poppinsFont,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
              child: Text(
                'Confirm Restaurant',
                style: AppTheme.primaryButtonLabel.copyWith(fontSize: 13),
              ),
            ),
          ),
      ],
    );
  }
}