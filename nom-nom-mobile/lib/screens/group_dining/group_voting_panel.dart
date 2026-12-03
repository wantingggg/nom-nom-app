import 'package:flutter/material.dart';
import '../../services/group_dining_service.dart';
import '../../services/group_vote_request.dart';
import '../../theme/app_theme.dart';
import '../../widgets/nom_nom_mascot.dart';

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
  bool get currentSession =>
      mounted && (widget.sessionIsCurrent?.call() ?? true);
  bool busy = false;
  String? error;
  GroupVoteRequest? retry;
  Future<void> vote(String value) async {
    if (busy) return;
    final uid = widget.service.uid;
    final revisions = widget.selection['voteRevisions'];
    final revision = revisions is Map && revisions[uid] is int
        ? revisions[uid] as int
        : 0;
    final previous = retry;
    final request =
        previous != null &&
            previous.vote == value &&
            previous.expectedVoteRevision == revision &&
            previous.selectionId == widget.selection['selectionId']
        ? previous
        : GroupVoteRequest(
            groupId: widget.groupId,
            selectionId: widget.selection['selectionId'] as String,
            vote: value,
            expectedVoteRevision: revision,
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
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.service.confirmRestaurant(
        widget.groupId,
        widget.selection['selectionId'] as String,
      );
    } catch (_) {
      if (currentSession) {
        setState(() => error = 'Unable to confirm. Refresh and try again.');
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
    final myVote = votes[widget.service.uid];
    Widget button(
      String value,
      IconData icon,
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
          icon: Icon(icon, size: 18),
          label: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(value == 'yes' ? 'Yes' : 'No'),
              if (selected) ...[
                const SizedBox(width: 5),
                const Icon(Icons.check, size: 16),
              ],
            ],
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(),
        if (!confirmed) ...[
          const Text(
            'Would you like to dine here?',
            style: TextStyle(
              fontFamily: AppTheme.poppinsFont,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              button(
                'yes',
                Icons.thumb_up_outlined,
                const Color(0xFFE7F1E8),
                const Color(0xFF63966B),
                const Color(0xFF397548),
              ),
              const SizedBox(width: 8),
              button(
                'no',
                Icons.thumb_down_outlined,
                const Color(0xFFF8E5E3),
                const Color(0xFFC77D77),
                const Color(0xFFB4534B),
              ),
            ],
          ),
        ],
        Row(
          children: [
            const Expanded(
              child: Text(
                'Voting Results',
                style: TextStyle(
                  fontFamily: AppTheme.poppinsFont,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            Text('${yes + no}/$total voted'),
          ],
        ),
        const SizedBox(height: 8),
        if (total > 0)
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: SizedBox(
              height: 8,
              child: Row(
                children: [
                  if (yes > 0)
                    Expanded(
                      flex: yes,
                      child: const ColoredBox(color: Color(0xFF65A77B)),
                    ),
                  if (no > 0)
                    Expanded(
                      flex: no,
                      child: const ColoredBox(color: Color(0xFFD99089)),
                    ),
                  if (pending > 0)
                    Expanded(
                      flex: pending,
                      child: const ColoredBox(color: Color(0xFFE2E8F0)),
                    ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 8),
        Text(
          '$yes Yes  ·  $no No  ·  $pending Pending',
          style: AppTheme.splashDescription,
        ),
        for (final member in widget.members)
          ListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            leading: const NomNomMascot(size: 28),
            title: Text(member['name'] ?? 'Member'),
            trailing: Text(
              votes[member['id']] == 'yes'
                  ? 'Yes'
                  : votes[member['id']] == 'no'
                  ? 'No'
                  : 'Pending',
            ),
          ),
        if (error != null)
          Text(error!, style: const TextStyle(color: Colors.red)),
        if (busy) const LinearProgressIndicator(),
        Text(
          confirmed
              ? 'Restaurant confirmed by the host.'
              : pending > 0
              ? 'Waiting for all members to vote.'
              : !eligible
              ? 'Majority approval not reached. Please consider another restaurant.'
              : widget.isHost
              ? 'Majority approval reached.'
              : 'Waiting for the host to confirm.',
          style: AppTheme.splashDescription,
        ),
        if (!confirmed && widget.isHost)
          FilledButton(
            onPressed: eligible && !busy ? confirm : null,
            child: const Text('Confirm Restaurant'),
          ),
      ],
    );
  }
}
