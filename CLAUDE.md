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
- netlog: server patches the `ESIGN_SERVER_URL_PLACEHOLDER` bytes with its URL before injection.
- Never in this public repo: the tailnet host name, keys, anything personal. No paid-feature unlocks.
- Not verifiable here: behaviour on a device (Atakan tests).
