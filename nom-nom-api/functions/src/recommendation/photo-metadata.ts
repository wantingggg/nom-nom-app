/* eslint-disable valid-jsdoc, require-jsdoc */
function validAuthorUrl(value: unknown): boolean {
  if (typeof value !== "string" || !/^https:\/\//i.test(value) ||
      value !== value.trim() ||
      [...value].some((char) => char.charCodeAt(0) <= 32 ||
        char.charCodeAt(0) === 127 || char === "\\")) return false;
  try {
    const url = new URL(value);
    return url.protocol === "https:" && url.hostname.length > 0 &&
      !url.username && !url.password;
  } catch (_) {
    return false;
  }
}

/** Return a source only when the associated author metadata is complete. */
export function usablePhotoSource(value: unknown): string | null {
  if (typeof value !== "object" || value === null || Array.isArray(value)) {
    return null;
  }
  const photo = value as Record<string, unknown>;
  if (typeof photo.name !== "string" || !photo.name ||
      typeof photo.googleMapsUri !== "string" || !photo.googleMapsUri ||
      !Array.isArray(photo.authorAttributions)) {
    return null;
  }
  for (const author of photo.authorAttributions) {
    if (typeof author !== "object" || author === null ||
        Array.isArray(author)) {
      return null;
    }
    const item = author as Record<string, unknown>;
    if (typeof item.displayName !== "string" || !item.displayName.trim() ||
        !validAuthorUrl(item.uri)) return null;
  }
  return photo.googleMapsUri;
}
