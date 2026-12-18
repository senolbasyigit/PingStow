# PingStow

A local notification archive for Android and iOS. Notifications are stored encrypted on the device and never leave it: there is no server, account or network permission. Flutter shows a searchable timeline, per-app controls and version history. The interface is in Turkish.

| Platform | How notifications arrive | Status |
| --- | --- | --- |
| Android 7.0+ | A notification listener saves the title and text that Android exposes | Tested on emulators and a TECNO KM6 |
| iOS 27+ | A Shortcuts automation passes each notification to the **Bildirimi Kaydet** action | Builds and runs in the iOS 27.2 simulator; not yet tested on a physical iPhone |

## Download

Get the files from the [latest release](../../releases/latest).

- **Android:** install `PingStow-<version>-android.apk`. Allow installs from your browser or file manager when Android asks. Compare the file with `SHA256SUMS.txt` if you want to verify it.
- **iOS:** there is no App Store build. `PingStow-<version>-ios-unsigned.ipa` must be signed before it can be installed. See [Installing on iPhone with Sideloadly](#installing-on-iphone-with-sideloadly). You can also build from source with Xcode.

## Installing on iPhone with Sideloadly

The iOS build has not been tested on a physical iPhone yet. You need:

- an iPhone with iOS 27 or later and a USB cable
- a Windows PC or a Mac
- an Apple ID (a free one works)

1. **Windows only:** install iTunes and iCloud from apple.com, not from the Microsoft Store. Sideloadly needs their device drivers.
2. Install [Sideloadly](https://sideloadly.io) and download `PingStow-<version>-ios-unsigned.ipa` from the [latest release](../../releases/latest).
3. Connect the iPhone with the cable, unlock it and tap **Trust** when it asks about the computer.
4. Open Sideloadly. Select the iPhone, enter your Apple ID and drag the IPA onto the window, then select **Start**. Sideloadly asks for your Apple ID password and, if enabled, a two-factor code. They are sent to Apple to create a signing certificate.
5. On the iPhone, open **Settings → Privacy & Security → Developer Mode**, turn it on and restart when asked. After the restart, confirm **Turn On**.
6. Open **Settings → General → VPN & Device Management**, select your Apple ID under Developer App and tap **Trust**.
7. Open PingStow and follow [Start here (iOS)](#start-here-ios) to set up the Shortcuts automation.

With a free Apple ID the app stops opening after 7 days. Connect the iPhone and repeat step 4 before then. Signing again keeps the archive, because the app is updated in place. Deleting the app deletes the archive and its key. A free Apple ID can have at most 3 sideloaded apps installed at a time.

## Start here (Android)

1. Open PingStow and read the recording notice. Select **Kaydı etkinleştir**, grant notification access in Android, then return to the app.
2. Look for **Bağlı**. Foreground protection uses a visible notification with a stop action when notifications are allowed. You can also pause recording in **Ayarlar**.
3. Send a harmless test notification. Tap its card to view the original text and updates. A dismissal records what happened to the notification. It cannot establish who deleted a message.
4. Under **Kaynaklar**, hide a source from the combined feed, block future capture, or delete its archived notifications. Hiding keeps collecting. Blocking keeps existing history.
5. Set a retention period and consider enabling the archive lock before storing private content.

The Android listener cannot recover messages that never appeared in a notification. Android can redact protected fields. Work profiles, customized notification layouts and vendor battery controls can affect delivery. The app never requests permission to read messages from the source app.

## Start here (iOS)

iOS does not let apps read other apps' notifications. PingStow uses the Shortcuts notification trigger introduced in iOS 27 instead.

1. Open PingStow and select **Kaydı etkinleştir**, then open **Kurulum rehberi**.
2. In Shortcuts, create a new personal automation with the **Notification** trigger and choose the apps to archive.
3. Set it to run immediately, then add PingStow's **Bildirimi Kaydet** action and pass the notification's app name, title and body to it.
4. Allow notification previews for those apps. Hidden previews reach Shortcuts without their text.
5. Send yourself a test message and check **Geçmiş**.

Shortcuts decides when the automation runs. Some notifications may be skipped, so treat the archive as best effort. The iOS version shares the Android archive format and search, favorites, source controls, retention and the Face ID or passcode lock. Password-protected backup, picture previews and the optional modules are Android only for now.

## History and data protection

- Search covers available versions, including earlier text beyond the first page. Date, source and favorites filters can be combined. Selecting a hidden source explicitly includes it. Matching rows are paginated in groups of 50. Identical consecutive title, body and image values for an active notification key are coalesced. Reposting after a detected removal starts a new group.
- A listener reconnect reconciles the active notification snapshot. Items first seen this way are labeled **Bağlantıda görüldü**. Missed transient events cannot be recreated. The source timestamp and observation time may differ.
- Text, source details, picture previews and module messages are encrypted with AES-GCM. Android Keystore protects the local data key. Group identifiers, timestamps, hashed package and notification keys, favorite flags and preferences are metadata outside payload encryption. The OS backup flag is off. Uninstalling can destroy access to the local key. Deletion is logical rather than guaranteed secure erasure of storage blocks.
- The optional archive lock authenticates through Android biometric or device credentials. It gates viewing while the listener can continue writing. It does not require authentication for every cryptographic operation. On Android the activity suppresses screenshots and release builds are not debuggable. On iOS the lock uses Face ID, Touch ID or the device passcode, and the data key stays in this device's Keychain. It does not move to another device, so an archive restored from a backup there cannot be opened.
- Records are retained until deleted by default. Choose 7, 30 or 90 days to expire older entries including favorites and module events. Maintenance is opportunistic during use and recording. The in-app deletion prompt shows the affected count. Backups outside the app are independent.
- Picture capture is off by default. Eligible big-picture bitmaps are converted to JPEG previews up to 720 pixels on the long side and 512 KiB. Arbitrary attachments, videos, voice messages and full-resolution originals are not retrieved.
- On Android 8 and newer, **Yedekle** exports a password-protected file through the system picker. Use a unique passphrase of 12–256 characters and store it separately. The file includes archived notifications, their versions, favorites and stored previews. Module logs and preferences are excluded. A provider chosen in the picker may upload the file. Select local storage for offline use.
- Restore merges versions by ID and applies the current retention period. A forgotten passphrase cannot be recovered. The format uses a random salt, PBKDF2-HMAC-SHA256 with 600,000 iterations, and ordered AES-GCM frames with an authenticated terminator. Restore runs in a database transaction. Never share an archive or include real notification data in a bug report.

## Optional modules

Each switch starts off. Disabling the last one removes the modules tab. Previous module events remain until cleared or expired. Each log is limited to 2,000 events. Refresh the event page to see new rows.

| Module | What it records |
| --- | --- |
| Device | Battery percentage, charging and screen transitions while the receiver is active |
| System | PingStow listener connection events and selected text logs |
| Network | Device-wide traffic deltas and the current transport, sampled roughly every 30 seconds while running |
| Apps | Foreground and background activity transitions reported by Android Usage Access |
| Developer | Manually selected text logs from the system file picker |

System and developer file imports are limited to 256 KiB and 500 lines. Remove credentials in advance. Simple field masking cannot identify every secret. Network totals include traffic outside PingStow. No VPN, message interception, packet content or DNS capture is used.

## Background behavior

On TECNO KM6, the manufacturer may freeze an app even when a foreground service is running. If events arrive only after opening PingStow, use **Ayarlar → Tecno güç yönetimi**, find PingStow and select **Kısıtlama yok**. This may increase battery use. Restore **Akıllı Yönetim** to undo it. Menu availability varies by firmware. After restarting, open the app to resume foreground protection if it is inactive. Force-stopping an app can prevent Android from restarting it.

## Build and test

The Android project targets Flutter 3.50.3, Dart 3.14, JDK 17, Android SDK 36 and NDK 27.1.12297006. Minimum Android API 24. No backend or account is required. Flutter debugging adds an internet permission to debug builds.

    flutter pub get
    flutter analyze
    flutter test
    flutter build apk --debug

For native checks, use a disposable Android 13 emulator. The instrumentation package contains a test-only notification fixture. Do not install it on a personal device. Run the commands from the repository root in PowerShell with a single test emulator selected.

    Push-Location android
    .\gradlew.bat :app:assembleDebugAndroidTest
    Pop-Location
    adb -e install -r build/app/outputs/flutter-apk/app-debug.apk
    adb -e install -r -t build/app/outputs/apk/androidTest/debug/app-debug-androidTest.apk
    adb -e shell am instrument -w com.persistsoft.pingstow.test/com.persistsoft.pingstow.ArchiveChecks

The test runner uses a temporary database and reports archive=PASS when its checks succeed. Its optional verify mode expects a pre-seeded upgrade fixture.

Release builds read their signing key from `android/key.properties` (`storeFile`, `storePassword`, `keyAlias`, `keyPassword`). The file is ignored by git. Without it, `flutter build apk --release` signs with the local debug key, and such an APK cannot update one signed with the release key.

### iOS

The iOS app needs macOS with Xcode 27 and Flutter's Swift Package Manager support. The archive, the **Bildirimi Kaydet** App Intent and the method channel used by Flutter live in the `apple/PingStowKit` Swift package.

    flutter config --enable-swift-package-manager
    flutter build ios --simulator --debug
    cd apple/PingStowKit && swift test

Without a Mac, the workflows in `.github/workflows` run the same steps on GitHub's macOS runners. **iOS app** builds for the simulator, checks that the App Intent is registered, launches it on iOS 27.2 and can produce an unsigned IPA. **PingStowKit** runs the Swift tests on macOS and in the simulator.

## License

[MIT](LICENSE)
