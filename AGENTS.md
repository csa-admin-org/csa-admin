# Agent Instructions

CSA Admin is a multi-tenant Rails app for Community Supported Agriculture organizations. Each tenant is an isolated SQLite database resolved from the request host, not an `org_id` column. Domain terms: `GLOSSARY.md` and the `glossary` skill.

## Commands

- Iterate with filtered `bin/ci` (`-g style|security|tests`, `-s "Style: RuboCop"`, `-f`); full suite: `bin/rails test:all` (`acme` tenant, parallel, WebMock — stub HTTP, no process-global mutable state); final gate: `bin/ci`.
- Setup: `mise bootstrap`. Upgrades: `mise run upgrade` / `bin/upgrade` (review the diff). Dev: `bin/dev`, run on demand via pitchfork as mise daemon `[daemons.web]` in `mise.toml` (also runs standalone; `browser` skill for hosts/auth; `acme` is test-only).

## Tenant & Code

- Switch with `Tenant.switch(name) { ... }` or `Tenant.switch_each`. Never query tenant models outside a switch, nest switches to another tenant, or carry Active Record objects across tenants. `TENANT` restricts `Tenant.all` (including `lib/tasks/database.rake`).
- Tenant jobs enqueue via `perform_later` from inside a switch (never `perform_now`); cross-tenant fan-out uses `TenantSwitchEachJob.perform_later("MyJobClassName")`.
- Gate features with `Current.org.feature?`. Fiscal years use `Current.fiscal_year` or `Current.org.fiscal_year_for` (enforced by `test/lib/code_conventions_test.rb`).
- Discardable models: `.kept`, `can_destroy?`, `can_discard?`. Exports use `member&.display_id`, never `member.id` (`test/models/member/discardable_test.rb`).
- Vanilla Rails, rich models (no service/query/form objects; Query API lives in `app/models/query`; enforced by `Archspec.rb` via `bin/archspec check`). Model concerns: `app/models/<model>/`; shared: `app/models/concerns/`.
- UI conventions: `DESIGN.md`. Copy: `TRANSLATIONS.md` and the `translations` skill. Never overwrite tenant-customized mail or newsletter content when changing source defaults.
- PDFs: `PDF::Base` (`sghtmltopdf`, views `app/views/pdfs/`, CSS `app/assets/stylesheets/pdf/`, Liberation fonts `lib/assets/fonts/`). `PDF::InvoiceCancellationStamp` appends via incremental update (classic xref only).
- Banking: credentials only on tenant-local `bank_connections` (`Current.org.active_bank_connection` / `Current.org.bank_connection`). H005/BTF only. Runbook: `docs/bank_connections.md`.

## Tests

- `with_tenant` only sets the thread-local name; switching shards requires `with_connected_tenant`.
- Do not merge `membership_*_test.rb` with `test/models/membership/` — they test different classes.
- After `travel_to` across a fiscal year, call `Current.reset`. Keep test dates inside the fixture window; do not stretch fixtures to the current year.
- System tests run `rack_test`; a green run is not Stimulus coverage.

## Hands off & Deploy

- Leave `db/schema.rb`, `db/queue_schema.rb`, applied migrations, tenant SQLite files, credentials, and `config/tenant.yml` hosts alone unless that is the task.
- Production deploys from `main` after CI (`.github/workflows/deploy.yml`), running `bin/hotcell-release` (builds/reboots `activestorage-hotcell` when `hotcell/` inputs change; `--force` to rebuild anyway) before `kamal deploy`. Migrations run in `.kamal/hooks/pre-deploy`.
