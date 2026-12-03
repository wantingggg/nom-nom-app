import 'dart:math';

class GroupVoteRequest {
  GroupVoteRequest({
    required this.groupId,
    required this.selectionId,
    required this.vote,
    required this.expectedVoteRevision,
    this.expectedVotingRound = 0,
    String? requestId,
  }) : requestId =
           requestId ??
           List.generate(
             32,
             (_) => Random.secure().nextInt(16).toRadixString(16),
           ).join();
  final String groupId;
  final String selectionId;
  final String vote;
  final int expectedVoteRevision;
  final int expectedVotingRound;
  final String requestId;
  Map<String, dynamic> toMap() => {
    'action': 'vote',
    'groupId': groupId,
    'selectionId': selectionId,
    'vote': vote,
    'expectedVoteRevision': expectedVoteRevision,
    'expectedVotingRound': expectedVotingRound,
    'requestId': requestId,
  };
}
