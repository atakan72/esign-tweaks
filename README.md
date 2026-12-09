# esign-tweaks

Small, generic iOS tweaks for re-signed (sideloaded) apps. No jailbreak, no Substrate: plain Objective-C runtime
hooks (plus [fishhook](https://github.com/facebook/fishhook) for C functions). Built by GitHub Actions on macOS and
published as assets of the `latest` release, with a catalog in `tweaks.json`.

| Tweak | What it does |
|---|---|
| `sideloadfix` | Strips keychain access groups, gives apps a local folder when an App Group is missing |
| `flex` | [FLEX](https://github.com/FLEXTool/FLEX) explorer, opened by a three-finger long press |
| `darkmode` | Forces the dark interface style |
| `noreview` | Disables `SKStoreReviewController` prompts |
| `fastanim` | Core Animation at double speed |
| `bigfont` | System fonts 15 % larger |
| `trackerblock` | Fails requests to known ad/tracking hosts |
| `netlog` | Sends method/host/path of every request to a server URL patched into the binary |

Inject with any signer that supports dylibs (`zsign -l tweak.dylib`). `apps.json` is an AltStore source with a few
open-source apps built unsigned from their own repositories.

Not included and not accepted: tweaks that unlock paid features or bypass app protections.
