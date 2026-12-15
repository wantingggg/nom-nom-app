import '../../services/group_dining_service.dart';

/// The account a Group Dining screen was opened for.
///
/// [uid] is only for drawing, where reading the live user would throw once
/// nobody is signed in. It never authorises anything: check [isCurrent] before
/// showing group data or starting a request. The backend still verifies the
/// real session for every call.
class GroupSession {
  GroupSession(this._service) : uid = _liveUid(_service);

  final GroupDiningService _service;
  final String? uid;
  bool _ended = false;

  /// False after sign-out, an account change, or [end].
  bool get isCurrent => !_ended && uid != null && _liveUid(_service) == uid;

  /// Ends this session for good, even if the same account signs in again.
  void end() => _ended = true;

  static String? _liveUid(GroupDiningService service) {
    try {
      return service.uid;
    } on StateError {
      return null; // Nobody is signed in.
    }
  }
}
