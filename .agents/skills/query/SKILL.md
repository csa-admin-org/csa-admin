---
name: query
description: >
  Live read-only Query API via `bin/query` (prod or query.csa-admin.test).
  Tenant SQL/schema/blobs, fleet orgs/banks, and support-ticket search.
  Minimize PII in SELECT and in chat unless explicitly needed. Not for
  writes, Organization#api_token, Kamal, or Litestream dumps.
---

# Query

Read-only access to live tenant data through `bin/query` (never writes, Kamal, tenant `/api/v1`, `rails query`, or restored Litestream dumps for live tickets).

Run `bin/query -h` for the live command syntax, host (`CSA_ADMIN_API_URL`, default `https://query.csa-admin.org`, local override `https://query.csa-admin.test`), and token status (`CSA_ADMIN_API_TOKEN`). Discover routes via `bin/query /`. Never print `CSA_ADMIN_API_TOKEN` or put `Organization#api_token` in it.

## PII guardrails

- Default: skip personal and sensitive fields — prefer ids, states, amounts, dates, counts, and feature flags.
- Treat columns matching `config/initializers/filter_parameter_logging.rb` (`email`, `phone`, `street`, `city`, `zip`, `name`, `iban`, `body`, `note`, `token`, `passw`, `credentials`, …) as sensitive. Do not `SELECT` or paste them into chat unless explicitly asked or required to unblock the task.
- Narrow column lists (`bin/query` blocks `SELECT *` on PII tables unless `--allow-pii` is passed). Do not re-fetch sensitive fields already omitted by fleet envelopes.
- Encrypted columns return ciphertext — do not attempt decryption. Blobs (`/:tenant/blobs/:id`) can contain PII — fetch only when needed and never dump them into chat.

## Workflow

1. Target with fleet endpoints (`/organizations`, `/bank_connections`, `/tickets/search`) before touching one-tenant SQL; do not loop `/:tenant/sql` across tenants.
2. On `/tickets/search`, use `snippet` to drop false `LIKE` hits (subjects `Test` / `test 2` are noise) before loading one thread.
3. Prefer record ids from ticket context (`/memberships/12`, `/invoices/310`, `/members/42`) when querying `/:tenant/sql`.
