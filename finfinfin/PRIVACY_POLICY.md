# Privacy Policy for FinFinFin

**Last updated:** December 23, 2026  
**Developer / Publisher:** Arcticascetic  
**App Identifier:** `io.github.arcticascetic.finfinfin`

## 1. Summary

FinFinFin is a **local-first** personal budgeting and shared-ledger app. **We do not operate cloud servers, do not require user accounts, do not collect analytics or telemetry, and do not sell or share personal data with third parties.**

## 2. Data Stored on Your Device

All financial entries, categories, spending limits, notes, and preferences you enter are stored locally on your device in an application-private directory (or a custom directory you explicitly select in Settings).

## 3. Optional Local-Network (LAN) Synchronization

If you enable **Auto-Sync on Shared Network** (or manually connect to a peer by IP:Port), FinFinFin communicates **directly peer-to-peer** with other devices on your local network that share the same **Ledger Group ID** (and optional passphrase):

- Discovery beacons are authenticated using HMAC-SHA256.
- Synced ledger payloads are compressed and encrypted end-to-end between peers using Encrypt-then-MAC (HMAC-SHA256-CTR + HMAC-SHA256).
- On iOS, peer discovery uses Apple Bonjour (`_finfinfin._tcp`). On Android, a Wi-Fi `MulticastLock` is held only while the app is active in the foreground.
- No ledger data leaves your local network or passes through developer-operated servers.

## 4. Import & Export

You may optionally import or export ledger data as JSON or CSV files using your operating system's native file picker. Files you export are saved solely to the location you choose.

## 5. Data Deletion

You can delete individual entries at any time or permanently erase all local ledger data via **Settings -> Reset All Data**. Uninstalling the app removes its default local storage directory.

## 6. Children's Privacy

FinFinFin does not knowingly collect personal information from anyone, including children under 13.

## 7. Contact

For privacy questions or support, please open an issue at:  
https://github.com/Arcticascetic/finfin/issues
