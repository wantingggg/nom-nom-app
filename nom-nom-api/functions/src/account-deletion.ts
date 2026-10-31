import {HttpsError} from "firebase-functions/v2/https";

export interface AccountDeletionDependencies {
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

  try {
    await dependencies.deleteUserData(request.userId);
    await dependencies.deleteAuthUser(request.userId);
    return {status: "deleted"};
  } catch (_) {
    throw new HttpsError(
      "internal",
      "Your account could not be deleted. Please try again.",
    );
  }
}
