# esign-tweaks
Typ: privat

Public repo github.com/atakan72/esign-tweaks (public so macOS Actions minutes are free). Generic iOS tweaks for the
esign-server (../esign-server), Objective-C runtime hooks, no Substrate.

- Build: only in CI (`.github/workflows/build.yml`, macOS runner): `scripts/build-tweaks.sh` → out/*.dylib,
  `scripts/build-app.sh` per matrix app → out/<slug>.ipa, `scripts/make_index.py` → tweaks.json + apps.json,
  uploaded to the rolling release `latest`. Deploy = push to main (one path). Check: `gh run watch`.
- New tweak: `tweaks/<id>/Tweak.m` + entry in `tweaks/catalog.json` (German name/description for the UI).
- Own app `apps/signieren` (XcodeGen, `scripts/build-own.sh`, CI job `own` incl. simulator screenshot artifact):
  app + widget + Safari blocker/dark mode. Server writes its URL into `ESServer` and signs with one explicit
  profile per bundle ID. Live Activity attributes type must stay `JobAttributes` (server push names it).
- Tweak with a user value: catalog entry gets `"param"` (prompt text) and the source a 64-byte
  `char PARAM[64] = "ESIGN_PARAM_PLACEHOLDER"`; the server writes the value in (letters, digits . , - _), see fakeloc, lang, timelimit.
- build-any.yml: started by the server ("Aus Quellcode bauen"), builds any public repo via scripts/build-any.sh
  (+ prepare-project.sh: XcodeGen/Tuist/CocoaPods), read-only token, artifact "ipa" only, no release write.
- Matrix apps: IceCubes, Mlem, Wikipedia, pinned before 2026-09 (newer need a newer SDK than the runner has).
  Swiftfin, Kiwix, Provenance tried 2026-12-09 and dropped (package resolution / prebuilt framework missing).
- netlog: server patches the `ESIGN_SERVER_URL_PLACEHOLDER` bytes with its URL before injection.
- Never in this public repo: the tailnet host name, keys, anything personal. No paid-feature unlocks.
- Not verifiable here: behaviour on a device (Atakan tests).
