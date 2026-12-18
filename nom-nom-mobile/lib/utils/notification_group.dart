import '../services/group_dining_service.dart';

const groupUnavailableMessage = 'This group is no longer available.';

/// Whether [groupId] is still the user's current group, verified by the
/// server. Notifications open only that exact group. [loader] returns the
/// current group's ID and defaults to `groupDiningV1` `active`.
Future<bool> isCurrentGroup(
  String groupId, [
  Future<String?> Function()? loader,
]) async {
  try {
    return await (loader ?? () => GroupDiningService().activeGroup())() ==
        groupId;
  } catch (_) {
    return false;
  }
}
