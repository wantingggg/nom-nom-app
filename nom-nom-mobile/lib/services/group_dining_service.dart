// Public constructor parameter names remain stable for existing callers.
// ignore_for_file: prefer_initializing_formals
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  }) : _firestore = firestore,
       _functions = functions,
       _auth = auth,
       _recommendationTransport = recommendationTransport,
       _currentUserId = currentUserId;

  final FirebaseFirestore? _firestore;
  final FirebaseFunctions? _functions;
  final FirebaseAuth? _auth;
  final Future<Object?> Function(String, String, Map<String, dynamic>)?
  _recommendationTransport;
  final String? Function()? _currentUserId;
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

  Future<Map<String, dynamic>> recommendations(String action, String id) async {
    uid;
    final data = {'action': action, 'groupId': id};
    final result = _recommendationTransport != null
        ? await _recommendationTransport(region, 'groupRecommendationsV1', data)
        : (await functions.httpsCallable('groupRecommendationsV1').call(data))
              .data;
    if (result is! Map) {
      throw StateError('Invalid recommendation response.');
    }
    return Map<String, dynamic>.from(result);
  }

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
