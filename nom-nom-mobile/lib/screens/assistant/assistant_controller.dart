import '../../models/assistant_models.dart';
import '../../models/recommendation_request.dart';
import '../../models/recommendation_response.dart';
import '../../services/assistant_service.dart';

class AssistantChatEntry {
  const AssistantChatEntry({
    required this.role,
    required this.text,
    this.id = '',
    this.recommendation,
    this.explanation,
    this.isError = false,
    this.recommendationSessionId,
    this.recommendationSessionRevision,
    this.messageId,
    this.turn,
    this.turnPart,
    this.orderSource,
    this.isCurrentRecommendation = false,
    this.historicalRecommendation,
    this.groupProvenance,
  });

  /// Stable identity for de-duplication and scroll anchoring: the server
  /// message id for restored history, otherwise a local id.
  final String id;
  final String role;
  final String text;
  final RecommendationResponse? recommendation;
  final AssistantExplanation? explanation;
  final bool isError;
  final String? recommendationSessionId;
  final int? recommendationSessionRevision;
  final String? messageId;
  final int? turn;
  final int? turnPart;
  final AssistantMessageOrderSource? orderSource;

  /// The server verified that this exact message produced the session's
  /// current recommendation reference.
  final bool isCurrentRecommendation;

  /// Restored history only (Phase 3F): Place IDs this earlier recommendation
  /// showed. Display only; Select for Group uses [groupProvenance], which the
  /// server resolves (Phase 3F.2B).
  final AssistantHistoricalRecommendation? historicalRecommendation;

  /// Phase 3F.2B: the exact server message and generation these cards came
  /// from, when the server supplied it. Lets earlier live and restored cards
  /// ask the server to resolve them for Group Dining; null keeps the
  /// latest-only behaviour.
  final AssistantRecommendationProvenance? groupProvenance;

  AssistantChatEntry withoutCurrentRecommendation() => AssistantChatEntry(
    id: id,
    role: role,
    text: text,
    recommendation: recommendation,
    explanation: explanation,
    isError: isError,
    recommendationSessionId: recommendationSessionId,
    recommendationSessionRevision: recommendationSessionRevision,
    messageId: messageId,
    turn: turn,
    turnPart: turnPart,
    orderSource: orderSource,
    historicalRecommendation: historicalRecommendation,
    groupProvenance: groupProvenance,
  );
}

/// Outcome of a request for older messages.
enum AssistantOlderMessagesResult { loaded, nothingNew, failed, discarded }

class AssistantController {
  AssistantController(this.service);
  final AssistantService service;

  AssistantSessionSummary? session;
  List<AssistantSessionSummary> sessions = const [];
  List<AssistantChatEntry> entries = const [];
  bool isBusy = false;
  bool recommendationRefreshRequired = false;
  int _requestGeneration = 0;
  int _historyGeneration = 0;
  int _pageRequestId = 0;
  bool isLoadingMoreSessions = false;
  String? nextSessionCursor;
  bool _valid = true;

  /// Paged message history of the open conversation.
  int? olderMessagesCursor;
  bool isLoadingOlderMessages = false;
  String? olderMessagesError;
  AssistantHistoryIncomplete? historyIncomplete;

  /// A recommendation saved in the legacy full format. It has no verified
  /// message association, so it is shown on its own and never offers
  /// Select for Group.
  RecommendationResponse? savedRecommendation;

  int _conversationEpoch = 0;
  int _olderRequestId = 0;
  int _localIds = 0;
  bool _liveRecommendationSinceLoad = false;

  /// The last message, when sending it failed. Nothing resends it.
  String? get failedMessage => _failedMessage;
  String? _failedMessage;
  Set<String> _failedEntryIds = const {};

  /// Changes whenever the open conversation is replaced or cleared.
  int get conversationEpoch => _conversationEpoch;

  void _resetConversationPaging() {
    _conversationEpoch++;
    _olderRequestId++;
    isLoadingOlderMessages = false;
    olderMessagesError = null;
    olderMessagesCursor = null;
    historyIncomplete = null;
    savedRecommendation = null;
    _liveRecommendationSinceLoad = false;
    _clearFailedMessage();
  }

  void _clearFailedMessage() {
    _failedMessage = null;
    _failedEntryIds = const {};
  }

  String _localId() => 'local:${++_localIds}';

  int _begin() {
    final generation = ++_requestGeneration;
    _historyGeneration++;
    _pageRequestId++;
    isLoadingMoreSessions = false;
    isBusy = true;
    return generation;
  }

  bool _current(int generation) => _valid && generation == _requestGeneration;

  void invalidate() {
    _valid = false;
    _requestGeneration++;
    _historyGeneration++;
    _pageRequestId++;
    isLoadingMoreSessions = false;
    nextSessionCursor = null;
    _resetConversationPaging();
    isBusy = false;
    session = null;
    sessions = const [];
    entries = const [];
    recommendationRefreshRequired = false;
  }

  Future<void> initialize() async {
    if (isBusy || !_valid) return;
    final generation = _begin();
    try {
      final historyGeneration = _historyGeneration + 1;
      await refreshSessions();
      if (!_current(generation) || historyGeneration != _historyGeneration) {
        return;
      }
      if (sessions.isEmpty) {
        await newChat();
      } else {
        await resume(sessions.first.sessionId);
      }
    } finally {
      if (_current(generation)) isBusy = false;
    }
  }

  Future<void> newChat() async {
    if (!_valid) return;
    final generation = _begin();
    _resetConversationPaging();
    try {
      final response = await service.send(const AssistantNewChatRequest());
      if (!_current(generation)) return;
      session = response.session;
      entries = const [];
      recommendationRefreshRequired = false;
      await refreshSessions();
    } catch (_) {
      if (_current(generation)) rethrow;
    } finally {
      if (_current(generation)) isBusy = false;
    }
  }

  Future<void> refreshSessions() async {
    if (!_valid) return;
    final generation = ++_historyGeneration;
    _pageRequestId++;
    isLoadingMoreSessions = false;
    try {
      final response = await service.send(
        const AssistantListChatsPageRequest(),
      );
      if (_valid && generation == _historyGeneration) {
        if (response.status != AssistantResponseStatus.sessionPage &&
            response.status != AssistantResponseStatus.sessionList) {
          throw const AssistantServiceException(
            kind: AssistantServiceErrorKind.malformedResponse,
            message: 'Unable to load chat history.',
          );
        }
        sessions = response.sessions;
        nextSessionCursor = response.nextCursor;
      }
    } catch (_) {
      if (_valid && generation == _historyGeneration) rethrow;
    }
  }

  Future<void> loadMoreSessions() async {
    final cursor = nextSessionCursor;
    if (!_valid || cursor == null || isLoadingMoreSessions) return;
    final historyGeneration = _historyGeneration;
    final requestId = ++_pageRequestId;
    isLoadingMoreSessions = true;
    try {
      final response = await service.send(
        AssistantListChatsPageRequest(cursor: cursor),
      );
      if (!_valid ||
          historyGeneration != _historyGeneration ||
          requestId != _pageRequestId) {
        return;
      }
      if (response.status != AssistantResponseStatus.sessionPage) {
        throw const AssistantServiceException(
          kind: AssistantServiceErrorKind.malformedResponse,
          message: 'Unable to load more chats.',
        );
      }
      final ids = sessions.map((item) => item.sessionId).toSet();
      sessions = [
        ...sessions,
        ...response.sessions.where((item) => ids.add(item.sessionId)),
      ];
      nextSessionCursor = response.nextCursor;
    } catch (_) {
      if (_valid &&
          historyGeneration == _historyGeneration &&
          requestId == _pageRequestId) {
        rethrow;
      }
    } finally {
      if (requestId == _pageRequestId) isLoadingMoreSessions = false;
    }
  }

  Future<bool> renameChat(String sessionId, String title) async {
    if (!_valid) return false;
    final requestGeneration = _requestGeneration;
    final historyGeneration = ++_historyGeneration;
    _pageRequestId++;
    isLoadingMoreSessions = false;
    try {
      final response = await service.send(
        AssistantRenameChatRequest(sessionId, title),
      );
      if (!_valid ||
          requestGeneration != _requestGeneration ||
          historyGeneration != _historyGeneration) {
        return false;
      }
      if (response.status != AssistantResponseStatus.sessionRenamed ||
          response.session?.sessionId != sessionId) {
        throw const AssistantServiceException(
          kind: AssistantServiceErrorKind.malformedResponse,
          message: 'Unable to rename this chat. Please try again.',
        );
      }
      sessions = [
        for (final item in sessions)
          if (item.sessionId == sessionId) response.session! else item,
      ];
      if (session?.sessionId == sessionId) session = response.session;
      return true;
    } catch (_) {
      if (_valid &&
          requestGeneration == _requestGeneration &&
          historyGeneration == _historyGeneration) {
        rethrow;
      }
      return false;
    }
  }

  /// Opens [sessionId]. The displayed conversation, its cursor, notices and
  /// recommendation state are replaced only after the requested conversation
  /// loads and the request is still current; a failure leaves them intact.
  /// An older-page request still in flight for the displayed conversation is
  /// invalidated by the replacement (epoch change), and otherwise completes
  /// into the conversation that is still shown.
  Future<void> resume(String sessionId) async {
    if (!_valid) return;
    final generation = _begin();
    try {
      AssistantResponse response;
      try {
        response = await service.send(
          AssistantLoadMessagesPageRequest(sessionId),
        );
      } on AssistantServiceException catch (error) {
        // A backend without message paging rejects the action; fall back to
        // the original unpaged request.
        if (!_current(generation) ||
            error.kind != AssistantServiceErrorKind.invalidRequest) {
          rethrow;
        }
        response = await service.send(AssistantResumeChatRequest(sessionId));
      }
      if (!_current(generation)) return;
      final paged = response.status == AssistantResponseStatus.messagePage;
      if ((!paged &&
              response.status != AssistantResponseStatus.sessionLoaded) ||
          response.session?.sessionId != sessionId) {
        throw const AssistantServiceException(
          kind: AssistantServiceErrorKind.malformedResponse,
          message: 'The assistant response could not be read.',
        );
      }
      // Validated and current: only now replace the displayed conversation.
      _resetConversationPaging();
      session = response.session;
      recommendationRefreshRequired = response.recommendationRefreshRequired;
      savedRecommendation = recommendationRefreshRequired
          ? null
          : response.lastRecommendation;
      olderMessagesCursor = paged ? response.olderCursor : null;
      historyIncomplete = paged ? response.historyIncomplete : null;
      entries = _currentRecommendationConsistent(
        response.messages.map(_restoredEntry).toList(growable: false),
      );
    } catch (_) {
      if (_current(generation)) rethrow;
    } finally {
      if (_current(generation)) isBusy = false;
    }
  }

  /// Loads the page before the oldest loaded turn and prepends it.
  ///
  /// The response is discarded if the conversation was replaced, the account
  /// changed, or a newer page request started. Failures keep every loaded
  /// message and leave the cursor in place for a retry.
  Future<AssistantOlderMessagesResult> loadOlderMessages() async {
    final cursor = olderMessagesCursor;
    final sessionId = session?.sessionId;
    if (!_valid ||
        cursor == null ||
        sessionId == null ||
        isLoadingOlderMessages) {
      return AssistantOlderMessagesResult.discarded;
    }
    final epoch = _conversationEpoch;
    final requestId = ++_olderRequestId;
    bool live() =>
        _valid &&
        epoch == _conversationEpoch &&
        requestId == _olderRequestId &&
        session?.sessionId == sessionId;
    isLoadingOlderMessages = true;
    olderMessagesError = null;
    try {
      final response = await service.send(
        AssistantLoadMessagesPageRequest(sessionId, beforeTurn: cursor),
      );
      if (!live()) return AssistantOlderMessagesResult.discarded;
      final messages = response.messages;
      // An older page must end exactly before the cursor, so no turn is
      // skipped, and must hand back a strictly older cursor.
      if (response.status != AssistantResponseStatus.messagePage ||
          response.session?.sessionId != sessionId ||
          (messages.isNotEmpty && messages.last.turn != cursor - 1) ||
          (response.olderCursor != null && response.olderCursor! >= cursor)) {
        throw const AssistantServiceException(
          kind: AssistantServiceErrorKind.malformedResponse,
          message: 'Earlier messages could not be read.',
        );
      }
      final known = entries.map((entry) => entry.id).toSet();
      final older = messages
          .map(_restoredEntry)
          .where((entry) => known.add(entry.id))
          .toList(growable: false);
      entries = _currentRecommendationConsistent([...older, ...entries]);
      olderMessagesCursor = response.olderCursor;
      historyIncomplete = response.historyIncomplete ?? historyIncomplete;
      return older.isEmpty
          ? AssistantOlderMessagesResult.nothingNew
          : AssistantOlderMessagesResult.loaded;
    } on AssistantServiceException catch (error) {
      if (live()) olderMessagesError = error.message;
      return live()
          ? AssistantOlderMessagesResult.failed
          : AssistantOlderMessagesResult.discarded;
    } finally {
      if (requestId == _olderRequestId) isLoadingOlderMessages = false;
    }
  }

  AssistantChatEntry _restoredEntry(AssistantSessionMessage message) {
    final provenance = message.groupSelectionProvenance;
    return AssistantChatEntry(
      id: message.messageId ?? _localId(),
      role: message.role,
      text: message.text,
      explanation: message.explanation,
      messageId: message.messageId,
      turn: message.turn,
      turnPart: message.turnPart,
      orderSource: message.orderSource,
      isCurrentRecommendation:
          message.currentRecommendation &&
          message.isRecommendationMessage &&
          !_liveRecommendationSinceLoad,
      historicalRecommendation: message.historicalRecommendation,
      // Restored pages always belong to the displayed conversation.
      recommendationSessionId: provenance == null ? null : session?.sessionId,
      groupProvenance: provenance,
    );
  }

  /// At most one message may carry the current-recommendation marker. If
  /// pages disagree (the reference changed between requests), none is kept.
  List<AssistantChatEntry> _currentRecommendationConsistent(
    List<AssistantChatEntry> next,
  ) {
    final marked = next.where((entry) => entry.isCurrentRecommendation);
    if (marked.length <= 1) return next;
    return [for (final entry in next) entry.withoutCurrentRecommendation()];
  }

  Future<void> deleteChat(String sessionId) async {
    if (!_valid) return;
    final generation = _begin();
    ++_historyGeneration;
    if (session?.sessionId == sessionId) {
      // Discard any in-flight older page; keep the cursor in case this fails.
      _olderRequestId++;
      isLoadingOlderMessages = false;
    }
    try {
      await service.send(AssistantDeleteChatRequest(sessionId));
      if (!_current(generation)) return;
      if (session?.sessionId == sessionId) {
        session = null;
        entries = const [];
        _resetConversationPaging();
      }
      await refreshSessions();
      if (!_current(generation)) return;
      if (session == null) {
        if (sessions.isEmpty) {
          await newChat();
        } else {
          await resume(sessions.first.sessionId);
        }
      }
    } catch (_) {
      if (_current(generation)) rethrow;
    } finally {
      if (_current(generation)) isBusy = false;
    }
  }

  Future<bool> sendMessage(
    String rawMessage, {
    RecommendationOrigin? origin,
  }) async {
    final message = rawMessage.trim();
    if (message.isEmpty || isBusy || session == null || !_valid) return false;
    final generation = _begin();
    final sessionId = session!.sessionId;
    final revision = session!.revision;
    // Retrying the same message replaces its failed attempt.
    final replaced = message == _failedMessage
        ? _failedEntryIds
        : const <String>{};
    _clearFailedMessage();
    final userEntryId = _localId();
    entries = [
      for (final entry in entries)
        if (!replaced.contains(entry.id)) entry,
      AssistantChatEntry(id: userEntryId, role: 'user', text: message),
    ];
    try {
      final response = await service.send(
        AssistantTurnRequest(
          sessionId: sessionId,
          expectedRevision: revision,
          message: message,
          origin: origin,
        ),
      );
      if (!_current(generation) || session?.sessionId != sessionId) {
        return false;
      }
      session = response.session ?? session;
      if (response.status == AssistantResponseStatus.recommendation ||
          response.status == AssistantResponseStatus.noResults) {
        recommendationRefreshRequired = false;
        // A newer recommendation supersedes any restored one.
        _liveRecommendationSinceLoad = true;
        savedRecommendation = null;
        entries = [
          for (final entry in entries)
            entry.isCurrentRecommendation
                ? entry.withoutCurrentRecommendation()
                : entry,
        ];
      }
      entries = [...entries, _entryFor(response)];
      return true;
    } on AssistantServiceException catch (error) {
      if (_current(generation) && session?.sessionId == sessionId) {
        final errorEntryId = _localId();
        _failedMessage = message;
        _failedEntryIds = {userEntryId, errorEntryId};
        entries = [
          ...entries,
          AssistantChatEntry(
            id: errorEntryId,
            role: 'assistant',
            text: error.message,
            isError: true,
          ),
        ];
      }
      return false;
    } finally {
      if (_current(generation)) isBusy = false;
    }
  }

  AssistantChatEntry _entryFor(AssistantResponse response) {
    final entry = _liveEntryFor(response);
    return AssistantChatEntry(
      id: _localId(),
      role: entry.role,
      text: entry.text,
      recommendation: entry.recommendation,
      explanation: entry.explanation,
      isError: entry.isError,
      recommendationSessionId: entry.recommendationSessionId,
      recommendationSessionRevision: entry.recommendationSessionRevision,
      groupProvenance: entry.groupProvenance,
    );
  }

  AssistantChatEntry _liveEntryFor(AssistantResponse response) {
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
        groupProvenance: response.recommendationReference,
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
