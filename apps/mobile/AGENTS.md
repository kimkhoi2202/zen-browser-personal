# Zen Mobile: notes for agents

Read `README.md` first for the layout and the commands. Paths and commands are relative to
`apps/mobile`, except `packages/`, which is at the root of the repository.

## What the owner asked for

- The interface and its motion follow Arc Search closely. Zen supplies the theme: colours,
  logo, Space gradients. When the two disagree about layout, Arc Search wins.
- A first version was rejected as not looking like Arc Search. Before calling a screen
  done, put a screenshot beside its reference in `design/references/arc-search` and compare.
  Those references are on the owner's Mac only and must not be published.
- Brand facts (colours, the accent rule, gradients, the icon) are taken from Zen's source,
  not guessed. Check the desktop source in this repository (`src/zen`, `configs/branding`)
  or `zen-browser/desktop` again when one is in doubt.
- No AI features. Arc's "Browse for Me" is deliberately left out.
- It is a personal app, distributed to the owner through TestFlight.

## Rules that must hold

- The phone writes one thing to sync storage: records in the `spaces` collection, and only
  through `SpacesSyncEngine` (`packages/ZenSync/Sources/ZenSync/Spaces`). Desktop Zen applies
  those records without checking them, so:
  - Edits are intents (`SpacesEdit`), replayed by `SpacesPlanner` onto the newest server
    records and checked by `SpacesValidator` before anything is encrypted. Upload only the
    records an edit changed, whole and in desktop's exact shape, keeping fields the phone
    does not know.
  - POST only, always with `X-If-Unmodified-Since`; on 412 re-read and replay. Never HTTP
    DELETE (`SyncStorageClient` refuses any other method): a closed tab or folder is a
    tombstone record.
  - Never write `meta/global` or `crypto/keys`, and never touch another collection. Write
    only while `meta/global` lists the `spaces` engine at version 3, not declined, with
    storage version 5, and only under the `syncID` the edit was made with.
  - Keep a backup of every record before it is overwritten (Application Support, complete
    file protection) and keep unsent edits there across launches.
- Send Tab (`SendTabClient`) is the other thing the phone sends, through the account
  server's command queue, plus registering the phone as a device so the computer can name
  the sender.
- The account is read only while the Spaces view is open (the owner's request), never on
  launch or in the background. Writes happen when the owner edits there, and edits still
  waiting are sent the next time the view opens.
- Passwords are left to iOS AutoFill and the owner's password app (1Password). Do not add a
  password store of the app's own.
- No account password, token or sync key in logs, files or screenshots, and no record
  contents (titles, addresses) in logs. Logging counts, kinds and outcomes is fine. Credentials live in the Keychain.
- No signing material in the repository: team IDs, certificates, profiles and API keys are
  passed in from outside (see `.gitignore` and `scripts/testflight.sh`).
- Nothing is uploaded to App Store Connect without the owner saying so for that build.
- Commit and push only when asked.

## Design and motion

- Colours, type, controls and timing come from `packages/ZenDesign`. Add a token there
  before using a new value in a feature.
- Motion goes through `zenAnimate`, `.zenAnimation` and `.transition(.zen(...))`, which
  honour Reduce Motion. Do not call `withAnimation` directly, and give a bare `.animation`
  modifier its own Reduce Motion check.
- Enters ease out (0.32, 0.72, 0, 1); exits are shorter than enters; springs do not
  bounce. Animate transform and opacity, not layout. Pressed controls scale to 0.96.
- Things that move together share one timing: a sheet and its scrim, the search sheet and
  the keyboard.
- Touch targets are at least 44 pt, even when the visible control is smaller.

## Working in the code

- Swift 6, `@MainActor @Observable` models, SwiftUI views on a UIKit app and scene delegate.
- `AppModel` owns what is on screen. Every open, close and reveal goes through it, so each
  has one animation.
- One folder per feature under `Zen/Features`. Shared views go in `Zen/Components`.
- `Zen.xcodeproj` and `Info.plist` are generated from `project.yml`.
  Change the YAML, then run `scripts/bootstrap.sh`.
- An attribute such as `@MainActor` binds to the next declaration. Do not insert a
  declaration between it and its type.

## Checking a change

- `scripts/build-sim.sh` must end with `BUILD SUCCEEDED` and no new warnings.
- `(cd ../../packages/ZenSync && swift test)` after touching the sync package.
- Look at the change on a simulator, in light and dark, and with Reduce Motion on when
  motion changed. A build passing is not a check of how it looks.
- Diagnostics: `log stream --predicate 'subsystem BEGINSWITH "zen-mobile"'` on the device
  shows sync and saved-login outcomes.
- Report what was checked on a device separately from what only compiled.
