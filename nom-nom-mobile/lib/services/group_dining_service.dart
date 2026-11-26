import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

class GroupDiningService {
  GroupDiningService({
    FirebaseFirestore? firestore,
    FirebaseFunctions? functions,
    FirebaseAuth? auth,
  }) : db = firestore ?? FirebaseFirestore.instance,
       functions =
           functions ??
           FirebaseFunctions.instanceFor(region: 'asia-southeast1'),
       auth = auth ?? FirebaseAuth.instance;

  final FirebaseFirestore db;
  final FirebaseFunctions functions;
  final FirebaseAuth auth;

  String get uid =>
      auth.currentUser?.uid ?? (throw StateError('Please sign in first.'));
  String get _key => 'group_dining_active_$uid';
  Future<String?> savedGroup() async =>
      (await SharedPreferences.getInstance()).getString(_key);
  Future<void> remember(String? id) async {
    final prefs = await SharedPreferences.getInstance();
    if (id == null) {
      await prefs.remove(_key);
    } else {
      await prefs.setString(_key, id);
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
