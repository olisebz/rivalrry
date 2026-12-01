# RIVALRRY

A sports tracker for friends: log your matches against friends in different sports and see who is better at what. iOS app built with SwiftUI and SwiftData (iOS 17+).

<table>
  <tr>
    <td align="center"><img src="docs/screenshots/01-rivals.png" width="240" alt="Rivals"><br><sub>Rivals</sub></td>
    <td align="center"><img src="docs/screenshots/02-overview.png" width="240" alt="Friend overview"><br><sub>Friend · Overview</sub></td>
    <td align="center"><img src="docs/screenshots/03-stats.png" width="240" alt="Friend stats"><br><sub>Friend · Stats</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/screenshots/04-add-match.png" width="240" alt="Add match"><br><sub>Add Match</sub></td>
    <td align="center"><img src="docs/screenshots/05-match-detail.png" width="240" alt="Match detail"><br><sub>Match Detail</sub></td>
    <td align="center"><img src="docs/screenshots/06-requests.png" width="240" alt="Requests"><br><sub>Requests</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/screenshots/07-rankings.png" width="240" alt="Rankings"><br><sub>Rankings</sub></td>
    <td align="center"><img src="docs/screenshots/08-group.png" width="240" alt="Group"><br><sub>Group</sub></td>
    <td align="center"><img src="docs/screenshots/09-profile.png" width="240" alt="Profile with badges"><br><sub>Profile · Badges</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/screenshots/10-widget.png" width="240" alt="Home screen widget"><br><sub>Widget</sub></td>
    <td></td>
    <td></td>
  </tr>
</table>

## Features

- **Rivals** – one card per friend with your record ("12 – 9"), last match and streaks; groups below.
- **Match entry** for many sports: Badminton, Padel, Tennis, Ping Pong, Football, Basketball, Penalty Shootout, Boxing, Go-Kart and Running, plus custom sports. Sets, points, penalties, fights, races and times, each with its own rules and validation. 1v1, team and race modes.
- **Stats** per friend – key figures, streaks, "Head to Head" per sport, charts (record over time, Elo history, score margin, activity, win rate).
- **Elo** per sport and mode, with history in Profile.
- **Online with friends** – usernames, invite link and QR code, friend requests, matches confirmed by the opponent, change and deletion requests, offline queue.
- **Groups & Rankings** – Elo rankings for all friends or a group, "Best Duos" and "Your Best Partner".
- **Extras** – location and photo per match, badges with a short unlock animation, CSV export, home screen widget with your biggest rival.

## Project

| Folder | Content |
|---|---|
| `rivalrry/App` | App entry, root view with tabs |
| `rivalrry/Models` | SwiftData models (`Player`, `Match`, `PlayerGroup`, …) |
| `rivalrry/Sports` | Sport configuration, result rules and validation |
| `rivalrry/Logic` | Records, duels, Elo, stats, rankings, badges, CSV export |
| `rivalrry/Online` | `OnlineBackend` protocol, in-memory backend, sync |
| `rivalrry/Views` | SwiftUI screens and components |
| `RivalWidget` | Home screen widget extension |
| `Shared` | Code used by app and widget (widget snapshot, links) |
| `rivalrryTests` | Unit tests (Swift Testing) |
| `docs` | `plan.md` (features, rules, data model, phases), `design.md` (design system), mockups |

## Build & run

1. Open `rivalrry.xcodeproj` in Xcode.
2. Choose the `rivalrry` scheme and an iPhone simulator.
3. Run (⌘R). Tests: ⌘U.

Notes:
- Online features run on an in-memory backend for now. Debug builds come with test users (`max_keller`, `tom_berger`, `lukas_huber`, `jonas_weber`) to try friend requests, confirmations and rankings.
- The widget uses an App Group, which is only signed for simulator builds until a paid Apple Developer account is set up.

## Status

Phases 1–5 from `docs/plan.md` are done. Next is Phase 3b: CloudKit backend, push notifications, Universal Links, TestFlight and the App Store release.
