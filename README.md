# School Vault POS

> **This is the public copy of the project, here to be read.** It does not build for a till as it stands: the fingerprint reader maker's kit (the `.jar` files of `android/app/libs/` and the `.so` libraries of `android/app/src/main/jniLibs/`) and `android/app/google-services.json` are not included, and a few strings that identify our own service have been replaced.

The vendor till and field-agent app. Flutter, with the ZKTeco fingerprint
reader driven by native Android code. It replaces the Java app in
`ZKFingerPOS_modified1`; that folder was not changed.

## Design

The screens are the previous app's screens: same dark colours
(`lib/ui/theme.dart` is a copy of its `colors.xml`), same layout, same sizes,
same wording, same launcher icon. Do not restyle them. Three things are new
and were drawn in the same style: the bar that offers an update, the student's
screen, and the Link Card button on the enrolment screen.

## See it on a PC

Double-click `Open preview.bat`. It opens the built preview in your browser.
After changing code, rebuild it first:

```
flutter build web --release --no-web-resources-cdn --pwa-strategy=none
```

On a PC the app always opens as a **preview**: sample students, a pretend
reader, and buttons that stand in for a finger press or a card tap. The
preview cannot reach the database or the server, so nothing in it can move
real money.

The student's screen is a separate screen. On the till Android puts it on the
second display by itself; the vendor's screen never shows it. In the preview
it is a second browser window: press "Open the student's screen" (or open the
same address with `?screen=student`) and drag that window to another monitor.

Keep `--pwa-strategy=none`: without it the browser keeps an old copy of the
preview and a rebuild does not show.

## Build for the tills

One file is not kept in the repository: `android/app/google-services.json`,
which tells the app which database to use. Before the first build on a new
computer, download it from the Firebase console (Project settings > Your
apps > the Android app `com.zkfingerpos`) and put it in `android/app/`.
The built `.apk` files are not kept in the repository either.

```
flutter build apk --release --target-platform android-arm,android-arm64
```

(The fingerprint kit only exists for those two processor types.)

The file to install is `build/app/outputs/flutter-apk/app-release.apk`.

## Publish an update to vendors

1. In `pubspec.yaml` raise `version:` (for example `2.0.0+20` to `2.1.0+21`).
   The part before `+` is what vendors see; the number after `+` must go up
   every time.
2. Build the APK and upload it somewhere with an `https://` link.
3. In the admin portal: Settings, POS App Update. Enter the version and the
   link, then Publish.

Every till that is switched on shows an "Update now" bar within seconds. One
tap downloads the file and opens Android's installer. Setting a minimum
version makes the update compulsory.

### Signing

Android only installs an update that is signed with the same key as the app
already on the device. Release builds are currently signed with this
computer's debug key (`android/app/build.gradle.kts`), which means updates
must be built on this computer. Before handing the app out widely, create a
release key, keep a copy of it somewhere safe, and point `signingConfig` at
it.

## What talks to what

| Part | Where | Used for |
| --- | --- | --- |
| Firebase Realtime Database | `lib/services/live.dart` | sign-in, students and fingerprints, history, the vendor's balance and payout number, the update notice |
| School Vault backend (`Config/apiUrl`) | `lib/services/backend_api.dart` | fee preview, purchase, withdrawal, card lookup, balance, request status |
| Database sign-in (`/api/till/sign-in`) | `lib/services/till_auth.dart`, `FirebaseDatabaseSignIn` in `live.dart` | the till shows the database a pass from the server; nothing on screen |
| Fingerprint reader | `android/.../reader/ZKFingerManager.java`, `ReaderBridge.kt` | matching and enrolment |
| Card reader (NFC) | `android/.../CardBridge.kt` | card taps. A USB reader that types like a keyboard is read in `lib/ui/pos_screen.dart` |
| Second screen | `android/.../CustomerDisplayBridge.kt`, `lib/ui/customer_screen.dart` | what the student sees |

## The till signs in to the database (since 2.5.0)

The person at the till still types only their phone number. Before the usual
lookups the till asks the server for a pass (`POST /api/till/sign-in` with
`{"tab": "vendor" | "agent", "phone": "+2567..."}`) and signs in to the
database with it, so the database can be closed to anyone who is not a till,
the dashboard, the parent app or the server.

- No pass for any reason (an older server, the phone not known to the server,
  no connection, an answer later than 6 seconds): the till carries on not
  signed in, exactly as 2.4.3 did. This can never block a sign-in.
- A dashboard admin signing in as a field agent is named by the server's
  answer. The list of admins is read from the database only when the server
  gave no answer at all.
- A till that was left signed in before the update signs in silently on its
  next start, with the phone saved in its session. The lists wait for that
  (`GatedData`); the first screen and the saved copy of the students do not.
- Logging out signs the till out of the database too.
- The PC preview and the tests use `NoTillAuth` and never touch any of this.

## Rules the code enforces

* **One sale, one charge.** Each sale gets one id (`requestId`). If the answer
  is lost, the app asks the server what happened to that id
  (`/api/request-status`) instead of charging again. If it still cannot tell,
  it says so and never guesses "not charged".
* **Withdrawals go to the saved number only.** The app sends the vendor's id
  and the amount. The server pays the number stored against that vendor. No
  screen lets a number be typed.
* **Fingerprints are matched on the device.** The school's students and
  templates are saved on the device and loaded into the reader at start, then
  kept up to date in the background.

## Tests

```
flutter test
```

Covers the money rules above: double tap, a second finger mid-charge, lost
answers, lost requests, an old server, low balance, card taps.

## On GitHub

Two copies are kept, in the same account:

* `canteen-pay-pos-private` is the whole project. `git push` goes there.
* `canteen-pay-pos` is the public copy, for sharing a link. It is made by
  `bash tool/public_copy.sh push` and by nothing else: never push `main` to
  it. The script leaves out the fingerprint reader maker's kit and replaces a
  few strings that identify our own service.
