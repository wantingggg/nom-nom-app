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

/// Phase 3F.2B: the exact server message and generation a recommendation
/// card came from. It is only a handle: Group Dining resolves it server-side
/// from the stored message before any selection, so a client value never
/// authorizes anything by itself.
class AssistantRecommendationProvenance {
  const AssistantRecommendationProvenance({
    required this.messageId,
    required this.generationId,
  });

  final String messageId;
  final String generationId;

  // Same bounds as the server's selection request validation.
  static final _id = RegExp(r'^[A-Za-z0-9_-]{1,100}$');

  static bool isValidId(Object? value) =>
      value is String && _id.hasMatch(value);

  /// Null unless both identifiers are well formed.
  static AssistantRecommendationProvenance? fromIds(
    Object? messageId,
    Object? generationId,
  ) => isValidId(messageId) && isValidId(generationId)
      ? AssistantRecommendationProvenance(
          messageId: messageId as String,
          generationId: generationId as String,
        )
      : null;

  static AssistantRecommendationProvenance? fromJson(Object? value) =>
      value is Map ? fromIds(value['messageId'], value['generationId']) : null;

  @override
  bool operator ==(Object other) =>
      other is AssistantRecommendationProvenance &&
      other.messageId == messageId &&
      other.generationId == generationId;

  @override
  int get hashCode => Object.hash(messageId, generationId);
}

/// Phase 3F: the Place IDs one earlier recommendation message showed, in
/// their original order and main/alternative grouping. IDs only: restaurant
/// details are fetched fresh on request and never stored.
class AssistantHistoricalRecommendation {
  const AssistantHistoricalRecommendation._({
    required this.available,
    this.generationId,
    this.mainPlaceIds = const [],
    this.alternativePlaceIds = const [],
  });

  static const unavailable = AssistantHistoricalRecommendation._(
    available: false,
  );

  final bool available;

  /// The message's own generation (Phase 3F.2B); null from older servers or
  /// when malformed, in which case the cards stay view-only.
  final String? generationId;
  final List<String> mainPlaceIds;
  final List<String> alternativePlaceIds;

  int get count => mainPlaceIds.length + alternativePlaceIds.length;

  static final _placeId = RegExp(r'^[A-Za-z0-9_-]{5,300}$');

  static List<String>? _ids(Object? value) {
    if (value is! List) return null;
    final ids = <String>[];
    for (final id in value) {
      if (id is! String || !_placeId.hasMatch(id)) return null;
      ids.add(id);
    }
    return ids;
  }

  /// Absent means the server did not send references (feature disabled).
  /// Anything malformed is unavailable as a whole, never partly shown.
  static AssistantHistoricalRecommendation? fromJson(Object? value) {
    if (value == null) return null;
    if (value is! Map || value['status'] != 'available') return unavailable;
    final main = _ids(value['mainPlaceIds']);
    final alternatives = _ids(value['alternativePlaceIds']);
    if (main == null ||
        alternatives == null ||
        main.length + alternatives.length > 100 ||
        {...main, ...alternatives}.length !=
            main.length + alternatives.length) {
      return unavailable;
    }
    final generationId = value['generationId'];
    return AssistantHistoricalRecommendation._(
      available: true,
      generationId: AssistantRecommendationProvenance.isValidId(generationId)
          ? generationId as String
          : null,
      mainPlaceIds: List.unmodifiable(main),
      alternativePlaceIds: List.unmodifiable(alternatives),
    );
  }
}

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
    this.historicalRecommendation,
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

  /// Paged history only, and only on recommendation messages (Phase 3F).
  final AssistantHistoricalRecommendation? historicalRecommendation;

  bool get isRecommendationMessage =>
      role == 'assistant' &&
      (responseKind == 'recommendation' || responseKind == 'no_results');

  /// Phase 3F.2B: the handle Select for Group may send for this restored
  /// message. Only "recommendation" messages (never no_results, as for live
  /// cards) with available references from a server that sent their
  /// generation; the server still resolves it before any selection.
  AssistantRecommendationProvenance? get groupSelectionProvenance {
    final references = historicalRecommendation;
    if (role != 'assistant' ||
        responseKind != 'recommendation' ||
        references == null ||
        !references.available) {
      return null;
    }
    return AssistantRecommendationProvenance.fromIds(
      messageId,
      references.generationId,
    );
  }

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
    final responseKind = map['responseKind'] as String?;
    final recommendationMessage =
        role == 'assistant' &&
        (responseKind == 'recommendation' || responseKind == 'no_results');
    return AssistantSessionMessage(
      role: role as String,
      text: text,
      createdAt: createdAt,
      responseKind: responseKind,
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
      historicalRecommendation: recommendationMessage
          ? AssistantHistoricalRecommendation.fromJson(
              map['historicalRecommendation'],
            )
          : null,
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
    this.recommendationReference,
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

  /// Phase 3F.2B, "recommendation" turns only: the message and generation
  /// this turn committed. Absent from servers without history references.
  final AssistantRecommendationProvenance? recommendationReference;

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
      recommendationReference: status == AssistantResponseStatus.recommendation
          ? AssistantRecommendationProvenance.fromJson(
              map['recommendationReference'],
            )
          : null,
    );
  }
}
