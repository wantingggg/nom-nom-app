/* eslint-disable max-len, require-jsdoc, valid-jsdoc */

/**
 * Unambiguous Malaysian short forms and spellings. Nom Nom's own list: it only
 * changes the text sent to the existing single lookup. Names that fit several
 * well-known areas are left out, so the user is asked instead.
 */
const aliases: Record<string, string> = {
  "kl": "Kuala Lumpur",
  "k l": "Kuala Lumpur",
  "kl city": "Kuala Lumpur",
  "kuala lumpur city": "Kuala Lumpur",
  "pj": "Petaling Jaya",
  "p j": "Petaling Jaya",
  "jb": "Johor Bahru",
  "j b": "Johor Bahru",
  "johor baru": "Johor Bahru",
  "johore bahru": "Johor Bahru",
  "kk": "Kota Kinabalu",
  "k k": "Kota Kinabalu",
  "sunway": "Bandar Sunway",
  "sunway city": "Bandar Sunway",
  "georgetown": "George Town",
  "malacca": "Melaka",
  "malacca city": "Melaka",
  "melaka city": "Melaka",
  "melacca": "Melaka",
  "ttdi": "Taman Tun Dr Ismail",
  "kota baru": "Kota Bharu",
  "alor star": "Alor Setar",
  "penang island": "Pulau Pinang",
};

/** Towns checked for small typing mistakes; the app's own area names. */
const areaNames = [
  "Sungai Buloh", "Bandar Sunway", "Subang Jaya", "Petaling Jaya", "Shah Alam",
  "Puchong", "Damansara", "Kepong", "Mont Kiara", "Bangsar", "Bukit Bintang",
  "Kuala Lumpur", "Cheras", "Sri Petaling", "Setapak", "Ampang", "Kajang",
  "Cyberjaya", "Putrajaya", "George Town", "Bayan Lepas", "Butterworth",
  "Bukit Mertajam", "Johor Bahru", "Iskandar Puteri", "Batu Pahat", "Taiping",
  "Seremban", "Port Dickson", "Kuantan", "Alor Setar", "Sungai Petani",
  "Kota Bharu", "Kuala Terengganu", "Kota Kinabalu", "Sandakan", "Kuching",
  "Labuan", "Melaka",
];

export function normalizedLocation(value: string): string {
  return value.toLocaleLowerCase("en").replace(/[^a-z0-9]+/g, " ").trim();
}

/** Edit distance counting a swap of neighbouring letters as one mistake. */
export function editDistance(left: string, right: string): number {
  const rows = Array.from({length: left.length + 1}, (_, i) =>
    Array.from({length: right.length + 1}, (__, j) => i === 0 ? j : j === 0 ? i : 0));
  for (let i = 1; i <= left.length; i++) {
    for (let j = 1; j <= right.length; j++) {
      const cost = left[i - 1] === right[j - 1] ? 0 : 1;
      rows[i][j] = Math.min(rows[i - 1][j] + 1, rows[i][j - 1] + 1, rows[i - 1][j - 1] + cost);
      if (i > 1 && j > 1 && left[i - 1] === right[j - 2] && left[i - 2] === right[j - 1]) {
        rows[i][j] = Math.min(rows[i][j], rows[i - 2][j - 2] + 1);
      }
    }
  }
  return rows[left.length][right.length];
}

/** Short names differ by one letter too easily ("Klang"), so they must be exact. */
export function allowedTypos(length: number): number {
  return length >= 10 ? 2 : length >= 7 ? 1 : 0;
}

export interface CanonicalLocation {
  name: string;
  /** True when the name is a known town or area, not a business or landmark. */
  isArea: boolean;
}

/** The area meant by a short form or slightly misspelled name; otherwise unchanged. */
export function canonicalLocation(query: string): CanonicalLocation {
  const text = normalizedLocation(query).replace(/ malaysia$/, "");
  const alias = Object.prototype.hasOwnProperty.call(aliases, text) ? aliases[text] : undefined;
  if (alias !== undefined) return {name: alias, isArea: true};
  const exact = areaNames.find((name) => normalizedLocation(name) === text);
  if (exact !== undefined) return {name: exact, isArea: true};
  // No listed name has a number, so a numbered name is never a misspelling.
  const close = /\d/.test(text) ? [] : areaNames.filter((name) => {
    const limit = allowedTypos(Math.min(text.length, name.length));
    return limit > 0 && editDistance(text, normalizedLocation(name)) <= limit;
  });
  return close.length === 1 ? {name: close[0], isArea: true} : {name: query.trim(), isArea: false};
}
