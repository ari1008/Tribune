# A Plex account for each person

The rules both apps follow (iPhone, iPad and Apple TV here, Android in its own repository) so that a person at home
watches with their own Plex account, in a Plex Home or not. The Swift side is `RivuletCore/Plex/PlexPeople.swift`.

## What is kept

| What | Where | Leaves the device |
|---|---|---|
| The person's Plex account id, as text, in `serverUsers["plex"]` of the person | with the people | yes, with the people |
| Account id, name, picture, limits of a managed account | app storage | no |
| The account's plex.tv token, and its token for each server, by machine identifier | Keychain / Keystore | never |
| Whose account is in place (`plexPersonInPlace`); absent for the app's own sign-in | app storage | no |

The first person is always the app's own sign-in, whatever `serverUsers["plex"]` says of them. A person without an entry
shares it. An entry with no token on this device is an account to link again here, never a reason to use the app's.

## Linking

1. Only the first person links, from the page of the other person. Plex must be signed in.
2. Ask plex.tv for a code (`POST /api/v2/pins`) with the app's own client identifier. Show it with a QR code to
   `plex.tv/link`. The person approves it with their account; no password passes through the app.
3. Read `GET /api/v2/user`. The same id as the app's own account is refused: the browser was signed in as the owner.
4. Read `GET /api/v2/resources` with the new token and find the app's server **by machine identifier**, never by name and
   never "the only one in the list". Not there: say that the server is not shared with this account, revoke the token and
   keep nothing.
5. Keep the tokens, then write the account id on the person.

## Entering a person

1. Their code first, then the other servers (Emby, Jellyfin, Silo), then Plex, last: a failure before it leaves Plex alone.
2. Ask `resources` again: the server's token can change, and sharing can end.
   - 401 or 403, or no token on this device: the account isn't linked here (any more). Say so, and that the first person
     links it on their page. The server is missing: no access any more. Either way, change nothing.
   - plex.tv does not answer: use the last known token for this server. None known: say it can't be reached.
3. Put the account in place, then change the person, then load the pages again. Everything asked of Plex goes with it:
   the server's token for content, resumes and watched marks, the plex.tv token for the watchlist and favorite channels,
   the account id for whatever is kept for each profile (Home rows, libraries, pins, downloads, caches).
4. Requests, Trakt, Simkl and Live TV follow the person as before.

Someone already in place when plex.tv or the sharing goes away stays on the last known token: their server decides.

Going back to the app's own sign-in asks nobody and always works. The Home profile it was on is found again, PIN included.

## Rules that must hold

- The app's own token, server and Home profile are never written while a person's account is in place.
- Content is withheld, never loaded with the app's own account, when the person's token is missing. The app then asks who
  is watching.
- What is on screen belongs to whoever it was asked for. On a change of person empty it, the banner of Home included, and
  drop an answer asked for by the one before: their resume point would start the film for the next.
- A child's profile stays refused while Plex is signed in, linked account or not, and no account is offered for one.
- A Plex Home with several profiles keeps its own picker until a person has an account of their own. From then on the
  people come first, and the Home's profiles stay in the settings.
- An account nobody uses any more (person deleted, account removed) is forgotten and its token revoked. Signing out of
  Plex forgets them all.
- No token in a log, an error message, the synced settings or the encrypted iCloud record. So each device is linked once.
