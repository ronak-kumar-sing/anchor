# Anchor — Personal Student Life OS

> **Stop reacting to your day. Start owning it.**

Anchor is one dashboard for your student life. It answers four questions every morning:
**Where did my time go? How much time do I have left? Am I progressing? What's happening around me?**

🌐 **Website: [ronak-kumar-sing.github.io/anchor](https://ronak-kumar-sing.github.io/anchor/)**

It runs on **Android** and **macOS** (with Windows, Linux and Web buildable from source). Your data stays on your device unless you turn on sync.

<p align="center">
  <img src="docs/screenshots/android-dashboard.png" width="280" alt="Anchor dashboard" />
  &nbsp;&nbsp;
  <img src="docs/screenshots/android-setup.png" width="280" alt="Anchor permission setup" />
</p>

---

## ⬇️ Download

| Platform | Download | Requirements |
|---|---|---|
| **Android** | [**Anchor-android.apk**](https://github.com/ronak-kumar-sing/anchor/releases/latest/download/Anchor-android.apk) | Android 7.0+ |
| **macOS** | [**Anchor-macOS.dmg**](https://github.com/ronak-kumar-sing/anchor/releases/latest/download/Anchor-macOS.dmg) | macOS 12+ (Apple Silicon & Intel) |

All versions and checksums: **[Releases page](https://github.com/ronak-kumar-sing/anchor/releases)**

---

## 📱 Install on Android

1. Open the **[APK download link](https://github.com/ronak-kumar-sing/anchor/releases/latest/download/Anchor-android.apk)** on your phone.
2. When the download finishes, tap the file (or find it in **Files → Downloads**).
3. If Android says *"For your security, your phone is not allowed to install unknown apps from this source"*:
   tap **Settings** → turn on **Allow from this source** → go back.
4. Tap **Install**.
5. If **Google Play Protect** shows a warning ("App not scanned" or "Unsafe app"), tap **More details → Install anyway**.
   This appears because the app isn't on the Play Store and asks for screen-time and accessibility access, which the focus features need.
6. Open **Anchor** and go through **Permission Control** (you can tap **Skip** and grant later).

### Permissions explained

| Permission | Why Anchor asks | Required? |
|---|---|---|
| Notifications | Morning brief and task reminders | Recommended |
| Storage | Save journal, progress and settings locally | Recommended |
| Usage Access | Show your real screen time per app | For Screen Mirror |
| Display over other apps | Floating screen-time widget | Optional |
| Accessibility ("Anchor Focus Guard") | Block distracting apps during focus time | Optional |
| Notification access | WhatsApp Digest (summarise group messages) | Optional |

To grant **Usage Access**, **Accessibility** or **Notification access** later, go to Android **Settings**, search for the name, then pick **Anchor**.
On Android 13+, if Accessibility is greyed out ("Restricted setting"), open **Settings → Apps → Anchor → ⋮ (top right) → Allow restricted settings**, then try again.

---

## 💻 Install on macOS

1. Download **[Anchor-macOS.dmg](https://github.com/ronak-kumar-sing/anchor/releases/latest/download/Anchor-macOS.dmg)** and double-click it.
2. Drag **Anchor** onto the **Applications** folder.
3. The first time you open it, macOS will say *"Anchor can't be opened because Apple cannot check it for malicious software"*. This is normal for apps distributed outside the App Store. To open it:
   - Open **System Settings → Privacy & Security**, scroll down, and click **Open Anyway** next to the Anchor message. Confirm with your password.
   - **Or** in Terminal run:
     ```bash
     xattr -dr com.apple.quarantine /Applications/Anchor.app
     ```
4. Open Anchor from Applications or Launchpad. You only need to do step 3 once.

---

## ⚙️ First-time setup (optional integrations)

Everything works offline out of the box. To unlock more, open **Settings** in the app:

| Feature | What to enter | Where to get it |
|---|---|---|
| Task sync with Todoist | **Todoist API Token** | Todoist → Settings → Integrations → Developer |
| Cloud AI coach | **Gemini API Key** | [Google AI Studio](https://aistudio.google.com/app/apikey) (free tier available) |
| Offline AI coach | Nothing; tap **Open Chat** on the AI Daily Coach card to download a small on-device model | n/a |
| Sync between your phone & Mac | **Cloud Sync → Sync Key** | Each install generates its own private key. Copy the key from one device and paste it into the other to link them. **Never share your Sync Key**: anyone with it can read your synced data. |

---

## ✨ Features

- **Morning Brief**: daily cockpit with focus tasks, weather, check-in and AI coach
- **Independence Clock**: countdown to your target date (graduation, placement, etc.)
- **Screen Mirror**: honest, always-visible screen-time tracking
- **Focus Guard / SmarterPhone**: block distracting apps, grayscale mode, minimal launcher
- **Task Command Center**: tasks and subtasks with Todoist two-way sync
- **Life Progress Board**: streaks, journal and weekly trends
- **Placement Tracker**: track applications and prep topics
- **WhatsApp Digest**: surfaces deadlines and notices from noisy groups
- **AI Daily Coach**: Gemini (cloud) or a fully offline on-device model
- **Home-screen widgets** (Android): streak and today's tasks

---

## 🛠️ Build from source

### Prerequisites
- [Flutter](https://docs.flutter.dev/get-started/install) **3.50+** (Dart 3.12+). Check with `flutter doctor`.
- **Android:** [Android Studio](https://developer.android.com/studio) with Android SDK and an emulator or a phone with USB debugging
- **macOS:** Xcode 16+ and CocoaPods (`brew install cocoapods`)

### Run it

```bash
git clone https://github.com/ronak-kumar-sing/anchor.git
cd anchor/anchor          # the Flutter app lives in this sub-folder
flutter pub get
flutter run               # pick a device when asked
```

**In Android Studio:** *File → Open* → select the `anchor/anchor` folder → wait for Gradle sync → pick your emulator or phone from the device dropdown → press ▶ **Run**.

### Build installers

```bash
# Android APK  → build/app/outputs/flutter-apk/app-release.apk
flutter build apk --release

# macOS app    → build/macos/Build/Products/Release/Anchor.app
flutter build macos --release

# macOS DMG (drag-to-Applications)
mkdir -p dmg && cp -R build/macos/Build/Products/Release/Anchor.app dmg/ && ln -s /Applications dmg/Applications
hdiutil create -volname Anchor -srcfolder dmg -ov -format UDZO Anchor-macOS.dmg

# Windows / Linux / Web (build on that OS)
flutter build windows --release
flutter build linux --release
flutter build web --release
```

**Android release signing:** create `anchor/android/key.properties` (it's gitignored):
```properties
storePassword=<password>
keyPassword=<password>
keyAlias=<alias>
storeFile=/absolute/path/to/your-release-key.jks
```
If this file is missing, release builds are signed with the debug key so they still build and install.

### Project layout

```
anchor/          Flutter app (Android, iOS, macOS, Windows, Linux, Web)
  lib/modules/   Feature modules (morning_brief, task_center, smarterphone, …)
backend/         Vercel serverless API for encrypted cross-device sync
extension/       Browser extension for desktop focus blocking
docs/            Screenshots
(gh-pages branch) Landing page at ronak-kumar-sing.github.io/anchor
```

---

## 🔒 Privacy

- No accounts, no ads, no third-party analytics.
- Data lives in a local database on your device.
- Cloud sync is optional. Synced data is stored encrypted on the server with a key derived from **your** Sync Key, which each install generates randomly.

---

## 🤝 Contributing

Issues and pull requests are welcome. Please open an issue first for big changes.

If Anchor helps you, a ⭐ on the repo helps others find it!
