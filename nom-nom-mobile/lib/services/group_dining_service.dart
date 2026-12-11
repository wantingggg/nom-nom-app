// Public constructor parameter names remain stable for existing callers.
// ignore_for_file: prefer_initializing_formals
import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'group_selection_request.dart';
import 'assistant_group_selection_request.dart';
import 'group_vote_request.dart';

class GroupDiningService {
  GroupDiningService({
    FirebaseFirestore? firestore,
    FirebaseFunctions? functions,
    FirebaseAuth? auth,
    Future<Object?> Function(
      String region,
      String name,
      Map<String, dynamic> data,
    )?
    recommendationTransport,
    String? Function()? currentUserId,
    Stream<String?>? accountChangesStream,
    Future<Object?> Function(String, String, Map<String, dynamic>)?
    votingTransport,
  }) : _firestore = firestore,
       _functions = functions,
       _auth = auth,
       _recommendationTransport = recommendationTransport,
       _currentUserId = currentUserId,
       _accountChangesStream = accountChangesStream,
       _votingTransport = votingTransport;

  final FirebaseFirestore? _firestore;
  final FirebaseFunctions? _functions;
  final FirebaseAuth? _auth;
  final Future<Object?> Function(String, String, Map<String, dynamic>)?
  _recommendationTransport;
  final String? Function()? _currentUserId;
  final Stream<String?>? _accountChangesStream;
  final Future<Object?> Function(String, String, Map<String, dynamic>)?
  _votingTransport;
  final Map<
    String,
    _SharedAssistantWatch<DocumentSnapshot<Map<String, dynamic>>>
  >
  _assistantGroups = {};
  final Map<
    String,
    _SharedAssistantWatch<DocumentSnapshot<Map<String, dynamic>>>
  >
  _assistantSelections = {};

  Stream<DocumentSnapshot<Map<String, dynamic>>> assistantGroup(String id) =>
      _assistantGroups
          .putIfAbsent('$uid:$id', () => _SharedAssistantWatch(() => group(id)))
          .stream;

  Stream<DocumentSnapshot<Map<String, dynamic>>> assistantSelection(
    String id,
  ) => _assistantSelections
      .putIfAbsent('$uid:$id', () => _SharedAssistantWatch(() => selection(id)))
      .stream;

  void suspendAssistantWatches() {
    for (final watch in _assistantGroups.values) {
      watch.suspend();
    }
    for (final watch in _assistantSelections.values) {
      watch.suspend();
    }
  }

  final Map<String, Future<Map<String, dynamic>>> _assistantStatusRequests = {};
  Future<Map<String, dynamic>> assistantSelectionStatus(String id) {
    final key = '$uid:$id';
    final pending = _assistantStatusRequests[key];
    if (pending != null) return pending;
    final request = selectionStatus(id);
    _assistantStatusRequests[key] = request;
    return request.whenComplete(() {
      if (identical(_assistantStatusRequests[key], request)) {
        _assistantStatusRequests.remove(key);
      }
    });
  }

  static const region = 'asia-southeast1';
  FirebaseFirestore get db => _firestore ?? FirebaseFirestore.instance;
  FirebaseFunctions get functions =>
      _functions ?? FirebaseFunctions.instanceFor(region: region);
  FirebaseAuth get auth => _auth ?? FirebaseAuth.instance;

  String get uid =>
      (_currentUserId != null ? _currentUserId() : auth.currentUser?.uid) ??
      (throw StateError('Please sign in first.'));
  String get _key => 'group_dining_active_$uid';
  Future<String?> savedGroup() async {
    final key = _key;
    return (await SharedPreferences.getInstance()).getString(key);
  }

  Future<void> remember(String? id) async {
    final key = _key;
    final prefs = await SharedPreferences.getInstance();
    if (id == null) {
      await prefs.remove(key);
    } else {
      await prefs.setString(key, id);
    }
  }

  Future<String> call(Map<String, dynamic> data) async {
    uid;
    final result = await functions
        .httpsCallable('groupDiningV1')
        .call<Map<String, dynamic>>(data);
    final id = result.data['groupId'];
    if (id is! String || id.isEmpty) {
      throw StateError('Invalid group response.');
    }
    return id;
  }

  Future<String?> activeGroup() async {
    final account = uid;
    final response = await functions.httpsCallable('groupDiningV1').call({
      'action': 'active',
    });
    if (uid != account) throw StateError('Account changed.');
    final data = response.data;
    if (data is! Map ||
        (data['groupId'] != null && data['groupId'] is! String)) {
      throw StateError('Invalid group response.');
    }
    return data['groupId'] as String?;
  }

  Future<String> groupName(String groupId) => _guardSession(() async {
    final snapshot = await db.collection('groups').doc(groupId).get();
    final value = snapshot.data()?['name'];
    return value is String && value.trim().isNotEmpty ? value : 'your group';
  });

  Future<Map<String, dynamic>> recommendations(
    String action,
    String id,
  ) => _guardSession(() async {
    final data = {'action': action, 'groupId': id};
    final result = _recommendationTransport != null
        ? await _recommendationTransport(region, 'groupRecommendationsV1', data)
        : (await functions.httpsCallable('groupRecommendationsV1').call(data))
              .data;
    if (result is! Map) {
      throw StateError('Invalid recommendation response.');
    }
    return Map<String, dynamic>.from(result);
  });

  Future<Map<String, dynamic>> selectRestaurant(
    GroupSelectionRequest request,
  ) => _guardSession(() async {
    final result = _votingTransport != null
        ? await _votingTransport(region, 'groupVotingV1', request.toMap())
        : (await functions.httpsCallable('groupVotingV1').call(request.toMap()))
              .data;
    if (result is! Map ||
        result['selectionId'] is! String ||
        result['generationId'] != request.generationId ||
        result['groupVersion'] != request.groupVersion) {
      throw StateError('Invalid selection response.');
    }
    return Map<String, dynamic>.from(result);
  });

  Future<Map<String, dynamic>> assistantSelectionContext({
    required String groupId,
    required String sessionId,
    required int sessionRevision,
    required String placeId,
  }) => _assistantCall(
    {
      'action': 'assistantContext',
      'groupId': groupId,
      'sessionId': sessionId,
      'sessionRevision': sessionRevision,
      'placeId': placeId,
    },
    (result) =>
        result['generationId'] is String &&
        result['messageId'] is String &&
        result['groupVersion'] is int &&
        result['hasUnknownDietaryRequirements'] is bool &&
        result['confirmed'] is bool,
  );

  /// Phase 3F.2B: eligibility for one card from an exact Assistant message.
  /// The server resolves [messageId] and [generationId] from the stored
  /// message; a response naming any other message is rejected here too.
  Future<Map<String, dynamic>> assistantSelectionContextForMessage({
    required String groupId,
    required String sessionId,
    required String messageId,
    required String generationId,
    required String placeId,
    int? sessionRevision,
  }) => _assistantCall(
    {
      'action': 'assistantContext',
      'groupId': groupId,
      'sessionId': sessionId,
      'messageId': messageId,
      'generationId': generationId,
      'placeId': placeId,
      // Lets a server without exact provenance fall back to the latest-only
      // revision check for the latest card.
      'sessionRevision': ?sessionRevision,
    },
    (result) =>
        result['generationId'] == generationId &&
        result['messageId'] == messageId &&
        result['groupVersion'] is int &&
        result['hasUnknownDietaryRequirements'] is bool &&
        result['confirmed'] is bool,
  );

  /// Whether AI Group Selection is switched on, from the server's
  /// authoritative feature document. Only an explicit boolean is accepted;
  /// any other response (including an older server) is an error.
  Future<bool> assistantSelectionFeatureEnabled() async {
    final result = await _assistantCall({
      'action': 'assistantFeature',
    }, (result) => result['enabled'] is bool);
    return result['enabled'] as bool;
  }

  Future<Map<String, dynamic>> selectAssistantRestaurant(
    AssistantGroupSelectionRequest request,
  ) => _assistantCall(
    request.toMap(),
    (result) =>
        result['selectionId'] is String &&
        ['assistant', 'group_recommendation'].contains(result['source']) &&
        result['unchanged'] is bool,
  );

  Future<Map<String, dynamic>> revalidateAssistant(
    String groupId,
    String selectionId,
  ) => _assistantCall({
    'action': 'revalidateAssistant',
    'groupId': groupId,
    'selectionId': selectionId,
  }, (result) => ['valid', 'invalidated'].contains(result['state']));

  Future<Map<String, dynamic>> readAssistantPlace(
    String groupId,
    String selectionId,
    String expectedPlaceId,
  ) => _assistantCall(
    {
      'action': 'readAssistantPlace',
      'groupId': groupId,
      'selectionId': selectionId,
    },
    (result) =>
        result['selectionId'] == selectionId &&
        result['placeId'] == expectedPlaceId &&
        result['source'] == 'assistant' &&
        ['current', 'unavailable'].contains(result['detailsStatus']) &&
        (result['detailsStatus'] == 'unavailable'
            ? result['details'] == null
            : result['details'] is Map &&
                  (result['details'] as Map)['placeId'] == expectedPlaceId),
  );

  Future<Map<String, dynamic>> _assistantCall(
    Map<String, dynamic> data,
    bool Function(Map result) valid,
  ) => _guardSession(() async {
    final result = _votingTransport != null
        ? await _votingTransport(region, 'groupVotingV1', data)
        : (await functions.httpsCallable('groupVotingV1').call(data)).data;
    if (result is! Map || !valid(result)) {
      throw StateError('Invalid assistant selection response.');
    }
    return Map<String, dynamic>.from(result);
  });

  Future<Map<String, dynamic>> vote(GroupVoteRequest request) =>
      _votingCall(request.toMap(), request.selectionId);

  Future<Map<String, dynamic>> confirmRestaurant(
    String groupId,
    String selectionId,
  ) => _votingCall({
    'action': 'confirm',
    'groupId': groupId,
    'selectionId': selectionId,
  }, selectionId);

  Future<Map<String, dynamic>> confirmVotingRound(
    String groupId,
    String selectionId,
    int round,
  ) => _votingCall({
    'action': 'confirm',
    'groupId': groupId,
    'selectionId': selectionId,
    'expectedVotingRound': round,
  }, selectionId);

  Future<Map<String, dynamic>> reopenVoting(
    String groupId,
    String selectionId,
    int round,
    String requestId,
  ) => _votingCall({
    'action': 'reopen',
    'groupId': groupId,
    'selectionId': selectionId,
    'expectedVotingRound': round,
    'requestId': requestId,
  }, selectionId);

  Future<Map<String, dynamic>> _votingCall(
    Map<String, dynamic> data,
    String selectionId,
  ) => _guardSession(() async {
    final result = _votingTransport != null
        ? await _votingTransport(region, 'groupVotingV1', data)
        : (await functions.httpsCallable('groupVotingV1').call(data)).data;
    if (result is! Map || result['selectionId'] != selectionId) {
      throw StateError('Invalid voting response.');
    }
    if (data['action'] == 'vote' &&
        (result['voteRevision'] is! int ||
            result['voteRevision'] !=
                (data['expectedVoteRevision'] as int) + 1)) {
      throw StateError('Invalid vote revision.');
    }
    if (data['action'] == 'reopen' &&
        (result['state'] != 'voting' ||
            result['votingRound'] !=
                (data['expectedVotingRound'] as int) + 1)) {
      throw StateError('Invalid reopen response.');
    }
    if (data['action'] == 'confirm' && result['state'] != 'confirmed') {
      throw StateError('Invalid confirmation response.');
    }
    return Map<String, dynamic>.from(result);
  });

  Stream<String?> get accountChanges =>
      _accountChangesStream ??
      (_currentUserId == null
          ? auth.authStateChanges().map((user) => user?.uid)
          : const Stream.empty());

  Future<T> _guardSession<T>(Future<T> Function() operation) async {
    final account = uid;
    var valid = true;
    final subscription = accountChanges.listen((current) {
      if (current != account) valid = false;
    }, onError: (_) => valid = false);
    try {
      final result = await operation();
      if (!valid || uid != account) {
        throw StateError('Authentication session changed.');
      }
      return result;
    } finally {
      await subscription.cancel();
    }
  }

  Future<Map<String, dynamic>> selectionStatus(String id) =>
      _guardSession(() async {
        final data = {'action': 'status', 'groupId': id};
        final result = _votingTransport != null
            ? await _votingTransport(region, 'groupVotingV1', data)
            : (await functions.httpsCallable('groupVotingV1').call(data)).data;
        if (result is! Map ||
            !['none', 'stale', 'pending', 'valid'].contains(result['state'])) {
          throw StateError('Invalid selection status.');
        }
        return Map<String, dynamic>.from(result);
      });

  Future<Map<String, dynamic>?> currentSelection(String id) async {
    final status = await selectionStatus(id);
    if (status['state'] == 'none' || status['state'] == 'stale') return null;
    if (status['state'] == 'pending') {
      throw StateError('Selection validation is pending.');
    }
    final selection = status['selection'];
    if (selection is! Map) throw StateError('Invalid selection status.');
    return Map<String, dynamic>.from(selection);
  }

  Stream<DocumentSnapshot<Map<String, dynamic>>> selection(String id) => db
      .collection('groups')
      .doc(id)
      .collection('voting')
      .doc('current')
      .snapshots(includeMetadataChanges: true);

  Stream<DocumentSnapshot<Map<String, dynamic>>> group(String id) =>
      db.collection('groups').doc(id).snapshots(includeMetadataChanges: true);
  Stream<QuerySnapshot<Map<String, dynamic>>> members(String id) => db
      .collection('groups')
      .doc(id)
      .collection('members')
      .snapshots(includeMetadataChanges: true);
  Stream<DocumentSnapshot<Map<String, dynamic>>> preferences(String id) => db
      .collection('groups')
      .doc(id)
      .collection('privatePreferences')
      .doc(uid)
      .snapshots(includeMetadataChanges: true);
}

// One underlying watch per account and group; replay only while subscribed.
class _SharedAssistantWatch<T> {
  _SharedAssistantWatch(this._source);
  final Stream<T> Function() _source;

  final StreamController<T> _events = StreamController<T>.broadcast(sync: true);
  StreamSubscription<T>? _subscription;
  T? _latest;
  Object? _error;
  StackTrace? _stackTrace;
  bool _hasValue = false;
  int _listeners = 0;
  int _epoch = 0;

  void suspend() {
    _epoch++;
    final previous = _subscription;
    _subscription = null;
    _hasValue = false;
    _latest = null;
    _error = null;
    _stackTrace = null;
    if (previous != null) unawaited(previous.cancel());
  }

  Stream<T> get stream => Stream<T>.multi((controller) {
    final listener = _events.stream.listen(
      controller.add,
      onError: controller.addError,
    );
    _listeners++;

    if (_hasValue) controller.add(_latest as T);
    if (_error != null) controller.addError(_error!, _stackTrace);
    final epoch = _epoch;
    _subscription ??= _source().listen(
      (value) {
        if (epoch != _epoch) {
          return;
        }

        _hasValue = true;
        _latest = value;
        _error = null;
        _stackTrace = null;
        _events.add(value);
      },
      onError: (Object error, StackTrace stack) {
        if (epoch != _epoch) {
          return;
        }

        _hasValue = false;
        _latest = null;
        _error = error;
        _stackTrace = stack;
        _events.addError(error, stack);
      },
    );
    controller.onCancel = () async {
      final cancelled = listener.cancel();
      _listeners--;

      if (_listeners == 0) {
        suspend();
      }
      await cancelled;
    };
  }, isBroadcast: true);
}
