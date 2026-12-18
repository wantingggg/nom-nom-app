import '../../models/assistant_models.dart';
import '../../models/recommendation_request.dart';
import '../../models/recommendation_response.dart';
import '../../services/assistant_service.dart';
import 'assistant_followup_answers.dart';
import 'assistant_historical_recommendations.dart';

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
    this.answerCards = const [],
    this.recommendationPositions,
    this.parts,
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

  /// Cards of an answer or a "more options" batch. Live only, from details
  /// already in memory; each keeps its own search and provenance.
  final List<AssistantShownItem> answerCards;

  /// Positions of [recommendation] to show, when not simply its first five.
  final List<int>? recommendationPositions;

  /// [text] with its bold parts. Only for answers written by the app.
  final List<AssistantTextPart>? parts;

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
    answerCards: answerCards,
    recommendationPositions: recommendationPositions,
    parts: parts,
  );
}

/// A message that could not be sent, and the exact state it was sent against.
typedef _FailedMessage = ({
  String text,
  String sessionId,
  int revision,
  Set<String> entryIds,
  String? retryEntryId,
});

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

  /// Searches of the open conversation whose details are still in memory,
  /// oldest first. Dropped with the conversation or the account.
  List<AssistantShownList> _searches = [];

  /// False once this server has rejected the follow-up request fields.
  bool _serverSupportsClient = true;

  /// The last message, when sending it failed. Nothing resends it unless the
  /// user asks.
  String? get failedMessage => _failed?.text;
  _FailedMessage? _failed;

  /// The error that offers "Try again", when sending again could work.
  String? get retryEntryId => _failed?.retryEntryId;

  /// The last message, when the server does not have it: for the input box.
  String? get unsentMessage => _failed?.text ?? _unsentAfterReload;
  String? _unsentAfterReload;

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
    _searches = [];
    _clearFailedMessage();
  }

  void _clearFailedMessage() {
    _failed = null;
    _unsentAfterReload = null;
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
          message: 'Sorry, I couldn\'t read that chat. Let\'s try again.',
        );
      }
      // Validated and current: only now replace the displayed conversation.
      _showLoaded(response);
    } catch (_) {
      if (_current(generation)) rethrow;
    } finally {
      if (_current(generation)) isBusy = false;
    }
  }

  void _showLoaded(AssistantResponse response) {
    final paged = response.status == AssistantResponseStatus.messagePage;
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
    AssistantCurrentLocation? location,
    Future<AssistantCurrentLocation?> Function()? refreshLocation,
  }) async {
    final message = rawMessage.trim();
    if (message.isEmpty || isBusy || session == null || !_valid) return false;
    final generation = _begin();
    final sessionId = session!.sessionId;
    // Retrying the same message replaces its failed attempt. It is sent
    // against the same revision, so the server refuses it if the first
    // attempt was saved after all or the chat has moved on.
    final retried = _failed?.text == message && _failed?.sessionId == sessionId
        ? _failed
        : null;
    final revision = retried?.revision ?? session!.revision;
    final replaced = retried?.entryIds ?? const <String>{};
    _clearFailedMessage();
    final userEntryId = _localId();
    entries = [
      for (final entry in entries)
        if (!replaced.contains(entry.id)) entry,
      AssistantChatEntry(id: userEntryId, role: 'user', text: message),
    ];
    try {
      final response = await _sendTurn(
        (client) => AssistantTurnRequest(
          sessionId: sessionId,
          expectedRevision: revision,
          message: message,
          origin: origin,
          client: client,
        ),
        location,
        () => _current(generation),
      );
      if (!_current(generation) || session?.sessionId != sessionId) {
        return false;
      }
      var measuredFrom = location;
      if (_measuresFromUser(response) &&
          !(location?.isReliableAt(DateTime.now()) ?? false) &&
          refreshLocation != null) {
        measuredFrom = await refreshLocation();
        if (!_current(generation) || session?.sessionId != sessionId) {
          return false;
        }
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
      _trackSearch(response);
      entries = [...entries, ..._entriesFor(response, measuredFrom)];
      return true;
    } on AssistantServiceException catch (error) {
      bool live() => _current(generation) && session?.sessionId == sessionId;
      if (!live()) return false;
      var shown = error;
      if (retried != null && error.kind == AssistantServiceErrorKind.conflict) {
        final reloaded = await _loadAfterConflict(sessionId);
        if (!live()) return false;
        if (reloaded != null) {
          return _showAfterConflict(reloaded, message, revision);
        }
        // Still unknown whether it was saved. Trying again is safe.
        shown = const AssistantServiceException(
          kind: AssistantServiceErrorKind.unavailable,
          message:
              'Sorry, I couldn\'t check whether your message went through. '
              'Let\'s try again.',
        );
      }
      final errorEntryId = _localId();
      _failed = (
        text: message,
        sessionId: sessionId,
        revision: revision,
        entryIds: {userEntryId, errorEntryId},
        retryEntryId: shown.isRetryable ? errorEntryId : null,
      );
      entries = [
        ...entries,
        AssistantChatEntry(
          id: errorEntryId,
          role: 'assistant',
          text: shown.message,
          isError: true,
        ),
      ];
      return false;
    } finally {
      if (_current(generation)) isBusy = false;
    }
  }

  Future<AssistantResponse?> _loadAfterConflict(String sessionId) async {
    try {
      final response = await service.send(
        AssistantLoadMessagesPageRequest(sessionId),
      );
      return response.status == AssistantResponseStatus.messagePage &&
              response.session?.sessionId == sessionId
          ? response
          : null;
    } on AssistantServiceException {
      return null;
    }
  }

  /// A retry was refused because the chat has moved on. Shows the chat as it
  /// is saved; the message is there when the first attempt did go through.
  bool _showAfterConflict(
    AssistantResponse response,
    String message,
    int revision,
  ) {
    final saved = response.messages.any(
      (item) =>
          item.role == 'user' &&
          item.turn == revision + 1 &&
          item.text.trim() == message,
    );
    _showLoaded(response);
    if (!saved) _unsentAfterReload = message;
    entries = [
      ...entries,
      AssistantChatEntry(
        id: _localId(),
        role: 'assistant',
        text: saved
            ? 'Good news, your message had already gone through, so I\'ve '
                  'refreshed the chat instead of sending it twice. If an answer '
                  'looks shorter than you expected, just ask me again.'
            : 'This chat was updated somewhere else, so I\'ve refreshed it and '
                  'haven\'t sent your message. Please take a quick look before '
                  'sending it again.',
      ),
    ];
    return saved;
  }

  /// Sends a turn with what the app still holds. A server from before
  /// follow-up support rejects the extra fields before doing any work, so the
  /// same turn is sent once more without them.
  Future<AssistantResponse> _sendTurn(
    AssistantTurnRequest Function(AssistantClientContext? client) request,
    AssistantCurrentLocation? location,
    bool Function() isCurrent,
  ) async {
    if (!_serverSupportsClient) return service.send(request(null));
    final live = _searches.lastOrNull?.segments.lastOrNull;
    final reliable = location?.isReliableAt(DateTime.now()) ?? false;
    final origin = live?.response.origin;
    try {
      return await service.send(
        request(
          AssistantClientContext(
            generationId: live?.provenance?.generationId,
            searchOrigin: origin,
            latitude: reliable ? location!.latitude : null,
            longitude: reliable ? location!.longitude : null,
          ),
        ),
      );
    } on AssistantServiceException catch (error) {
      if (error.kind != AssistantServiceErrorKind.invalidRequest ||
          !isCurrent()) {
        rethrow;
      }
      final response = await service.send(request(null));
      _serverSupportsClient = false;
      return response;
    }
  }

  /// Whether answering needs the user's own position.
  bool _measuresFromUser(AssistantResponse response) {
    final followup = response.followup;
    return followup != null &&
        !followup.isDetails &&
        followup.metric == AssistantMetric.nearest &&
        followup.distanceFrom != AssistantDistanceFrom.searchArea;
  }

  /// Keeps the lists that follow-ups refer to in step with the server.
  void _trackSearch(AssistantResponse response) {
    if (response.conversationReset) _searches = [];
    switch (response.status) {
      case AssistantResponseStatus.recommendation:
        final segment = AssistantListSegment(
          response.recommendation!,
          provenance: response.recommendationReference,
          display: response.display,
        );
        final current = _searches.lastOrNull;
        if (response.additionalSearch != null && current != null) {
          current.segments.add(segment);
        } else {
          _searches.add(
            AssistantShownList([
              segment,
            ], isPartial: response.additionalSearch != null),
          );
        }
      case AssistantResponseStatus.noResults ||
          AssistantResponseStatus.priorityConflict:
        // An older list must not pass for the latest search.
        _searches.add(AssistantShownList([]));
      default:
        break;
    }
  }

  List<AssistantChatEntry> _entriesFor(
    AssistantResponse response,
    AssistantCurrentLocation? location,
  ) {
    AssistantChatEntry answer(AssistantAnswer answer) => AssistantChatEntry(
      id: _localId(),
      role: 'assistant',
      text: answer.text,
      parts: answer.parts,
      answerCards: answer.cards,
      recommendationSessionId: response.session?.sessionId,
    );
    final turn = response.session?.revision ?? 0;
    if (response.followup case final followup?) {
      return [
        answer(
          answerAssistantFollowup(
            followup,
            _searches,
            location: location,
            turn: turn,
          ),
        ),
      ];
    }
    if (response.more case final more?) return [_moreEntry(response, more)];
    final entry = _entryFor(response);
    final focus = response.answerFocus;
    final segment = _searches.lastOrNull?.segments.lastOrNull;
    if (focus == null ||
        response.status != AssistantResponseStatus.recommendation ||
        segment == null ||
        segment.items.isEmpty) {
      return [entry];
    }
    // The search asked one question, so answer it before the usual list. The
    // answer brings its own card only when the list below does not have it.
    final items = [
      for (final item in segment.items) AssistantShownItem(item, segment, 1),
    ];
    final result = answerAssistantMetric(
      focus,
      items,
      scope: 'the ${items.length} matches I found',
      justSearched: true,
      turn: turn,
    );
    final display = response.display;
    return [
      answer(
        display == null
            ? result
            : result.withCards([
                for (final position in display.answer) items[position],
              ]),
      ),
      if (display == null || display.list.isNotEmpty) entry,
    ];
  }

  AssistantChatEntry _moreEntry(
    AssistantResponse response,
    AssistantMoreResults more,
  ) {
    final segment = _searches.lastOrNull?.segments.lastOrNull;
    final ids = [
      ...more.places.mainPlaceIds,
      ...more.places.alternativePlaceIds,
    ];
    final live =
        segment != null &&
        segment.provenance?.generationId == more.places.generationId &&
        more.positions.indexed.every(
          (entry) =>
              entry.$2 < segment.items.length &&
              segment.items[entry.$2].restaurant.placeId == ids[entry.$1] &&
              !segment.batches.any((batch) => batch.contains(entry.$2)),
        );
    if (live) {
      final next = [
        for (final position in more.positions) segment.items[position],
      ];
      segment.batches.add(more.positions);
      final batch = _searches.last.shownItems.last.batch;
      return AssistantChatEntry(
        id: _localId(),
        role: 'assistant',
        text:
            '${const ['Of course! ', ''][(response.session?.revision ?? 0) % 2]}'
            '${next.length == 1 ? 'Here\'s one more option' : 'Here are ${_countWord(next.length)} more options'} '
            'from the same search.',
        recommendationSessionId: response.session?.sessionId,
        answerCards: [
          for (final item in next)
            AssistantShownItem(
              item,
              segment,
              batch,
              provenance: response.recommendationReference,
            ),
        ],
      );
    }
    // Reopened chat: the same IDs-only section as other earlier messages.
    return AssistantChatEntry(
      id: _localId(),
      role: 'assistant',
      text:
          'There are more options in this earlier list. Tap below to load '
          'their current details.',
      historicalRecommendation: more.places,
      recommendationSessionId: response.session?.sessionId,
      groupProvenance: response.recommendationReference,
    );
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
      parts: entry.parts,
      recommendationSessionId: entry.recommendationSessionId,
      recommendationSessionRevision: entry.recommendationSessionRevision,
      groupProvenance: entry.groupProvenance,
      recommendationPositions: response.display?.list,
    );
  }

  static String _countWord(int count) => switch (count) {
    2 => 'two',
    3 => 'three',
    4 => 'four',
    5 => 'five',
    _ => '$count',
  };

  /// Says how many cards follow, without promising that each one fits fully:
  /// alternatives are labelled on their own cards.
  String _recommendationText(AssistantResponse response) {
    final recommendation = response.recommendation!;
    final total =
        recommendation.mainResults.length + recommendation.alternatives.length;
    final count =
        response.display?.list.length ??
        (total < assistantRecommendationDisplayLimit
            ? total
            : assistantRecommendationDisplayLimit);
    final other = response.display?.answer.isNotEmpty ?? false;
    if (other) {
      return count == 1
          ? 'Here\'s another option based on your preferences.'
          : 'Here are ${_countWord(count)} other options based on your '
                'preferences.';
    }
    final first = (response.session?.revision ?? 0).isEven;
    if (count == 1) {
      return first
          ? 'Here you go! I found one place based on your preferences.'
          : 'I found one place for you, based on your preferences.';
    }
    return first
        ? 'Here you go! These ${_countWord(count)} are based on your '
              'preferences.'
        : 'I found some places for you! Here are ${_countWord(count)} based on '
              'your preferences.';
  }

  /// Says when the cards include places that don't clearly match the request.
  String _withBroaderNotice(AssistantResponse response, String text) {
    final recommendation = response.recommendation!;
    final results = [
      ...recommendation.mainResults,
      ...recommendation.alternatives,
    ];
    final shown = switch (response.display?.list) {
      final positions? => [for (final position in positions) results[position]],
      null => results.take(assistantRecommendationDisplayLimit).toList(),
    };
    final broader = shown.where((item) => item.broaderSuggestion).length;
    if (broader == 0) return text;
    return broader == shown.length
        ? '$text I couldn\'t find a clear match for what you asked, so these '
              'are broader suggestions.'
        : '$text The ones marked "Broader suggestion" aren\'t clear matches '
              'for what you asked.';
  }

  AssistantChatEntry _liveEntryFor(AssistantResponse response) {
    return switch (response.status) {
      AssistantResponseStatus.clarification => AssistantChatEntry(
        role: 'assistant',
        text: response.question ?? 'Could you clarify what you mean?',
      ),
      AssistantResponseStatus.recommendation => AssistantChatEntry(
        role: 'assistant',
        text: _withBroaderNotice(response, switch (response.additionalSearch) {
          null => _recommendationText(response),
          'wider_area' =>
            'I looked a little further away and found these for you. They were '
                'ranked separately, so their Match scores can\'t be compared '
                'with the earlier ones.',
          _ =>
            'I had another look with the same preferences and found these. '
                'They were ranked separately, so their Match scores can\'t be '
                'compared with the earlier ones.',
        }),
        recommendation: response.recommendation,
        recommendationSessionId: response.session?.sessionId,
        recommendationSessionRevision: response.session?.revision,
        groupProvenance: response.recommendationReference,
      ),
      AssistantResponseStatus.noResults => AssistantChatEntry(
        role: 'assistant',
        text:
            'I couldn\'t find a place that fits everything you asked for. '
            'Shall we change one thing, like the cuisine, budget or area?',
        recommendation: response.recommendation,
      ),
      AssistantResponseStatus.priorityConflict => AssistantChatEntry(
        role: 'assistant',
        text:
            response.recommendation?.error?.message ??
            'Those priorities pull in different directions. Which one matters '
                'most to you?',
      ),
      AssistantResponseStatus.explanation => AssistantChatEntry(
        role: 'assistant',
        text: response.explanation?.title ?? 'Here\'s the explanation.',
        explanation: response.explanation,
      ),
      AssistantResponseStatus.controlledError => AssistantChatEntry(
        role: 'assistant',
        text:
            response.errorMessage ??
            'Sorry, I couldn\'t complete that request.',
        isError: true,
      ),
      _ => const AssistantChatEntry(
        role: 'assistant',
        text: 'The chat was updated.',
      ),
    };
  }
}
