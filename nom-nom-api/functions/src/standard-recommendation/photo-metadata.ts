/* eslint-disable require-jsdoc, valid-jsdoc, max-len, no-control-regex */
type Author = {displayName: string; uri: string};

function safeUrl(value: unknown): string | null {
  if (typeof value !== "string" || value !== value.trim() ||
      /[\x00-\x20\x7f\\]/.test(value)) return null;
  const normalized = value.startsWith("//") ? `https:${value}` : value;
  if (!/^https:\/\//i.test(normalized)) return null;
  try {
    const url = new URL(normalized);
    return url.protocol === "https:" && url.hostname && !url.username && !url.password ? normalized : null;
  } catch (_) {
    return null;
  }
}

export const normalizePhotoAuthorUri = safeUrl;

export function photoMetadata(value: unknown): {source: string | null; authors: Author[]} {
  if (!value || typeof value !== "object" || Array.isArray(value)) return {source: null, authors: []};
  const photo = value as Record<string, unknown>;
  const source = safeUrl(photo.googleMapsUri);
  if (typeof photo.name !== "string" || !photo.name || !source || !Array.isArray(photo.authorAttributions)) {
    return {source: null, authors: []};
  }
  const host = new URL(source).hostname.toLowerCase();
  if (host !== "google.com" && !host.endsWith(".google.com") && host !== "maps.app.goo.gl") {
    return {source: null, authors: []};
  }
  const authors: Author[] = [];
  for (const value of photo.authorAttributions) {
    if (!value || typeof value !== "object" || Array.isArray(value)) return {source: null, authors: []};
    const author = value as Record<string, unknown>;
    const uri = safeUrl(author.uri);
    if (typeof author.displayName !== "string" || !author.displayName.trim() || !uri) {
      return {source: null, authors: []};
    }
    authors.push({displayName: author.displayName, uri});
  }
  return {source, authors};
}
