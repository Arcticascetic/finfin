# FinFinFin Publishing Guide (Android, iOS, Windows)

Everything in the repository is now configured for publishing under:
- **Display Name**: `FinFinFin`
- **App ID / Bundle ID**: `io.github.arcticascetic.finfinfin`
- **Publisher / Company**: `Arcticascetic`

Below are the remaining **account / signing / store submission** actions that cannot be automated locally.

---

## 1. Host Your Privacy Policy

Publish [`PRIVACY_POLICY.md`](../PRIVACY_POLICY.md) at a public HTTPS URL (e.g., GitHub Pages or your repository's public raw/pages URL). Both Google Play and the Apple App Store require this URL.

---

## 2. Android (Google Play Store)

1. **Create an upload keystore** (back it up securely — never commit it):
   ```sh
   keytool -genkey -v -keystore android/upload-keystore.jks ^
     -keyalg RSA -keysize 2048 -validity 10000 -alias upload
   ```
2. **Copy `android/key.properties.example` -> `android/key.properties`** and fill in your passwords/alias (already git-ignored).
3. **Build the release App Bundle**:
   ```sh
   flutter build appbundle --release
   ```
   Output: `build/app/outputs/bundle/release/app-release.aab`
4. **Google Play Console setup**:
   - Enable **Play App Signing**.
   - **Data Safety Form**: Select *No data collected* / *No data shared* (all storage is on-device; optional LAN sync is direct peer-to-peer on the user's own local network).
   - **Financial Features Declaration**: Declare the app as a personal expense/budgeting tracker (no banking, lending, or crypto services).
   - Note: New personal developer accounts require a 14-day closed test with 12+ opted-in testers before production rollout.

---

## 3. iOS (Apple App Store)

Requires a **Mac with Xcode** and an **Apple Developer Program** membership (\$99/yr).

1. Open `ios/Runner.xcworkspace` in Xcode:
   - Under **Signing & Capabilities**, select your Apple **Team** and enable automatic signing for `io.github.arcticascetic.finfinfin`.
   - Confirm [`ios/Runner/PrivacyInfo.xcprivacy`](../ios/Runner/PrivacyInfo.xcprivacy) is checked under **Target Membership -> Runner**.
2. Build & archive:
   ```sh
   flutter build ipa --release
   ```
   Upload `build/ios/ipa/*.ipa` via **Transporter** or Xcode Organizer.
3. **App Store Connect Review Notes**: Mention:
   > "FinFinFin works fully offline as a standalone budgeting app. Local-network sync (Bonjour `_finfinfin._tcp`) is optional for syncing between two devices on the same Wi-Fi network, so 'Discovered Peers' will be empty on a single review device."
4. **No restricted multicast entitlement needed**: Discovery on iOS now uses native Bonjour (`NetService` / `NetServiceBrowser`).

---

## 4. Windows (Microsoft Store MSIX & Direct Installer)

Run the helper script from PowerShell:
```powershell
.\windows\packaging\build_windows_packages.ps1
```

### Option A — Microsoft Store (Recommended / Lowest Friction)
- Update `Identity Name` and `Publisher` in [`windows/packaging/msix/AppxManifest.xml`](../windows/packaging/msix/AppxManifest.xml) to match your Microsoft Partner Center app reservation.
- Package with `makeappx` (automatically run by `build_windows_packages.ps1` if the Windows SDK is installed) or via the `msix` pub tool.
- Microsoft signs the Store MSIX and installs `Microsoft.VCLibs.140.00.UWPDesktop` automatically — zero SmartScreen warnings.

### Option B — Direct `.exe` Installer (Inno Setup 6)
- Install [Inno Setup 6](https://jrsoftware.org/isinfo.php).
- (Recommended) Download `vc_redist.x64.exe` from Microsoft and drop it into `windows/packaging/inno/` so clean Windows machines get the VC++ runtime automatically.
- Run `build_windows_packages.ps1` -> produces `windows/packaging/output/FinFinFin-Setup-1.0.0-x64.exe`.
- For public web downloads without SmartScreen warnings, sign both `finfinfin.exe` and the Setup `.exe` using **Azure Artifact Signing** or an Authenticode certificate.

---

## 5. LAN Sync Pairing UX Note

By default, all devices in the same `ledgerId` (e.g. `default-household`) automatically derive a shared key and encrypt/authenticate all LAN sync traffic with zero configuration. For extra protection on shared/public Wi-Fi, users can set an optional passphrase in the **Sync** tab and use **Copy Code** / **Join** (`FIN1:...`) to pair devices in one tap.
