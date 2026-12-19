---
name: data-import
description: >
  Write, test, and run one-off tenant data import scripts in CSA Admin
  (inactive contacts, members, memberships, complements). Covers live
  discovery via the query skill, multi-tenant and Kamal runner safety,
  dry-run/idempotent script structure, data hygiene, and local-to-production
  verification. Not for read-only live queries (query skill) or app migrations.
---

# Data Import

Operational guide for writing and running one-off Ruby import scripts against a CSA Admin tenant. Never commit scripts containing member PII to the repository, and never print member PII (names, emails, phones, addresses) to stdout or chat.

## 1. Pre-import discovery

Inspect the target tenant's reference data before writing any mapping logic. Prefer the `query` skill (`bin/query`, `https://query.csa-admin.org`) or a local SQLite copy (`storage/development_<tenant>.sqlite3`), following `query` PII guardrails:

- **Basket sizes:** `SELECT id, names, price FROM basket_sizes ORDER BY id;`
- **Depots:** `SELECT id, names, city, price FROM depots WHERE discarded_at IS NULL ORDER BY id;`
- **Delivery cycles & depot links:** `SELECT id, names, wdays FROM delivery_cycles WHERE discarded_at IS NULL ORDER BY id;` and `SELECT dc.id, dc.names, group_concat(dcd.depot_id, ',') AS depot_ids FROM delivery_cycles dc LEFT JOIN delivery_cycles_depots dcd ON dcd.delivery_cycle_id = dc.id WHERE dc.discarded_at IS NULL GROUP BY dc.id ORDER BY dc.id;`
- **Basket complements:** `SELECT id, names, price FROM basket_complements WHERE discarded_at IS NULL ORDER BY id;`
- **Organization settings:** `SELECT fiscal_year_start_month, annual_fee, trial_baskets_count, country_code, currency_code, languages, billing_year_divisions, features FROM organizations;`
- **Delivery date range:** `SELECT min(date), max(date) FROM deliveries;` (confirms which fiscal year has deliveries).
- **Existing members:** `SELECT state, count(*) FROM members WHERE discarded_at IS NULL GROUP BY state;` (and `memberships` count for the target year).

## 2. Multi-tenant & Kamal runner safety

- **Switch before checking anything:** call `Tenant.switch("<tenant>")` before inspecting the database file or touching models. In production, `kamal app exec -r job` boots on `storage/production_queue.sqlite3`; `ENV["TENANT"]` only filters shards in development (`config/database.yml`).
- **Verify the shard after switching:** assert both `Tenant.current.to_s == "<tenant>"` and `File.basename(ActiveRecord::Base.connection_db_config.database.to_s).end_with?("_<tenant>.sqlite3")`.
- **Return cleanly on refusals:** in `bin/rails runner`, print the reason with `warn` and `return` from a method/lambda instead of calling `abort` or `exit 1`. `abort` raises `SystemExit` and opens an AppSignal incident.
- **Pipe self-contained scripts over stdin:** avoid hosting sensitive CSVs on Dropbox or external URLs. Parse `.csv`/`.xlsx`/`.ods` locally into clean embedded data (e.g. a JSON heredoc) and pipe the script to Kamal (`env` is required for env vars because `docker-entrypoint` runs `exec "$@"` without a shell):

```bash
# Dry-run
BUNDLE_GEMFILE=.kamal/Gemfile bundle exec kamal app exec -i -r job --reuse \
  'bin/rails runner -' < <script>.rb

# Apply
BUNDLE_GEMFILE=.kamal/Gemfile bundle exec kamal app exec -i -r job --reuse \
  'env APPLY=1 bin/rails runner -' < <script>.rb
```

## 3. Standard script contract

- **Dry-run by default:** require `APPLY=1` to persist writes. In dry-run, validate built records (`member.valid?`) or run inside a transaction that raises `ActiveRecord::Rollback`.
- **Transactional writes:** wrap `APPLY=1` writes in `Member.transaction` (or `ActiveRecord::Base.transaction`).
- **Idempotent deduplication:** match against `Member.kept` by normalized email (`Member.kept.find_by_email(email)`), falling back to normalized name (`downcase.squish`) when the input row or existing record has no email (e.g. after moving an invalid email to `note`). Never silently overwrite existing members. If two distinct people share an email, handle it explicitly (e.g. `billing_email` or flagged skip) instead of hitting `email_must_be_unique`.
- **Suppress outbound mail:** stub `MailTemplate.deliver` in memory around the run (restored in `ensure`), and check `MailDelivery.count` before and after (including post-commit when creating memberships).
- **Structured, PII-free summary:** print row numbers, record IDs, and aggregate counts only — existing/skipped (with reason for every `next`), created (or to-create), invalid (with validation errors), warnings grouped by type, `MailDelivery` delta, and before/after `Member` and `Membership` counts.

```ruby
# frozen_string_literal: true

module TenantImport
  TENANT = "<tenant>"

  module_function

  def run
    Tenant.switch(TENANT) do
      db = File.basename(ActiveRecord::Base.connection_db_config.database.to_s)
      unless Tenant.current.to_s == TENANT && db.end_with?("_#{TENANT}.sqlite3")
        warn "Refusing: tenant=#{Tenant.current.inspect} db=#{db}"
        return
      end

      apply = ENV["APPLY"] == "1"
      mails_before = MailDelivery.count
      orig_deliver = MailTemplate.method(:deliver)
      MailTemplate.define_singleton_method(:deliver) { |*_a, **_k| nil }

      begin
        work = lambda do
          # Build, deduplicate, validate (dry-run) or save! (apply), collect stats/warnings.
        end
        apply ? Member.transaction { work.call } : work.call
      ensure
        MailTemplate.define_singleton_method(:deliver, orig_deliver)
      end

      mails_delta = MailDelivery.count - mails_before
      puts "mode=#{apply ? 'apply' : 'dry-run'} members=#{Member.kept.count} memberships=#{Membership.count} mails_delta=#{mails_delta}"
    end
  end
end

TenantImport.run
```

## 4. Data hygiene & import types

### Inactive-only contact imports

- Set `state: Member::INACTIVE_STATE`, create no `Membership`, and leave `annual_fee` unset.
- **Annual-fee gotcha:** `Member` runs `after_initialize :set_default_annual_fee` and `before_save :handle_annual_fee_change`, which promotes `inactive` to `support` when `annual_fee` is non-nil. On tenants with the `annual_fee` feature enabled, clear `member.annual_fee = nil` after `Member.new`.
- Inactive members do not require `street`, `zip`, `city`, or `country_code` (`unless: :inactive?`), so blank addresses can stay blank with a warning instead of placeholders.

### Full member + membership imports

- Create members with `state: Member::INACTIVE_STATE` (creating a `Membership` activates them via `after_commit`).
- Set `started_on` / `ended_on` to the fiscal year boundaries matching the deliveries (`fiscal_year_start_month`).
- Map `billing_year_division` to an allowed value from `Current.org.billing_year_divisions` (default `1`).
- Set `trial_baskets_count` explicitly (`0` for non-trial or complement-only members; remaining trial count when migrating mid-trial).
- Keep `depot_id` and `delivery_cycle_id` mappings in sync: every depot must belong to its assigned cycle in `delivery_cycles_depots`. Never silently skip or guess an unmapped depot — flag it before running.
- Pass complements via `memberships_basket_complements_attributes`. If preserving external member IDs, import rows with IDs before rows without IDs.

### Input parsing & field normalization

- **CSV / spreadsheets:** strip UTF-8 BOM (`encoding: "bom|utf-8"` or `.gsub("\xEF\xBB\xBF", "")`) and strip embedded `\r` / `\n` from multiline quoted cells before parsing emails, phones, or addresses. Parse `.ods` / `.xlsx` locally (e.g. `unzip` + XML or Roo) and skip empty, summary, and `#N/A` rows.
- **Email validation & fallback:** `HasEmails` runs `Truemail.valid?` (syntax + DNS/MX). If saving/validating fails solely with `:emails` `:invalid`, clear `member.emails = ""`, keep the original address (`user@example.com`) in `member.note`, record a warning, and re-validate/save so the contact is not lost. For large imports, cache `Truemail.valid?` results per domain (after regex check) with retries to avoid transient DNS timeouts.
- **Phones:** `HasPhones` normalizes via `PhonyRails.normalize_number` using `country_code` (or `Current.org.country_code`). Set `country_code` explicitly, strip `\r\n`, and warn on unusual normalized prefixes or lengths.
- **Addresses:** normalize non-breaking spaces (`\u00a0`), split combined `street, zip city` fields carefully, and use `"????"` only for required address fields on non-inactive members.
- **Provenance notes:** record source file/year, row number, relevant legacy fields (e.g. old depot, status, notes), and any rejected email in `member.note`.

## 5. Verification workflow

1. **Local round-trip on a backup copy of the tenant's dev DB:**
   ```bash
   cp storage/development_<tenant>.sqlite3 /tmp/backup_<tenant>.sqlite3
   TENANT=<tenant> bin/rails runner <script>.rb            # dry-run: inspect summary, 0 changes
   APPLY=1 TENANT=<tenant> bin/rails runner <script>.rb    # first apply: verify counts & mails_delta=0
   APPLY=1 TENANT=<tenant> bin/rails runner <script>.rb    # second apply: must create 0 (idempotent)
   mv /tmp/backup_<tenant>.sqlite3 storage/development_<tenant>.sqlite3
   ```
2. **Production dry-run first:** pipe `<script>.rb` via Kamal without `APPLY=1` and inspect the summary, warnings, and expected counts.
3. **Production apply:** re-run with `env APPLY=1`.
4. **Post-apply live check:** confirm member counts by state, membership counts, and zero unexpected `MailDelivery` or `Invoice` rows via the `query` skill (`bin/query /<tenant>/sql ...`).
