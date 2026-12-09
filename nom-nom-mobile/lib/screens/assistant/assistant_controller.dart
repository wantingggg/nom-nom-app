import '../../models/assistant_models.dart';
import '../../models/recommendation_request.dart';
import '../../models/recommendation_response.dart';
import '../../services/assistant_service.dart';

class AssistantChatEntry {
  const AssistantChatEntry({
    required this.role,
    required this.text,
    this.recommendation,
    this.explanation,
    this.isError = false,
    this.recommendationSessionId,
    this.recommendationSessionRevision,
  });
  final String role;
  final String text;
  final RecommendationResponse? recommendation;
  final AssistantExplanation? explanation;
  final bool isError;
  final String? recommendationSessionId;
  final int? recommendationSessionRevision;
}

class AssistantController {
  AssistantController(this.service);
  final AssistantService service;

  AssistantSessionSummary? session;
  List<AssistantSessionSummary> sessions = const [];
  List<AssistantChatEntry> entries = const [];
  bool isBusy = false;
  bool recommendationRefreshRequired = false;
  int _requestGeneration = 0;

  Future<void> initialize() async {
    if (isBusy) return;
    isBusy = true;
    try {
      final listed = await service.send(const AssistantListChatsRequest());
      sessions = listed.sessions;
      if (sessions.isEmpty) {
        await newChat();
      } else {
        await resume(sessions.first.sessionId);
      }
    } finally {
      isBusy = false;
    }
  }

  Future<void> newChat() async {
    final response = await service.send(const AssistantNewChatRequest());
    session = response.session;
    entries = const [];
    recommendationRefreshRequired = false;
    await refreshSessions();
  }

  Future<void> refreshSessions() async {
    final response = await service.send(const AssistantListChatsRequest());
    sessions = response.sessions;
  }

  Future<void> resume(String sessionId) async {
    final generation = ++_requestGeneration;
    final response = await service.send(AssistantResumeChatRequest(sessionId));
    if (generation != _requestGeneration) return;
    session = response.session;
    recommendationRefreshRequired = response.recommendationRefreshRequired;
    final lastRecommendationIndex = response.messages.lastIndexWhere(
      (message) =>
          message.role == 'assistant' &&
          (message.responseKind == 'recommendation' ||
              message.responseKind == 'no_results'),
    );
    entries = response.messages.indexed
        .map(
          (indexed) => AssistantChatEntry(
            role: indexed.$2.role,
            text: indexed.$2.text,
            explanation: indexed.$2.explanation,
            recommendation:
                !recommendationRefreshRequired &&
                    indexed.$1 == lastRecommendationIndex
                ? response.lastRecommendation
                : null,
          ),
        )
        .toList(growable: false);
  }

  Future<void> deleteChat(String sessionId) async {
    await service.send(AssistantDeleteChatRequest(sessionId));
    if (session?.sessionId == sessionId) {
      session = null;
      entries = const [];
    }
    await refreshSessions();
    if (session == null) {
      if (sessions.isEmpty) {
        await newChat();
      } else {
        await resume(sessions.first.sessionId);
      }
    }
  }

  Future<bool> sendMessage(
    String rawMessage, {
    RecommendationOrigin? origin,
  }) async {
    final message = rawMessage.trim();
    if (message.isEmpty || isBusy || session == null) return false;
    isBusy = true;
    final generation = ++_requestGeneration;
    entries = [...entries, AssistantChatEntry(role: 'user', text: message)];
    try {
      final response = await service.send(
        AssistantTurnRequest(
          sessionId: session!.sessionId,
          expectedRevision: session!.revision,
          message: message,
          origin: origin,
        ),
      );
      if (generation != _requestGeneration) return false;
      session = response.session ?? session;
      if (response.status == AssistantResponseStatus.recommendation ||
          response.status == AssistantResponseStatus.noResults) {
        recommendationRefreshRequired = false;
      }
      entries = [...entries, _entryFor(response)];
      return true;
    } on AssistantServiceException catch (error) {
      if (generation == _requestGeneration) {
        entries = [
          ...entries,
          AssistantChatEntry(
            role: 'assistant',
            text: error.message,
            isError: true,
          ),
        ];
      }
      return false;
    } finally {
      if (generation == _requestGeneration) isBusy = false;
    }
  }

  AssistantChatEntry _entryFor(AssistantResponse response) {
    return switch (response.status) {
      AssistantResponseStatus.clarification => AssistantChatEntry(
        role: 'assistant',
        text: response.question ?? 'Could you clarify what you mean?',
      ),
      AssistantResponseStatus.recommendation => AssistantChatEntry(
        role: 'assistant',
        text: 'Here are some restaurants based on your dining preferences.',
        recommendation: response.recommendation,
        recommendationSessionId: response.session?.sessionId,
        recommendationSessionRevision: response.session?.revision,
      ),
      AssistantResponseStatus.noResults => AssistantChatEntry(
        role: 'assistant',
        text:
            'No restaurants matched all of your required preferences. You can change a requirement and try again.',
        recommendation: response.recommendation,
      ),
      AssistantResponseStatus.priorityConflict => AssistantChatEntry(
        role: 'assistant',
        text:
            response.recommendation?.error?.message ??
            'Those priorities conflict. Tell me which one matters most.',
      ),
      AssistantResponseStatus.explanation => AssistantChatEntry(
        role: 'assistant',
        text: response.explanation?.title ?? 'Here is the explanation.',
        explanation: response.explanation,
      ),
      AssistantResponseStatus.controlledError => AssistantChatEntry(
        role: 'assistant',
        text:
            response.errorMessage ??
            'I could not safely complete that request.',
        isError: true,
      ),
      _ => const AssistantChatEntry(
        role: 'assistant',
        text: 'The chat was updated.',
      ),
    };
  }
}
