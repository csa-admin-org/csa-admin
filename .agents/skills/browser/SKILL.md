---
name: browser
description: >
  CSA Admin UI QA in the browser: tenant launcher, admin/members origins,
  auto sign-in, and become-member. Use when opening the app, clicking through
  admin or members portals, or verifying UI. Not for production scraping or
  Query API (query skill).
---

# Browser

Origins and auth shortcuts for CSA Admin UI QA. Use whichever browser tool the current environment provides (`preview_*`, `agent-browser`, etc.).

## Launcher first

Open the tenant index to pick a host (`$PORT` defaults to `3000`; worktrees may use another port):

| Context | URL |
| --- | --- |
| Local `bin/dev` / Cloud Agent / VM | `http://127.0.0.1:$PORT` or `http://localhost:$PORT` (dev only, no basic auth) |
| Mac with mise daemons (starts on demand) | `$WEB_URL` from `mise env`: `https://csa-admin.dev.thibaud.gg`, or `https://<worktree>.csa-admin.dev.thibaud.gg` in a worktree (also as `mc.` subdomain) |
| Production ops | `https://mc.csa-admin.org` (HTTP basic) |

Resolve hosts from the launcher or `config/tenant.yml`. Never invent hosts from a tenant slug. `acme` is test-only.

## Origins & auth

- Default local origins: `http://admin.<sld>.localhost:$PORT` and the tenant's configured members host on `.localhost:$PORT` (with mise daemons: the same labels under `$WEB_URL`, e.g. `https://admin.<sld>.<worktree>.csa-admin.dev.thibaud.gg`).
- Admin and members portals have separate host-scoped cookie contexts; opening members does not replace the admin session.
- **Admin sign-in (dev):** when `AUTO_SIGN_IN_ADMIN_EMAIL` / `auto_sign_in_admin_email` is set, visiting an `admin` subdomain signs in automatically. Prefer this over typing passwords.
- **Members QA:** never password-login as a member. From the member page in admin, trigger the become control (`become_member` / `become-member#open`), which opens a new tab in the same browser session. Wait until the new tab leaves `about:blank`, then switch to it (`agent-browser tab` → `t2`); a fresh session will not have that login.
