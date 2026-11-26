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
  });

  final String sessionId;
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
      revision: revision.toInt(),
      updatedAt: updatedAt,
      expiresAt: expiresAt,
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
  });

  final String role;
  final String text;
  final DateTime createdAt;
  final String? responseKind;
  final AssistantExplanation? explanation;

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
    return AssistantSessionMessage(
      role: role as String,
      text: text,
      createdAt: createdAt,
      responseKind: map['responseKind'] as String?,
      explanation: map['explanation'] == null
          ? null
          : AssistantExplanation.fromJson(map['explanation']),
    );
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
  sessionList('session_list'),
  sessionLoaded('session_loaded'),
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
    return AssistantResponse(
      status: status,
      session: map['session'] == null
          ? null
          : AssistantSessionSummary.fromJson(map['session']),
      sessions: rawSessions is List
          ? rawSessions.map(AssistantSessionSummary.fromJson).toList()
          : const [],
      messages: rawMessages is List
          ? rawMessages.map(AssistantSessionMessage.fromJson).toList()
          : const [],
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
