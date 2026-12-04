---
name: cap-upgrade
description: >
  Operator runbook for the next self-hosted capd upgrade on
  cap.csa-admin.org. Use only when explicitly invoked. Covers the Kamal
  accessory, secret rotation, protocol pin, and the traps from the 4.0.14
  cutover. Not for Query API, locale copy, or a normal app deploy.
when-to-use: Use when the user invokes cap-upgrade or asks to upgrade the production Cap accessory.
argument-hint: "[target capd version]"
disable-model-invocation: true
---

# Cap upgrade

Self-hosted `capd` at `https://cap.csa-admin.org` (Kamal accessory `cap`, sibling `cap-valkey`, host bind mount `/root/csa-admin-cap/cap-data`, rakes in `lib/tasks/cap.rake`, HTTP in `Cap::Client`).

Never print `ADMIN_KEY`, `cap_api_key`, or any site secret. `CAP_ADMIN_KEY` in `.env` is dashboard login only; `CSA_ADMIN_API_TOKEN` is the Query API — neither is the Cap API key.

Read target release notes and `capd/src/server.js` before changing the pin; stop if create, `/siteverify`, or rotate payloads diverge from `Cap::Client`.

## Before switching the image

1. App code can ship first; keep `cap` on the running tag until the backup exists.
2. Snapshot Valkey inside the running container (`kamal accessory exec` starts a separate container and cannot reach it):
   ```bash
   ssh isle.thibaud.gg 'docker exec csa-admin-cap-valkey valkey-cli SAVE'
   ```
   Copy `/root/csa-admin-cap-valkey/cap-valkey-data/dump.rdb` off `isle` and verify its sha256 (hourly `--save 60 1` is not this backup). Rollback = that dump + previous image tag.
3. Run `kamal accessory reboot cap` (not `kamal cap-boot`, which is `accessory boot` and will not recreate a running container onto a new tag). Do not reboot `cap-valkey`.

## After boot

Confirm `GET /health` is 200 and read `docker logs csa-admin-cap`:

- Startup lists site/API keys whose stored hash is not `sha256:…` — rotate only keys on that list.
- `ENABLE_ASSETS_SERVER`, `WIDGET_VERSION`, and `WASM_VERSION` seed `Settings > Widget files` once, then env is ignored. Verify `/assets/widget.js` and `/assets/cap_wasm_bg.wasm`. Do not edit the URL pin in `config/importmap.rb` for a version bump.
- `RATELIMIT_IP_HEADER` is ignored; visitor IP is `PUT /server/settings/headers` with `{ ipHeader: "CF-Connecting-IP" }`.

## API key (if rotation is needed)

A v4 API key is `id_token` (must contain `_`; keys without `_` return 401). Only a dashboard session can mint it: `POST /auth/login` with `{ admin_key }`, send `Authorization: Bearer <base64({token, hash})>`, create one unscoped write key (omit `siteKeys`/`readonly`). The token is shown once — if lost, delete and mint a fresh one (never keep two current keys).

Save as `cap_api_key` in `config/credentials.yml.enc`, commit on `main`, push, then `kamal deploy` (Kamal builds from a git clone of the main checkout; deploying before push lets the next CI deploy revert to 401). Delete the old API key only after a rotate dry-run succeeds.

## Protocol, then secrets

Run from the job container (`CAP_INTERNAL_API_URL`), protocol first (does not interrupt `/siteverify`):

```bash
kamal app exec -r job "bin/rails cap:pin_sha256"
kamal app exec -r job "bin/rails cap:pin_sha256 CONFIRM=1"
kamal app exec -r job "bin/rails cap:rotate_secrets"
kamal app exec -r job "bin/rails cap:rotate_secrets CONFIRM=1"
```

- `cap:rotate_secrets` skips custom tenants unless `TENANT=` is set; follow the full walk with `TENANT=<demo and custom slugs from config/tenant.yml>` (skipped outdated keys print at the end). Rotate `CAP_DEVELOPMENT_SECRET_KEY` in `.env` by hand only if startup listed it.
- If a save fails after rotate, the rake prints that one secret and aborts (a second rotate overwrites it; recover from the dashboard if killed mid-flight).
- Never pass `FORCE=1` to `cap:setup` on a tenant that already has a key — it orphans the existing key.

## Verify

Restart `csa-admin-cap` and confirm startup logs show no `"older release"` lines (the widget-env deprecation line is expected). A headless browser 403 with `automated_browser` is `blockAutomatedBrowsers`, not a bad secret — confirm challenge returns 200 and smoke-test in a normal browser. Close any `Missing CAP_API_KEY` AppSignal error from pre-deploy runs once dry-run succeeds on the deployed image.
