import 'recommendation_request.dart';
import 'recommendation_response.dart';

Map<String, dynamic> _object(Object? value, String field) {
  if (value is! Map) throw FormatException('$field must be an object.');
  return Map<String, dynamic>.from(value);
}

class AssistantSessionSummary {
  const AssistantSessionSummary({
    required this.sessionId,
    required this.revision,
    required this.updatedAt,
    required this.expiresAt,
    this.title,
  });

  final String sessionId;
  final String? title;
  final int revision;
  final DateTime updatedAt;
  final DateTime expiresAt;

  factory AssistantSessionSummary.fromJson(Object? value) {
    final map = _object(value, 'session');
    final sessionId = map['sessionId'];
    final revision = map['revision'];
    final updatedAt = DateTime.tryParse(map['updatedAt'] as String? ?? '');
    final expiresAt = DateTime.tryParse(map['expiresAt'] as String? ?? '');
    if (sessionId is! String ||
        revision is! num ||
        updatedAt == null ||
        expiresAt == null) {
      throw const FormatException('Assistant session is invalid.');
    }
    return AssistantSessionSummary(
      sessionId: sessionId,
      title: map['title'] is String ? map['title'] as String : null,
      revision: revision.toInt(),
      updatedAt: updatedAt,
      expiresAt: expiresAt,
    );
  }
}

/// How a paged message's position was established by the server.
enum AssistantMessageOrderSource {
  sequenced('sequenced'),

  /// Position recovered from legacy timestamps, not a verified commit order.
  legacyTimestamp('legacy_timestamp');

  const AssistantMessageOrderSource(this.wireValue);
  final String wireValue;
}

/// Why older history cannot be shown in full.
enum AssistantHistoryIncomplete { invalidRecords, legacyLimitExceeded }

class AssistantSessionMessage {
  const AssistantSessionMessage({
    required this.role,
    required this.text,
    required this.createdAt,
    this.responseKind,
    this.explanation,
    this.messageId,
    this.turn,
    this.turnPart,
    this.orderSource,
    this.currentRecommendation = false,
  });

  final String role;
  final String text;
  final DateTime createdAt;
  final String? responseKind;
  final AssistantExplanation? explanation;

  /// Paged history only: stable server identity and position.
  final String? messageId;
  final int? turn;
  final int? turnPart;
  final AssistantMessageOrderSource? orderSource;

  /// Paged history only: this exact message produced the session's current
  /// recommendation reference.
  final bool currentRecommendation;

  bool get isRecommendationMessage =>
      role == 'assistant' &&
      (responseKind == 'recommendation' || responseKind == 'no_results');

  factory AssistantSessionMessage.fromJson(Object? value) {
    final map = _object(value, 'message');
    final role = map['role'];
    final text = map['text'];
    final createdAt = DateTime.tryParse(map['createdAt'] as String? ?? '');
    if ((role != 'user' && role != 'assistant') ||
        text is! String ||
        createdAt == null) {
      throw const FormatException('Assistant message is invalid.');
    }
    final orderSource = map['orderSource'];
    return AssistantSessionMessage(
      role: role as String,
      text: text,
      createdAt: createdAt,
      responseKind: map['responseKind'] as String?,
      explanation: map['explanation'] == null
          ? null
          : AssistantExplanation.fromJson(map['explanation']),
      messageId: map['messageId'] is String ? map['messageId'] as String : null,
      turn: map['turn'] is int ? map['turn'] as int : null,
      turnPart: map['turnPart'] is int ? map['turnPart'] as int : null,
      orderSource: AssistantMessageOrderSource.values
          .where((value) => value.wireValue == orderSource)
          .firstOrNull,
      currentRecommendation: map['currentRecommendation'] == true,
    );
  }

  /// Validates one paged history page: complete user/Assistant turn pairs in
  /// ascending, contiguous turn order with unique stable identities.
  static void validatePage(
    List<AssistantSessionMessage> messages,
    int? olderCursor,
  ) {
    void fail() =>
        throw const FormatException('Assistant message page is invalid.');
    if (messages.length.isOdd) fail();
    final ids = <String>{};
    for (var index = 0; index < messages.length; index++) {
      final message = messages[index];
      final part = index.isEven ? 0 : 1;
      final turn = message.turn;
      final id = message.messageId;
      if (id == null ||
          id.isEmpty ||
          !ids.add(id) ||
          turn == null ||
          turn < 1 ||
          message.turnPart != part ||
          message.role != (part == 0 ? 'user' : 'assistant') ||
          message.orderSource == null ||
          (message.currentRecommendation && !message.isRecommendationMessage)) {
        fail();
      }
      if (index > 0) {
        final previous = messages[index - 1].turn!;
        if (part == 1 ? turn != previous : turn != previous + 1) fail();
      }
    }
    if (olderCursor != null &&
        (olderCursor < 2 ||
            messages.isEmpty ||
            olderCursor != messages.first.turn)) {
      fail();
    }
  }
}

sealed class AssistantRequest {
  const AssistantRequest();
  Map<String, dynamic> toJson();
}

class AssistantNewChatRequest extends AssistantRequest {
  const AssistantNewChatRequest();
  @override
  Map<String, dynamic> toJson() => const {'action': 'new_chat'};
}

class AssistantRenameChatRequest extends AssistantRequest {
  const AssistantRenameChatRequest(this.sessionId, this.title);
  final String sessionId;
  final String title;
  @override
  Map<String, dynamic> toJson() => {
    'action': 'rename_chat',
    'sessionId': sessionId,
    'title': title,
  };
}

class AssistantListChatsPageRequest extends AssistantRequest {
  const AssistantListChatsPageRequest({this.cursor});
  final String? cursor;
  @override
  Map<String, dynamic> toJson() => {
    'action': 'list_chats_page',
    if (cursor != null) 'cursor': cursor,
  };
}

class AssistantListChatsRequest extends AssistantRequest {
  const AssistantListChatsRequest();
  @override
  Map<String, dynamic> toJson() => const {'action': 'list_chats'};
}

class AssistantResumeChatRequest extends AssistantRequest {
  const AssistantResumeChatRequest(this.sessionId);
  final String sessionId;
  @override
  Map<String, dynamic> toJson() => {
    'action': 'resume_chat',
    'sessionId': sessionId,
  };
}

/// Paged history: omit [beforeTurn] for the newest page.
class AssistantLoadMessagesPageRequest extends AssistantRequest {
  const AssistantLoadMessagesPageRequest(this.sessionId, {this.beforeTurn});
  final String sessionId;
  final int? beforeTurn;
  @override
  Map<String, dynamic> toJson() => {
    'action': 'load_messages_page',
    'sessionId': sessionId,
    if (beforeTurn != null) 'beforeTurn': beforeTurn,
  };
}

class AssistantDeleteChatRequest extends AssistantRequest {
  const AssistantDeleteChatRequest(this.sessionId);
  final String sessionId;
  @override
  Map<String, dynamic> toJson() => {
    'action': 'delete_session',
    'sessionId': sessionId,
  };
}

class AssistantTurnRequest extends AssistantRequest {
  const AssistantTurnRequest({
    required this.sessionId,
    required this.expectedRevision,
    required this.message,
    this.origin,
  });

  final String sessionId;
  final int expectedRevision;
  final String message;
  final RecommendationOrigin? origin;

  @override
  Map<String, dynamic> toJson() => {
    'action': 'turn',
    'sessionId': sessionId,
    'expectedRevision': expectedRevision,
    'message': message,
    if (origin != null) 'origin': origin!.toJson(),
  };
}

enum AssistantResponseStatus {
  sessionCreated('session_created'),
  sessionRenamed('session_renamed'),
  sessionList('session_list'),
  sessionPage('session_page'),
  sessionLoaded('session_loaded'),
  messagePage('message_page'),
  sessionDeleted('session_deleted'),
  clarification('clarification'),
  recommendation('recommendation'),
  noResults('no_results'),
  priorityConflict('priority_conflict'),
  explanation('explanation'),
  controlledError('controlled_error');

  const AssistantResponseStatus(this.wireValue);
  final String wireValue;
}

class AssistantIssue {
  const AssistantIssue({
    required this.code,
    required this.message,
    required this.fields,
  });
  final String code;
  final String message;
  final List<String> fields;

  factory AssistantIssue.fromJson(Object? value) {
    final map = _object(value, 'issue');
    return AssistantIssue(
      code: map['code'] as String? ?? '',
      message: map['message'] as String? ?? '',
      fields:
          (map['fields'] as List?)?.whereType<String>().toList() ?? const [],
    );
  }
}

class AssistantExplanation {
  const AssistantExplanation({
    required this.kind,
    required this.title,
    required this.points,
    this.placeId,
  });
  final String kind;
  final String title;
  final List<String> points;
  final String? placeId;

  factory AssistantExplanation.fromJson(Object? value) {
    final map = _object(value, 'explanation');
    return AssistantExplanation(
      kind: map['kind'] as String? ?? '',
      title: map['title'] as String? ?? '',
      points:
          (map['points'] as List?)?.whereType<String>().toList() ?? const [],
      placeId: map['placeId'] as String?,
    );
  }
}

class AssistantResponse {
  const AssistantResponse({
    required this.status,
    this.session,
    this.sessions = const [],
    this.nextCursor,
    this.olderCursor,
    this.historyIncomplete,
    this.messages = const [],
    this.recommendation,
    this.lastRecommendation,
    this.recommendationRefreshRequired = false,
    this.question,
    this.issues = const [],
    this.explanation,
    this.errorCode,
    this.errorMessage,
    this.deletedSessionId,
    this.notices = const [],
  });

  final AssistantResponseStatus status;
  final AssistantSessionSummary? session;
  final List<AssistantSessionSummary> sessions;
  final String? nextCursor;
  final int? olderCursor;
  final AssistantHistoryIncomplete? historyIncomplete;
  final List<AssistantSessionMessage> messages;
  final RecommendationResponse? recommendation;
  final RecommendationResponse? lastRecommendation;
  final bool recommendationRefreshRequired;
  final String? question;
  final List<AssistantIssue> issues;
  final AssistantExplanation? explanation;
  final String? errorCode;
  final String? errorMessage;
  final String? deletedSessionId;
  final List<String> notices;

  factory AssistantResponse.fromJson(Map<String, dynamic> map) {
    final wireStatus = map['status'];
    final status = AssistantResponseStatus.values.firstWhere(
      (value) => value.wireValue == wireStatus,
      orElse: () => throw FormatException(
        'Unsupported assistant response status: $wireStatus',
      ),
    );
    final rawSessions = map['sessions'];
    final rawMessages = map['messages'];
    final rawIssues = map['issues'];
    final rawError = map['error'];
    final messages = rawMessages is List
        ? rawMessages.map(AssistantSessionMessage.fromJson).toList()
        : const <AssistantSessionMessage>[];
    final rawOlderCursor = map['olderCursor'];
    final rawIncomplete = map['historyIncomplete'];
    if (status == AssistantResponseStatus.messagePage) {
      if (rawMessages is! List ||
          map['session'] == null ||
          (rawOlderCursor != null && rawOlderCursor is! int)) {
        throw const FormatException('Assistant message page is invalid.');
      }
      AssistantSessionMessage.validatePage(messages, rawOlderCursor as int?);
    }
    return AssistantResponse(
      status: status,
      session: map['session'] == null
          ? null
          : AssistantSessionSummary.fromJson(map['session']),
      nextCursor: map['nextCursor'] as String?,
      sessions: rawSessions is List
          ? rawSessions.map(AssistantSessionSummary.fromJson).toList()
          : const [],
      messages: messages,
      olderCursor: status == AssistantResponseStatus.messagePage
          ? rawOlderCursor as int?
          : null,
      historyIncomplete: rawIncomplete == null
          ? null
          : rawIncomplete == 'legacy_limit_exceeded'
          ? AssistantHistoryIncomplete.legacyLimitExceeded
          // Unknown future reasons are still shown as incomplete history.
          : AssistantHistoryIncomplete.invalidRecords,
      recommendation: map['recommendation'] is Map
          ? RecommendationResponse.fromJson(
              Map<String, dynamic>.from(map['recommendation'] as Map),
            )
          : null,
      lastRecommendation: map['lastRecommendation'] is Map
          ? RecommendationResponse.fromJson(
              Map<String, dynamic>.from(map['lastRecommendation'] as Map),
            )
          : null,
      recommendationRefreshRequired:
          map['recommendationRefreshRequired'] == true,
      question: map['question'] as String?,
      issues: rawIssues is List
          ? rawIssues.map(AssistantIssue.fromJson).toList()
          : const [],
      explanation: map['explanation'] == null
          ? null
          : AssistantExplanation.fromJson(map['explanation']),
      errorCode: rawError is Map ? rawError['code'] as String? : null,
      errorMessage: rawError is Map ? rawError['message'] as String? : null,
      deletedSessionId: map['sessionId'] as String?,
      notices:
          (map['notices'] as List?)?.whereType<String>().toList() ?? const [],
    );
  }
}
