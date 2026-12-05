# Find Circles from X

Profile > Find Circles from X reads the basic public metadata of the accounts
an X username follows and matches those accounts to the installed Circle.ms
catalog. The person never signs in to X. The page and its four states (start,
searching, review, results) are described in `docs/design/profile-v2.md`
§4.9; the code is `ComiNavi/Features/FollowingImport/XCircleSearch.swift`
(the search, one per Comiket, kept while the app runs) and
`ComiNavi/Features/Profile/FindCirclesFromXScreen.swift`.

## Privacy and authentication boundary

1. The user authenticates with a supported provider and the backend issues a
   ComiNavi access/refresh session. Circle.ms provider tokens remain on the
   backend and are not sent through the app's import request.
2. The app sends its ComiNavi bearer access token to the X-following import
   endpoint. On `401`, it refreshes the ComiNavi session once and retries.
3. The streaming endpoint returns progress events followed by the X-following
   snapshot: stable X user ID, username, display name, canonical profile URL,
   and optional avatar URL.
4. Circle URLs, catalog rows, matches, imported-circle history, and favorite
   choices remain on the device.

The TwitterAPI.io key and the ComiNavi JWT signing secret must never be compiled into the app.

## Cache behavior

- A search starts only when the person taps Find Circles or Search Again. The app does not schedule the next search or retry one automatically. Leaving the page does not stop a running search; Stop does.
- Both the server and app enforce a six-hour interval between successful user-requested imports. The server remains authoritative after reinstall or local data loss; a failed attempt does not advance the cooldown.
- A failed request does not alter the last successful local import.
- Each successful search of the same account is merged into the local list by stable Circle.ms public circle ID. Circles missing from a later snapshot are retained. A search of another account (Change Account…) replaces the list, because the results describe one account.
- Clear Results… deletes the stored search and matches for the Comiket. Favorites stay.
- "Not a Match" hides a match on this iPhone (UserDefaults, per account and Comiket, `XCircleSearchMemory`) until the results are cleared or the account is deleted.
- The X account that produced each match is retained as provenance.
- Stored public IDs are resolved against the currently installed catalog on every load; catalog-local row IDs are not persisted as identity.

## Favorites

After a search, every match that is not a favorite yet starts selected, and
"Add N to Favorites" writes the selected ones in the colour of the Favorite
color menu. A circle that is already a favorite is never recoloured. Undo
lasts until the page closes. After that, each row has a star that adds the
circle in the chosen colour or removes the favorite. An A+B group writes both
Circle.ms favorites while remaining one visual circle.

## Errors

Service error codes map to localized text: `rate_limited` says when the next
search is allowed, `twitter_following_limit_exceeded` says the account follows
more than 5,000 accounts, and every other code says the search did not finish.
The service has no distinct code for an account that does not exist or is
private, so that case reads as "did not finish".
