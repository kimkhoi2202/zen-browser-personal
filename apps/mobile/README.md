# Zen Mobile

A personal iPhone browser that looks and moves like Arc Search and wears Zen Browser's
colours, logo and Space gradients. It signs in to the same Mozilla account as Zen on the
computer and shows that account's Spaces, Essentials, pinned tabs and open tabs. Spaces can
be edited from the phone (rename, icon, reorder, move, close, Essentials, new pinned tabs and
folders) and the changes sync back to Zen on the computer. Apart from that, the one thing it
sends is a tab you choose to open on your computer, through Firefox's Send Tab.

It is part of this [personal Zen fork](../../README.md), which is not made by the Zen team.

## What it does

- Tabs in a card deck, a bottom bar, a search sheet that rides the keyboard, and a page
  menu, laid out after Arc Search.
- Sign-in to a Mozilla account, with two-step codes, and sync of Spaces (pinned and unpinned
  tabs) and of other devices' tabs. The account is read only while the Spaces view is open.
- Editing Spaces from that view: long-press a Space's name, a tab, a folder or an Essential
  for its menu, or drag rows to reorder them, into or out of folders, and into Essentials.
  Changes show at once, save after a moment, and are undone with a notice if Zen on the
  computer would not accept them. Edits made offline wait on the phone and are sent later.
- Send to Computer, from the Spaces view or the page menu: the page opens in Zen on the
  computer used most recently, in whichever Space is open there.
- Ad, tracker and cookie-banner blocking, on by default, with a switch per site.
- Reader mode, Find on Page, page zoom, desktop site, pinned tabs.
- Private tabs that keep nothing.
- Downloads, kept in the app's folder in Files.
- Passwords come from iOS AutoFill, so 1Password (or any password app) fills them. Choose it
  in the iPhone's Settings, General, AutoFill & Passwords.
- Tabs left alone for a while move to an archive.

## Layout

```
apps/mobile/              The iPhone app. project.yml is the source of the Xcode project.
  Zen/App                 App delegate, the app's state (AppModel) and the root view
  Zen/Features/<name>     One folder per feature: Browser, Tabs, Search, Menu, Spaces,
                          Account, Blocking, Reader, Downloads, Settings, Import
  Zen/Components          Views that several features share
  Zen/Resources           Icon, block lists, the reader script, the privacy manifest
  Config                  Build settings, and your own bundle ID (not committed)
  design/zen-branding     Zen's logo, copied from configs/branding in this repository
  scripts/                Everything below
packages/ZenSync          Mozilla account sign-in, Firefox Sync (Spaces read and write, tabs
                          read) and Send Tab. Has tests.
packages/ZenDesign        Colours, motion, controls and Space gradients
```

The desktop browser is everything else in the repository; the app doesn't build against it.

## Build and run

Needs Xcode 27 or newer and XcodeGen (`brew install xcodegen`). The app targets iOS 26.
Run the commands from `apps/mobile`.

```sh
scripts/bootstrap.sh        # generate Zen.xcodeproj from project.yml
scripts/run-simulator.sh    # build and install on a simulator
scripts/build-sim.sh        # build only, printing errors, warnings and the result
(cd ../../packages/ZenSync && swift test)
```

The Xcode project is generated and not committed. Run `scripts/bootstrap.sh` again after
adding, moving or removing a file.

A simulator build works as it is. To sign for a real iPhone, give the app a bundle ID of your
own:

```sh
cp Config/Local.xcconfig.example Config/Local.xcconfig   # then edit it
```

## Spaces need one switch on the computer

Zen ships with Spaces sync turned off, except in Twilight builds. Until it is on, the
account has no Spaces to read and the app shows other devices' tabs with a note saying so.

In Zen on the computer (1.22b or newer): Settings, Account and sync, then turn on **Sync your
sidebar across devices**, and tick **Include unpinned tabs** to see every open tab too. Older
settings windows list it as **Workspaces** under what to sync. Let the computer sync once.

## Block lists

The rules are built into the app. To refresh them before a release:

```sh
scripts/update-blocklists.sh
```

It downloads EasyList, EasyPrivacy, EasyList Cookie and AdGuard's mobile ads list and
converts them to WebKit's format. WebKit accepts at most 150,000 rules per list, and the
script stops if a list goes over.

## On your iPhone without TestFlight

```sh
ZEN_TEAM_ID=XXXXXXXXXX scripts/install-device.sh   # build and install over the cable
```

Signs with the team's development profile, so the iPhone must be one of the team's registered
devices, unlocked, trusting the Mac and in Developer Mode. The app runs until that profile
expires.

## Bring your sign-ins over from the Mac

Firefox Sync doesn't carry cookies, so sites you're signed in to on the Mac would ask again on
the phone. `install-device.sh` hands them over on every install, so the app opens signed in
(`ZEN_SIGN_INS=0` skips it). To do it on its own:

```sh
scripts/transfer-cookies.py                    # dry run: only counts what it would send
scripts/transfer-cookies.py --device <UDID>    # send over the cable, then open Zen on the phone
```

The cookies are never built into the app, so a copy of it carries nobody's sign-ins, and TestFlight
installs start signed out until you run the script.

It reads a copy of Zen's cookie database (Zen itself is never touched), sends it over the cable
only, and both ends delete the file as soon as it's used. `--only github.com,figma.com` limits it
to the sites you name. Container and partitioned cookies stay behind, and so do Google apps'
own per-app sessions (`OSID`, `COMPASS`), which kept Calendar in its desktop layout; the phone
makes its own from the Google sign-in, which does travel. Some sites (Google, banks) may still
ask you to confirm the new device.

## TestFlight

```sh
ZEN_TEAM_ID=XXXXXXXXXX scripts/testflight.sh            # archive and export an .ipa
ZEN_TEAM_ID=XXXXXXXXXX scripts/testflight.sh --upload   # archive and upload
```

Before the first run, sign in to the Apple ID in Xcode (Settings, Accounts), set your bundle ID
in `Config/Local.xcconfig` and create the app in App Store Connect with that bundle ID.
Each run uses the time as its build number. The team ID is passed in and is not stored in the
repository.

## Credits and licences

- Zen's logo, colours and gradient rules come from
  [zen-browser/desktop](https://github.com/zen-browser/desktop), published under the Mozilla
  Public License 2.0. Zen's names and logo belong to the Zen team.
- Block lists: EasyList, EasyPrivacy and EasyList Cookie by the EasyList authors (GPLv3 or
  CC BY-SA 3.0), and AdGuard's mobile ads filter (GPLv3). The script converts them with
  AdGuard's SafariConverterLib, which is not shipped in the app.
- Reader mode uses Mozilla's Readability.js (Apache License 2.0).
- The layout follows Arc Search by The Browser Company. No Arc code or artwork is used.

## Licence

The app's code is published under the Mozilla Public License 2.0, like the rest of this
repository; see [LICENSE](../../LICENSE).
