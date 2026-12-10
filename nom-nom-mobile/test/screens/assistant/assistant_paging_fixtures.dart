import 'dart:async';

import 'package:nom_nom_mobile/services/assistant_service.dart';

const sessionA = '123e4567-e89b-42d3-a456-426614174000';
const sessionB = '223e4567-e89b-42d3-a456-426614174000';

/// A callable client whose responses are completed explicitly, in any order.
class PendingClient implements AssistantCallableClient {
  final requests = <Map<String, dynamic>>[];
  final _pending = <Completer<Object?>>[];

  @override
  Future<Object?> call(String functionName, Map<String, dynamic> data) {
    requests.add(Map<String, dynamic>.from(data));
    final completer = Completer<Object?>();
    _pending.add(completer);
    return completer.future;
  }

  Completer<Object?> _next() => _pending.firstWhere(
    (completer) => !completer.isCompleted,
    orElse: () => throw StateError('No pending assistant request.'),
  );

  /// Completes the oldest outstanding request.
  void complete(Object? response) => _next().complete(response);

  /// Completes the request with the given index (in send order).
  void completeAt(int index, Object? response) =>
      _pending[index].complete(response);

  void fail(Object error) => _next().completeError(error);

  int get outstanding =>
      _pending.where((completer) => !completer.isCompleted).length;
}

Map<String, dynamic> sessionJson(String id, int revision) => {
  'sessionId': id,
  'revision': revision,
  'updatedAt': '2026-11-17T10:00:00Z',
  'expiresAt': '2026-12-17T10:00:00Z',
};

/// A `message_page` response covering complete turns [from]..[to].
Map<String, dynamic> page(
  String sessionId, {
  required int revision,
  required int from,
  required int to,
  int? older,
  String? incomplete,
  String source = 'sequenced',
  Set<int> recommendationTurns = const {},
  int? currentTurn,
  String prefix = '',
  String Function(int turn, int part)? text,
}) => {
  'status': 'message_page',
  'session': sessionJson(sessionId, revision),
  'messages': [
    for (var turn = from; turn <= to; turn++)
      for (final part in const [0, 1])
        {
          'role': part == 0 ? 'user' : 'assistant',
          'text':
              text?.call(turn, part) ??
              '$prefix${part == 0 ? 'user' : 'reply'} $turn',
          'createdAt': DateTime.utc(
            2026,
            11,
            17,
            10,
            0,
            turn,
          ).toIso8601String(),
          if (part == 1)
            'responseKind': recommendationTurns.contains(turn)
                ? 'recommendation'
                : 'clarification',
          'messageId': '${prefix}m$turn-$part',
          'turn': turn,
          'turnPart': part,
          'orderSource': source,
          if (part == 1 && turn == currentTurn) 'currentRecommendation': true,
        },
  ],
  'olderCursor': older,
  'historyIncomplete': ?incomplete,
};

/// A minimal ranked recommendation, as stored by the legacy full format.
Map<String, dynamic> recommendationJson(String placeId) => {
  'status': 'ranked',
  'origin': {'source': 'gps', 'latitude': 3.0, 'longitude': 101.0},
  'mainResults': [
    {
      'restaurant': {
        'placeId': placeId,
        'name': 'Saved $placeId',
        'latitude': 3.0,
        'longitude': 101.0,
      },
      'cuisineEvidence': <Object>[],
      'priceAssessments': <Object>[],
      'distanceKm': null,
      'halalStatus': 'halal_unknown',
      'budgetGroup': 'main',
      'topsisRank': 1,
      'displayPosition': 1,
      'relativeCloseness': 0.8,
      'explanations': <Object>[],
      'caveats': <Object>[],
    },
  ],
  'alternatives': <Object>[],
  'counts': {
    'received': 1,
    'eligible': 1,
    'main': 1,
    'alternatives': 0,
    'excluded': 0,
  },
  'exclusionReasons': <String, int>{},
  'retrievalWarnings': <Object>[],
  'error': null,
};
