# RIVALRRY

iOS app (SwiftUI, SwiftData, iOS 17). Sources:
- `docs/plan.md` → features, rules, data model, phases
- `docs/design.md` → colors, typography, spacing, components (§11 = ready-made SwiftUI code)
- `docs/mockups/` → screenshots of the finished screens (light + dark)

## What applies in case of conflicts
- Logic, rules, data model → plan.md
- Appearance → design.md and the screenshots
- These decisions apply even if plan.md says otherwise:
  1. "Add Match" is NOT a tab. It is an "Add Match" button in S2 that opens a sheet.
     The segmented control in S2 only has "Overview" and "Stats".
  2. The per-sport rows are only in Stats ("By Sport"), not in Overview.
     Overview = header + "Recent Matches" + "Add Match" button.
  3. The sport picker is a simple 3-column grid, without "Recent" and without categories.
  4. No emojis in the app. Instead of emojis: initials in the avatar and SF Symbols (see design.md §5).
  5. Red only for deleting. Friend leads = normal text color, tie = grey.
  6. Phase 1 has only 2 tabs: "Rivals" and "Profile".
  7. Formats per sport exactly as in plan.md 2.2 (Badminton only Best of 1/3, Ping Pong default Best of 5).
  8. Stats has a "Head to Head" card per sport (plan.md S2c, design.md §6.12): who won more, sets/points/goals
     combined and sport-specific comparisons. This is Phase 1, pulled forward from the Phase 2 sport tiles.
  9. Phase 2 keeps decision 2: Overview stays header + "Recent Matches" + "Add Match". Elo goes into
     "By Sport" and "Head to Head"; "Highlights" and "Together" are sections in Stats.
  10. Decisions made during Phase 2 (agreed with the user, keep them):
      - Elo: Stats mode filter "All" shows the Singles Elo. The Period filter only limits the "Elo History"
        chart; the Elo shown is always the current rating. Team K = average K of the team members.
        "Elo" is the first row in "Head to Head". S3 shows the Elo change per player.
      - Profile (S9) has an "Elo" section: table per sport + mode (Elo, matches, change in 30 days, highest
        first); tapping a row opens a page with the "Elo History" chart and the match history. Not in plan.md.
      - Streaks: a draw ends a streak. Stats tiles = Matches, Win rate, Current streak, Longest streak (2x2).
        "Highlights" = only "Closest win" / "Biggest win", only when one sport with a score margin is selected.
      - "Score Margin": sets = point difference over all sets; only when one sport is selected.
        "Activity": follows the Period filter, "All" = last 12 months. Running chart: distance chips.
      - Sport tiles: no duplicate tiles; missing values are extra "Head to Head" rows ("Avg. rounds").
      - Quick Add: "+" floating bottom right on S1; sport and opponent on one screen; sport preselected,
        opponent not.
      - Custom sports: every custom sport counts on its own (type `Sport` in `Sports/Sport.swift`:
        built-in by `SportType` or custom by ID; use `match.sport`, not `match.sportType`, for grouping).
        Created in S9 and via a "New Sport" tile in the grid. Teams 2–11. Scoring is locked once there are
        matches; deleting a sport deletes its matches.

## Where we stand
- Phase 1, 2, 3, 4 and 5 are done. 461 tests pass (`PhaseTwoDoneTests` / `PhaseThreeDoneTests` /
  `PhaseFourDoneTests` / `PhaseFiveDoneTests` check the "Done when" criteria; Phase 4's and 5's were agreed
  with the user, see below). The App Store release moved to the end of Phase 3b.
- The paid Apple Developer account is active (team `AQPX39ZW7R`), Phase 3b has started. All online features run behind the
  `OnlineBackend` protocol (`Online/OnlineBackend.swift`) (`CloudKitBackend` on iPhones, `InMemoryBackend` with test users in the simulator).
  Everything that needs the account (signing, `CloudKitBackend`, push notifications incl. "Remind", S9
  "Notifications", Universal Links, "Delete Account", TestFlight) is **Phase 3b** in plan.md §8.
- Phase 3b IDs: app `online.zenger.Rivalrry`, widget `online.zenger.Rivalrry.RivalWidget`, tests
  `online.zenger.RivalrryTests`, App Group `group.online.zenger.Rivalrry`. Entitlements apply to all SDKs.
  iCloud container `iCloud.online.zenger.Rivalrry`. Signed device build works (the user's iPhone is
  registered). The App ID has iCloud, Push and Associated Domains; the entitlements file has App Group and
  iCloud (CloudKit), the other two come with their features.
- Simulator check of Phases 2–4 done (iPhone 18 Pro, light + dark) and its fixes made; not fixed (minor, left
  for later): "No user found." flashes in S4 search, S6 divider inset,
  S8 has no sport label with a single sport, symbol picker VoiceOver labels are raw symbol names.
  Rankings: a team match counts once in the record (races still as duels).
- Simulator check of Phase 5 done and fixed: location field (Save area hides while typing, scrolls into view),
  score fields replace the "0" when typing, "Match saved" no longer reappears after a tab switch, pin icon
  hidden from VoiceOver, global AccentColor set for the app target (design.md §11). Kept on purpose: S9
  "Sports" toggles stay grey ("green is rare"); the Add Match date picker uses the device format (setting
  en_US on the picker alone made it flip format on first render).
- Next: Phase 3b (plan.md §8), step by step.

## Phase 3b: CloudKit plan (agreed with the user, keep these decisions)
- Schema = `cloudkit/schema.ckdb` (Public Database): `Profile`, `Username` (username = record name, so it is
  unique), `FriendRequest` (sender), `FriendAnswer` (recipient), `Match` (creator; query fields + the
  `MatchRecord` as JSON), `MatchResponse`, `AccountLink`, `PlayerGroup`. Only signed-in iCloud users read;
  only the creator writes.
- Exception: every signed-in user can write `PlayerGroup` (any member may change a group); the app checks
  the membership.
- Match photos stay on the phone for now (any signed-in user could read them). Notes and locations upload
  with the match; the privacy policy has to say that they are technically readable.
- Forgery check: ignore records whose stated owner isn't the record's `creatorUserRecordID`.
- New records can be missing from queries for a moment: the backend remembers its recent writes, otherwise
  the next sync would delete a group you just created. A failed query must throw, never return a partial list.
- Deletion answers are compared by server time, not by the phones' clocks.
- `CloudKitBackend` maps temporary errors (network, rate limit, server busy) to `.offline`. The `Outbox` only
  drops an action on `OnlineError.isRefusal`; everything else keeps the queue.
- SwiftData's own iCloud sync is off: every `ModelConfiguration` needs `cloudKitDatabase: .none`.
- Steps: 1 signing, bundle IDs, App Group (done) · 2 preparation: SwiftData + Outbox fix, iCloud entitlement,
  schema (done, imported into development) · 3 `CloudKitBackend`: profile, username, search (done) · 4 friend
  requests, answers, account links (done) · 5 matches, responses, deletion, friends' matches (done) · 6 groups (done) ·
  7 switch over: iPhones use CloudKit, debug builds in the simulator keep the test users with their own
  store (done) · 8 test with two devices (done). Then push, Universal Links, "Delete Account", TestFlight (plan.md §8).
- Built so far: `Online/CloudDatabase.swift` (`CloudDatabase` protocol, `PublicCloudDatabase`, `CloudRecord` with
  the real creator, `OnlineError.translate`), `Online/CloudKitBackend.swift` (a complete `OnlineBackend`).
  `Online/AppBackend.swift` picks the server: debug builds in the simulator use the test users and their own store
  "TestUsers"; the launch argument `-cloudkit` uses CloudKit there too (sign in to iCloud in the simulator).
  `TestAccount.remove` turns an old test account ("local-user") on an iPhone back into local data. Tests use `FakeCloudDatabase` (`rivalrryTests/CloudKitProfileTests.swift`): one
  `Server`, one database per user. Changing the username frees the old one. Search shows at most 50 users.
  Records you saved in the last 15 minutes are also fetched by name (`records(_:where:is:)` + `save`), because
  queries can miss them. A request can be answered only once. `fetchProfiles(userIDs:)` loads all friends at once.
  Matches: unreadable or forged records are left out; a proposed change only counts with the same creator,
  players and opponents (editing never changes them). `MatchRecord` is stored as JSON, so new fields must be
  optional, or older app versions can't read the match. Responses count from the server's time
  (`CloudRecord.savedAt`) and refer to the match with "delete self". Answering a deleted match throws
  `.requestNotFound`.
  Groups: `fetchGroups(knownIDs:)` looks up the groups on the phone directly, so a new one isn't deleted while
  searches lag behind. Member changes start from the server's current list (up to three attempts).
  `CloudKitSyncTests` runs the app's sync with two phones on one fake server.
  Real servers take time: syncs run one after another (`OnlineFriends.oneAtATime`), and `MatchSync`/`GroupSync`
  read the local data only after the download, with nothing waiting in between. After every `await` check
  `isAlive` before touching a model. If another iCloud account is signed in, nothing syncs (`.otherAccount`).
  Your own matches that are missing on the phone are downloaded again (reinstall, new phone, older backup, after
  "Reset All Data"), once you choose a username. `DeletedMatch` remembers the ones you deleted here: always delete
  matches with `MatchSync.deleteHere`, never `context.delete`, or they come back. Not restored, because they are only
  on the phone: photos and `Local` matches (friends without an account, "Local only"). Checked on the real server.
  Open: matches a friend logged come back after "Delete Sport" / "Delete Friend" (also before this change).
  There is no text for `.otherAccount` yet.
  Step 8, checked against the real server (development; iPhone + simulator with `-cloudkit`, two Apple Accounts):
  username, search, friend request + accept, match + confirm, "Request deletion" + approve. An opponent can save
  a response with a "delete self" reference to someone else's match, and deleting the match removes all its
  responses; it disappears on both devices. Groups: create, a member who didn't create it renames it, leave
  (gone for that member, still there for the others). Not tested on the real server: reject, changing a
  confirmed match, Remind, "Link to Account", friends' matches (needs three accounts), adding/removing members.
  Seen once, cause not confirmed: typing a score very fast right after tapping the field gave 99 instead of 17
  (`ScoreStepper`, probably the "0" wasn't cleared yet).
- `xcodebuild test -scheme rivalrry` doesn't work (the auto-generated scheme has no test action there): run
  the tests in Xcode, or from a temporary copy of the project with a test scheme.

## Phase 5: plan ("Extras", plan.md §8; agreed with the user, keep these decisions)
- Scope: photos & locations, badges, CSV export, widget. The App Store release (icon, screenshots, privacy
  policy) moves to the end of Phase 3b. The widget runs only in the simulator until Phase 3b (App Group signing).
- Location = free text in "More details" (Add Match + Quick Add) with suggestions from earlier locations, no
  permission prompt (`Match.location`). Photo = one per match, `PhotosPicker`, compressed (`Match.photo`).
  S3 shows both, tap the photo = full screen. The location travels with the match (`MatchRecord.location`);
  the photo stays local (CloudKit asset in Phase 3b). Changing only location/photo of a `Confirmed` match
  applies directly (no new request).
- Badges are computed from `countsTowardRecord` matches, not stored; only "seen" is stored (for the animation).
  List: "First Win", "10 wins vs Max" (per friend, also 25/50), "Hat-trick" (3 wins in one day), "First KO",
  "On Fire" (5 wins in a row), "Clean Sweep" (sets win without losing a set, Best of 3+), "All-Rounder"
  (wins in 5 sports), "Century" (100 matches), "Comeback" (sets win after losing set 1), "Podium" (1st place
  in a race with 3+). S9 "Badges" = grid (SF Symbol + name; unlocked with date, locked greyed with condition).
  S2 Stats "Badges" = only the friend-specific ones. Unlock animation after "Save Match": short scale + fade,
  no sound, no confetti.
- CSV: S9 "Export Data" → share sheet `rivalrry-matches.csv`, one row per match: date, sport, mode,
  participants/teams, result (e.g. "21–17, 19–21, 21–15"), winner, status, note, location. Pending/Rejected
  included with status; `rankingOnly` and `duplicate` left out.
- Widget (changed with the user in step 5): NO store move. The app writes a small `RivalSnapshot` (JSON in the
  App Group, `Shared/RivalSnapshot.swift`, Foundation only) whenever it changes; the widget only reads it.
  App Group `group.online.zenger.Rivalrry` (entitlements for all SDKs since Phase 3b).
  Small: biggest rival (most matches, like S9), initials + record "12 – 8". Medium: plus last match and the
  sport played most against them. Tap opens S2 of that friend.
  Built: target `RivalWidgetExtension` (folder `RivalWidget/`, iOS 17, iPhone only,
  entitlements `RivalWidget/RivalWidget.entitlements`), `Shared/` (top level) is in both targets
  (`RivalSnapshot`, `RivalSnapshotStore`, `FriendLink` = `rivalrry://friend/<id>`). RootView: `TabView`
  with selection, `onOpenURL` opens the Rivals tab, RivalsView (`openFriendID`, `NavigationPath`) pushes S2.
  Timeline policy `.never`; the app calls `WidgetCenter.reloadAllTimelines()` after writing. Checked in the
  simulator (light + dark): data, tap -> S2.
- Built so far: `MatchDraft.location`/`photo` (+ `locationSuggestions`, `changesOnlyLocationOrPhoto`),
  S3 edits go through `MatchSync.saveEdit` (location/photo only = no new version; downloads always take the
  location), `Views/MatchEntry/MatchPhotoField.swift` (picker + JPEG max 1600 px, 70 %).
  `Logic/Badges.swift`: `Badges.all` (9 general, then friend badges), `Badges.forFriend`, `newlyUnlocked`,
  seen ids as one string. Friend badges use the default record (1v1 + races); per friend only the
  unlocked tiers + the next locked one, nothing for friends without matches. "First KO" = KO only (not TKO).
  Views: `Views/Components/BadgeViews.swift` (`BadgeSection` 3-column grid with "3 of 9", `BadgeUnlockOverlay`).
  S9 "Badges" below "Elo"; S2 Stats "Badges" at the bottom (friend badges, ignores the filters). The unlock
  animation lives in RootView: it fires whenever a badge newly unlocks (after "Save Match", or when an
  opponent confirms); the first time (or after "Reset All Data") existing badges count as seen silently.
  CSV: `Logic/CSVExport.swift` (+ `MatchesCSVFile` Transferable), S9 row "Export Data" above "Reset All
  Data". From your point of view (your side first, you = "You", others full name), newest first, UTF-8
  with BOM, CRLF, date "yyyy-MM-dd HH:mm".
- Steps: 1 photos & locations · 2 badge logic + tests · 3 S9 "Badges" + S2 section + unlock animation ·
  4 CSV export + tests · 5 widget (App Group, store migration, widget) · 6 `PhaseFiveDoneTests`.
- Done when: a match with location and photo shows both in S3; the location reaches the opponent, the photo
  doesn't; 3 wins in one day unlock "Hat-trick" with the animation; "10 wins vs Max" shows in S9 and in Max's
  Stats; the CSV contains every counting match with the right result; the widget (simulator) shows the right
  record against your biggest rival. `PhaseFiveDoneTests` checks this, all tests pass.

## Phase 3: what exists (keep these decisions)
- Files: `Online/` = `OnlineBackend` + `InMemoryBackend`, `ProfileSync`, `OnlineFriends` (friend requests),
  `Invite` (link + QR), `MatchRecord` (online match, `MatchResponse`, `MatchConfirmation`, `PendingChange`,
  `DeletionRequest`), `MatchSync`, `AccountLinking`, `Outbox` (+ `PendingAction` model), `Connectivity`.
  `Logic/Match+Online.swift` = status texts, rights, `MatchRequests` (S6 sections). Views: `Views/AddFriend/`,
  `Views/Requests/`, `Views/FriendDetail/LinkAccountView.swift`, `Views/Profile/UsernameFormView.swift`.
- Tabs: "Rivals", "Requests" (S6, badge), "Profile". "Rankings" (S7, Phase 4) sits between "Requests" and "Profile".
- Username (3–20, a–z 0–9 _) is chosen in S9; without a username nothing goes online.
- Invite link `rivalrry://invite/<username>` (Universal Links in Phase 3b). S4 = search, own QR code,
  "Share Invite Link", "Scan QR Code" on top, row "Add Local Friend" below. Accepted online friends become
  local `Player`s with `cloudUserID`/`username`.
- Status: a match is online (`Pending`) only if every participant has a `cloudUserID`, otherwise `Local`.
  Only opponents confirm (team partners don't). `Pending`/`Rejected` don't count (`countsTowardRecord`).
  Custom sports travel with the match. Matches with non-friends are not downloaded.
- S6 sections: "To confirm", "Imported matches", "Deletion requests", "Friend requests",
  "Waiting for others". Reject needs a reason. Remind once per 24 h (`remindedAt`).
- Editing a `Confirmed` match = proposed change (`MatchRecord.proposedChange` / `Match.pendingChange`);
  the old result counts until confirmed. Answers are kept per version. "Request deletion": creator or any
  confirming opponent asks, everyone else of them approves, one "Decline" ends it.
- "Link to Account" (plan.md §6.3): merges the online player into the local friend. First to link imports;
  "Who imports?" only if both linked with old matches and nobody imported. Rejected imports go back to
  `Local` (`localOnly = .rejectedImport`, still count for you); copies the friend imported get
  `localOnly = .duplicate` (don't count, nothing deleted). Matches with unlinked players wait.
- Offline: answers, deletions, profile and link changes are queued in the `Outbox`; matches and Remind wait
  via `Match.needsUpload`. Username, search, friend requests and linking need a connection. Offline note
  only in Requests.
- Debug test users in `InMemoryBackend.withTestUsers()`: Max, Tom, Lukas accept your friend requests; Jonas
  sends you one and has logged a Badminton match with you. Max confirms your matches/changes and approves
  deletions, Tom rejects/declines ("It was 21–19, not 21–17"), Lukas never answers.

## Phase 4: what exists ("Groups & Rankings", plan.md §8, S7, S8; keep these decisions)
- Agreed with the user (keep these decisions):
  - Groups are shared online through `OnlineBackend` like friends/matches. Members see the group;
    "Leave Group" removes you for everyone. Local friends can be members, but only online members get the group.
  - Rankings include matches between friends without you: new `OnlineBackend` call for confirmed matches
    among your online friends. They count only in Rankings, not in your record or friend stats.
    `InMemoryBackend.withTestUsers()` gets a few matches between the test users.
  - Group "emoji" (plan.md §5) = SF Symbol, same picker as custom sports, stored as a symbol name.
  - Done when: you can create a group, add/remove members, rename it, leave it; log a match from S8 with
    only group members; S7 shows Elo rankings for "All Friends" or a group, per sport and "Singles"/"Team",
    you highlighted, "Unranked" (under 3 matches) greyed at the bottom, a 30-day trend; "Best Duos"
    (3+ matches together, by win rate) and "Your Best Partner" are right. `PhaseFourDoneTests` checks this,
    all tests pass.
- Steps: 1 `Group` model + `OnlineBackend` group calls (create, rename, members, leave, fetch) + sync + tests ·
  2 S1 "Groups" section + "New Group" (name, SF Symbol, members) · 3 S8 Group Detail (members, rename,
  add/remove, "Leave Group", recent matches) · 4 S8 "Add Match" with participants only from the group ·
  5 backend call for friends' matches without you + ranking logic (Elo, "Unranked", 30-day trend) + tests ·
  6 S7 "Rankings" tab with filters, you highlighted, also the group ranking in S8 ·
  7 "Best Duos" + "Your Best Partner" · 8 `PhaseFourDoneTests`.
- Built so far: the model is `PlayerGroup` (`Models/PlayerGroup.swift`; `Group` clashes with SwiftUI), sync in
  `Online/GroupSync.swift`. Any member renames and adds/removes members. `memberUserIDs` = online members as
  last known (also members who aren't your friends); `members` = local players incl. local friends.
  Groups made before a username go online on the next sync; local friends linked later join online then.
- S8 (agreed): members who aren't your friends = one grey line "and 2 others" below the member rows.
  Group matches (S8 "Recent Matches", later the group ranking) = every match where all participants are
  members, wherever it was logged (no group ID on matches).
- Rankings (agreed): friends' matches without you are stored as `Match` with `rankingOnly = true` (they don't
  count in `countsTowardRecord`, only in `countsInRankings`, and aren't shown in lists). A group ranking uses
  only the group's matches (each group is its own league); "All Friends" uses all matches. Local friends count
  in your rankings. Listed: everyone with at least one match in that sport + mode, and you always.
- "Best Duos" / "Your Best Partner" (agreed): below the ranking when "Team" is selected for a team sport, for
  that sport and scope (also in S8). Both need 3+ matches together; by win rate, then more matches together.
  "Your Best Partner" is hidden without such a partner.
- Reuse `Logic/Elo.swift` (already per sport + mode group, `Elo.table`) and the S9 Elo table views.

## Way of working
- Small steps. After each step: build the project, run the tests, summarize briefly, then STOP and wait
  for an OK.
- All texts in the app in English and exactly as in plan.md. Texts not in plan.md: list them in the
  summary so the user can change them.
- If something is unclear or you want to deviate from the plan: ask first. Write agreed decisions into
  this file (like the Phase 2 and Phase 3 sections above).
- Sample data for previews: design.md §9.4 (Max, Tom, Lukas, Jonas).
- Tests run in the `rivalrry` scheme (the test target depends on the app in `project.xcproj`).
  Use a simulator as run destination (e.g. "iPhone 17 Pro"): on the user's iPhone the test target fails
  signing (it has no development team).
- Done steps: Phase 1: 1 project/tokens/model · 2 result rules + validation · 3 record/duel logic ·
  4 S1 Rivals · 5 S2 header + Overview · 6 S2b Add Match · 7 S2c Stats · 8 S3, S4 · 9 S0, S9 · 10 Head to Head.
  Phase 2: 1 Team mode + "Together" · 2 Races · 3 Elo + "Elo History" · 4 Streaks & Highlights ·
  5 "Score Margin", "Activity", sport tiles · 6 S5 Quick Add · 7 Custom sports · extra: "Elo" in Profile.
  Phase 3: 1 username, profile sync · 2 invite friends + friend requests · 3 match sync, `MatchResponse`,
  status · 4 S6 Requests · 5 "Link to Account" + import · 6 Offline mode (push moved to Phase 3b).
  Phase 4: 1 `PlayerGroup` model + group sync · 2 S1 "Groups" + "New Group" · 3 S8 Group Detail · 4 S8 "Add Match" (Quick Add sheet with the group; group lists say "vs Max") · 5 friends' matches (`fetchMatches(among:)`, `rankingOnly`) + `Logic/Rankings.swift` · 6 S7 "Rankings" tab + S8 "Ranking" (`Views/Rankings/`) · 7 "Best Duos" + "Your Best Partner" · 8 `PhaseFourDoneTests`.
  Phase 5: 1 photos & locations · 2 badge logic · 3 badge views + unlock animation · 4 CSV export · 5a widget snapshot + App Group · 5b widget extension · 6 `PhaseFiveDoneTests`.

## Commits
- Never commit or push yourself. After each step, give the user a copy-paste command, run from the
  repo root:
  ```sh
  git add <changed files or folders>
  git commit -m 'Phase 4 step N: short title' -m '- what changed
  - what changed'
  ```
- List the changed files/folders explicitly in `git add` (no `git add .`).
- No `Co-Authored-By` or other AI attribution lines.
- Leave out `rivalrry.xcodeproj/project.xcproj` (the user's own signing change) unless the user says otherwise.
