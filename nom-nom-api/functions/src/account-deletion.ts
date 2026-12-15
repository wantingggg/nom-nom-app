import {HttpsError} from "firebase-functions/v2/https";
import * as logger from "firebase-functions/logger";

export interface AccountDeletionDependencies {
  /**
   * Leaves or closes the user's active group. Runs first; if it fails,
   * nothing is deleted, so the request can be retried.
   */
  leaveActiveGroup: (userId: string) => Promise<void>;
  deleteUserData: (userId: string) => Promise<void>;
  deleteAuthUser: (userId: string) => Promise<void>;
  nowSeconds?: () => number;
}

export interface AccountDeletionRequest {
  userId: string | null;
  authTimeSeconds: number | null;
}

const maximumAuthenticationAgeSeconds = 5 * 60;

/**
 * Deletes data and authentication for the authenticated user only.
 * @param {AccountDeletionRequest} request Trusted callable auth context.
 * @param {AccountDeletionDependencies} dependencies Deletion operations.
 * @return {Promise<{status: "deleted"}>} Safe completion status.
 */
export async function handleAccountDeletion(
  request: AccountDeletionRequest,
  dependencies: AccountDeletionDependencies,
): Promise<{status: "deleted"}> {
  if (request.userId == null || request.userId.length === 0) {
    throw new HttpsError(
      "unauthenticated",
      "You must be signed in to delete your account.",
    );
  }
  const now = (dependencies.nowSeconds ?? (() => Date.now() / 1000))();
  if (
    request.authTimeSeconds == null ||
    !Number.isFinite(request.authTimeSeconds) ||
    now - request.authTimeSeconds > maximumAuthenticationAgeSeconds
  ) {
    throw new HttpsError(
      "failed-precondition",
      "Please confirm your password again before deleting your account.",
    );
  }

  let stage = "group";
  try {
    await dependencies.leaveActiveGroup(request.userId);
    stage = "data";
    await dependencies.deleteUserData(request.userId);
    stage = "auth";
    await dependencies.deleteAuthUser(request.userId);
    return {status: "deleted"};
  } catch (_) {
    // Stage only: no user ID or error details.
    logger.warn("Account deletion failed", {
      event: "account_deletion_failed",
      stage,
    });
    throw new HttpsError(
      "internal",
      "Your account could not be deleted. Please try again.",
    );
  }
}
