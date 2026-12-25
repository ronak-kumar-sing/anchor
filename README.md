# Anchor: a personal student life OS

> **Stop reacting to your day. Start owning it.**

[![CI](https://github.com/ronak-kumar-sing/anchor/actions/workflows/ci.yml/badge.svg)](https://github.com/ronak-kumar-sing/anchor/actions/workflows/ci.yml)

Anchor is one dashboard for a student's day. It shows where your time went, how much is left before your goal date, whether you are making progress, and what needs attention. It is a Flutter app released for **Android** and **macOS** (it also has Windows, Linux and Web targets), with a small sync backend and a browser extension.

Website: [ronak-kumar-sing.github.io/anchor](https://ronak-kumar-sing.github.io/anchor/)

<p align="center">
  <img src="docs/screenshots/android-dashboard.png" width="280" alt="Anchor dashboard on Android" />
  &nbsp;&nbsp;
  <img src="docs/screenshots/android-setup.png" width="280" alt="Anchor permission setup on Android" />
</p>

## Features

- **Morning Brief:** today's tasks, an intention line, a check-in, weather and an AI coach
- **Independence Clock:** days left until your target date, with a streak and a timeline
- **Task Center:** tasks and subtasks, with optional two-way Todoist sync
- **Progress board:** streaks, journal and weekly trends
- **Placement tracker:** applications and preparation topics
- **AI coach:** a small on-device model, a local Ollama server, or Gemini
- **Focus tools (Android):** screen-time view, app blocking, grayscale, a minimal home launcher and two home-screen widgets
- **WhatsApp digest:** picks deadlines and notices out of group messages
- **Desktop extras:** a local server (`http://127.0.0.1:8765`) that the browser extension and MCP clients connect to

## Download

| Platform | File | Requirements |
|---|---|---|
| Android | [Anchor-android.apk](https://github.com/ronak-kumar-sing/anchor/releases/latest/download/Anchor-android.apk) | Android 7.0+ |
| macOS | [Anchor-macOS.dmg](https://github.com/ronak-kumar-sing/anchor/releases/latest/download/Anchor-macOS.dmg) | macOS 12+ |

Checksums are on the [Releases page](https://github.com/ronak-kumar-sing/anchor/releases).

> **The v1.0.0 downloads are older than the code here.** They turn cloud sync on by default (switch off **Settings → Cloud Sync → Auto-Sync** if you do not want your data uploaded), and they do not carry deletions between devices. Build from source for the current behaviour.

### Install on Android

1. Open the APK link on your phone and tap the downloaded file.
2. If Android blocks it, tap **Settings**, turn on **Allow from this source**, and go back.
3. Tap **Install**. If Play Protect warns you, choose **More details → Install anyway**. The app is not on the Play Store and asks for sensitive permissions.
4. Open Anchor and go through the permission screen. Every permission can be skipped and granted later.

| Permission | Used for |
|---|---|
| Notifications | Morning brief and reminders |
| Storage | Saving your data on the device |
| Usage access | Screen time per app |
| Accessibility ("Anchor Focus Guard") | Blocking distracting apps |
| Notification access | WhatsApp digest |
| Display over other apps | Requested, but no floating widget is built yet. You can skip it. |

On Android 13+, if Accessibility is greyed out, open **Settings → Apps → Anchor → ⋮ → Allow restricted settings**.

### Install on macOS

Drag Anchor from the DMG into **Applications**. The app is not notarised, so the first launch is blocked. Open **System Settings → Privacy & Security** and click **Open Anyway**, or run:

```bash
xattr -dr com.apple.quarantine /Applications/Anchor.app
```

## Set up integrations (all optional)

The core app works without any key. Enter these in **Settings**:

| Feature | What to enter |
|---|---|
| Todoist sync | An API token from Todoist → Settings → Integrations → Developer |
| Gemini coach | A key from [Google AI Studio](https://aistudio.google.com/app/apikey) |
| Offline coach | Nothing. Tap **Open Chat** on the coach card to download a model |
| Phone and computer sync | The same **Sync Key** on both devices, then turn on **Auto-Sync** or press **Sync Everything Now** |

## Build from source

You need [Flutter 3.44.1](https://docs.flutter.dev/get-started/install) (the version CI uses). Android builds also need the Android SDK and Java 17. macOS builds need Xcode and CocoaPods.

```bash
git clone https://github.com/ronak-kumar-sing/anchor.git
cd anchor/anchor                  # the Flutter app is in this sub-folder
flutter pub get --enforce-lockfile
flutter run                       # pick a device
```

Release builds:

```bash
flutter build apk --release       # build/app/outputs/flutter-apk/app-release.apk
flutter build macos --release     # build/macos/Build/Products/Release/Anchor.app
flutter build web --release       # build/web
flutter build windows --release   # on Windows
flutter build linux --release     # on Linux
```

To sign Android releases, create `anchor/android/key.properties` (ignored by Git). Without it, release builds use the debug key.

```properties
storePassword=your_store_password
keyPassword=your_key_password
keyAlias=your_key_alias
storeFile=/absolute/path/to/your-release-key.jks
```

### Environment variables

All of them are optional. Copy [`anchor/.env.example`](anchor/.env.example) to `anchor/.env` and fill in what you need. The desktop app reads `.env` from the folder it is started in and uses it only for settings that are still empty. On any native build, **Settings → Load .env** can import most values from a file you pick.

| Variable | Example | Used for |
|---|---|---|
| `TODOIST_API_TOKEN` | `your_todoist_api_token` | Todoist sync |
| `GEMINI_API_KEY` | `your_gemini_api_key` | Gemini coach |
| `GEMINI_MODEL` | `gemini-3.5-flash-lite` | Model name (Load .env only) |
| `USER_NAME` | `Your Name` | Greeting |
| `WEATHER_CITY` | `Ludhiana` | Weather card |
| `INDEPENDENCE_LABEL`, `INDEPENDENCE_DATE` | `Graduation`, `2027-06-30` | Countdown (Load .env only) |
| `DISTRACTION_LIMIT_MINUTES` | `120` | Daily limit (Load .env only) |
| `ANCHOR_CLOUD_URL` | `https://your-backend.vercel.app` | Your own sync backend |
| `ANCHOR_SYNC_KEY` | a random string of 16+ characters | Fixed sync key |

## Browser extension

The extension blocks distracting sites and turns sites grayscale. It talks to the desktop app on `127.0.0.1:8765`.

1. Start the desktop app.
2. Open `chrome://extensions`, turn on **Developer mode**, click **Load unpacked**, and choose the `extension/` folder.

## WhatsApp bridge (desktop)

The Android app reads group notifications directly. On desktop, a local bridge links to WhatsApp as a companion device. It needs Node 18+ and only listens on `127.0.0.1:3847`. It uses the unofficial [Baileys](https://github.com/WhiskeySockets/Baileys) library, so WhatsApp may restrict accounts that use it.

```bash
cd anchor/whatsapp-bridge
npm ci
npm start
```

## Sync backend

`backend/` holds three Vercel functions: `/api/sync`, `/api/health` and `/api/version`. The app points to a hosted copy by default. To run your own:

1. Create a Vercel project with `backend/` as its root directory.
2. Add an Upstash Redis store (`KV_REST_API_URL` and `KV_REST_API_TOKEN`, or `UPSTASH_REDIS_REST_URL` and `UPSTASH_REDIS_REST_TOKEN`), or a Vercel Blob store (`BLOB_READ_WRITE_TOKEN`). Without one, data is kept in memory and lost on restart.
3. Put your deployment's URL in **Settings → Cloud Sync → Cloud Backend URL**.

## Tests

```bash
# Flutter app. The sync tests start the real backend code, so install it first.
cd backend && npm ci
cd ../anchor
flutter pub get --enforce-lockfile
flutter analyze --no-fatal-infos
flutter test

# Backend and WhatsApp bridge
cd ../backend && npm test
cd ../anchor/whatsapp-bridge && npm ci && npm test
```

On Linux, `flutter test` also needs the SQLite development package (`libsqlite3-dev`). CI runs these checks, a web build and an Android debug build on every push.

## Privacy and limitations

- No accounts, ads or analytics. Data lives in a database on your device.
- **Cloud sync is off until you turn it on.** It sends tasks, progress, journal, placements and settings, including your Todoist and Gemini keys. The server encrypts them with a key derived from your Sync Key. This is **not end-to-end encryption**: the server sees the data while handling a request. Anyone with your Sync Key can read it, so do not share it.
- The app also contacts Open-Meteo (weather), Google Fonts, Hugging Face (only to download the offline model), and Todoist or Gemini when you add a key.
- The AI coach can change things in the app (for example, add a task) without asking first.
- Chat history and WhatsApp digests are not synced.
- Both devices should run the same version before you sync them.

## Project layout

```
anchor/                   Flutter app
  lib/modules/            Feature screens (morning_brief, task_center, smarterphone, ...)
  lib/data/               Drift database and API clients
  lib/core/services/      Sync, local server, focus tools
  whatsapp-bridge/        Desktop WhatsApp bridge (Node)
backend/                  Sync API (Vercel functions)
extension/                Chrome extension (Manifest V3)
docs/                     Screenshots
```

The landing page lives on the `gh-pages` branch.

## Contributing

Issues and pull requests are welcome. Please open an issue first for large changes.
