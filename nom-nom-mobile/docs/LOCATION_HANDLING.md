# Saved location handling

How the app reads the saved base area (`users/{uid}.baseArea`, falling back to
`selectedArea`) and the known limitations.

## Shared area list

`lib/models/malaysian_area.dart` holds the 47 predefined Malaysian areas.
The searchable `LocationPickerScreen`, Home, Bite Directory, Favourites and
Profile Location Settings all use it. The legacy saved value "Sunway" is
treated as "Bandar Sunway" everywhere.

The AI Assistant resolves locations separately (Google Places Text Search)
and is not limited to this list.

## Profile Location Settings (2026-12-15)

- Shows the saved area from the shared list, including areas such as Ipoh
  that the old five-item dropdown could not show.
- "Sunway" is shown as Bandar Sunway. Saving without choosing another area
  writes back exactly the stored value, so it is never rewritten silently.
- A saved value that is not in the list is shown as it is, with a note asking
  the user to choose an area. It is kept until the user picks a replacement.
- With no saved area, the field says "Choose an area"; with Use current
  location off, Save stays disabled until an area is chosen.
- Turning Use current location on and off before saving keeps the area.
- The Firestore fields and the save call are unchanged: with current location
  on, `baseArea` is saved as null, as before.

## Home and Bite Directory (2026-12-15)

Bite Directory always uses Home's origin. `lib/screens/home/home_origin.dart`
decides it, replacing coordinates, name and source together:

1. Use current location off and a recognised area is saved: that area.
2. Otherwise the device location. If coordinates are found but the place name
   is not, the coordinates are kept and labelled "Current location". This is
   always the case on web, where the `geocoding` plugin has no implementation.
3. Otherwise (denied, off, failed, or no answer within 20 seconds): Bandar
   Sunway. Both headers then show "Bandar Sunway (default search area)" and
   "Location unavailable · Choose area", which opens the location picker.

- The fallback makes the normal restaurant request and is never saved.
- Nothing is searched until the origin is known, so there is one initial
  request. Text or filters entered meanwhile are included in it.
- Only the newest location request may change the origin. Signing out or
  changing account discards pending ones.
- A location chosen in the picker or with the map button is saved when it is
  chosen, not after its restaurants have loaded.
- An area saved in Profile replaces the fallback when Home refreshes.

## Login and the Enable Location screen (2026-12-15)

- New users see the screen during onboarding; Enable and Skip both save their
  choice there.
- Existing users go straight to Home only when Use current location is on and
  the device permission is granted. Otherwise the screen appears at every
  login. This reminder is an intentional product decision, to encourage nearby
  restaurant discovery; do not remove it as a bug.
- Skip for existing users goes to Home and writes nothing, so it can never
  clear or replace a saved area. Before this fix Skip cleared `baseArea`.
- Skip stays available while GPS is pending, and a late position is ignored.
  It is disabled once the GPS choice is being saved, because that save
  replaces the area, and is available again if the save fails.
- Choosing an area on Home turns Use current location off, so the reminder
  returns at the next login.
- Enable switches to current location, which clears `baseArea` as in Location
  Settings.
- `baseArea` always wins over the older `selectedArea`.

## Favourites (2026-12-15)

A bookmark list: location affects only the distance, and there is no match
score. Distances are measured from GPS when Use current location is on, or
from the saved area when it is off; a caption names which. If neither is
available the distance and caption are hidden. An old `selectedArea` is not
used when GPS fails. The list is shown without waiting for GPS.

## AI Assistant (2026-12-16)

- **Search origin:** a named area, otherwise the device GPS. The Assistant
  never uses Home's selected area or the Bandar Sunway fallback. Without
  either it asks for a location. New searches use the latest reliable GPS fix
  when there is one.
- **"Near me"** after a named area removes that area and returns to GPS, or
  explains that GPS is unavailable.
- **"Nearest to me"** measures from a recent, accurate GPS fix (the existing
  1 km and 15 minute limits) and shows that distance on the card. Without one
  it says so and measures from the searched area instead.
- **Names:** `location-aliases.ts` in the backend expands short forms (KL, PJ,
  JB, KK, Sunway and others) and small spelling mistakes before the one
  existing lookup. A known area never resolves to a business. Other Malaysian
  places work as before, and ambiguous ones still ask.

## Known limitations

- Changing Location Settings while Home already has a valid origin does not
  move Home until it is reopened or a location is chosen there (existing
  behaviour).
- Saving Location Settings with Use current location on clears the stored
  `currentLocation` coordinates (existing behaviour; Home reads live GPS).
