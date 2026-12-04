# Bank connections operator runbook

Payment-import and EBICS upload configuration lives in tenant-local `bank_connections` (`app/models/bank_connection.rb`). Switch to the tenant first (`Tenant.switch("tenant") { ... }`).

Security & lifecycle guardrails:

- Store secrets only in encrypted `credentials`; never paste real credentials, key material, CAMT/PAIN payloads, or signed EBICS XML into docs, chats, task files, or logs.
- Set `active: true` and `state: "ready"` only after testing credentials and bank operation settings (`BankConnection` enforces one active connection per tenant, `ready` state, HTTPS URLs without userinfo, and H005/BTF-only EBICS).
- Provider runtime metadata belongs in `settings`, `capabilities`, and `status_details`, never `organizations`.

## EBICS 3.0 / H005 / BTF

### Settings presets

- **Swiss camt.054:** `settings: { "protocol" => "H005", "downloads" => { "payments" => { "mode" => "btf", "btf" => Billing::EBICS::Btf::Presets.camt054(service_name: "REP", scope: "CH", version: "04") } } }`
- **German/MULTIVIA camt.053 (no message version):** `Billing::EBICS::Btf::Presets.camt053(service_name: "EOP", scope: "DE")`
- **SEPA direct-debit upload:** `"uploads" => { "sepa_direct_debit" => { "mode" => "btf", "schema" => "pain.008.001.08", "btf" => Billing::EBICS::Btf::Presets.sepa_direct_debit_upload(version: nil) } }`

Payment downloads request version `08` when stored HTD/HAA capabilities advertise `08` for that BTF service; otherwise the configured version is kept (`04` for Swiss `camt.054`, none for German `camt.053`).

Operational constraints:

- CSA Admin uploads a bare `pain.008` document and requires the non-container `BTU / SDD / COR / pain.008` service. Never add `scope: "DE"` or `container: "XML"` (German DK XML-container format is unsupported). Uploads stay disabled until stored HTD capabilities advertise that service.
- A successful H005 `BTU` upload only confirms EBICS transport acceptance — verify final execution/rejections via bank status reporting (`pain.002`) or bank portal.
- `submitting` and `uncertain` SEPA direct-debit submissions are never retried automatically. Reconcile the persisted PAIN message ID and bank order ID with the bank first; only after confirmed non-acceptance unlock an explicit retry (local-only, no bank call):
  ```sh
  TENANT=tenant INVOICE_ID=123 CONFIRM=true BANK_CONFIRMED_NOT_ACCEPTED=true \
    bin/rails ebics:sepa_direct_debit:confirm_not_accepted
  ```
- CAMT imports use stable bank references as payment fingerprints. Ambiguous equal-payment legacy groups emit `payment_processing_legacy_camt_fingerprint_ambiguous` and are skipped — reconcile them manually before reprocessing.

### Health & download checks

See `bin/rails -T billing` and `bin/rails -T ebics` for task flags. Key read-only / test commands:

```sh
bin/rails billing:health                         # optional PROVIDER=ebics or TENANTS=a,b
TENANT=tenant bin/rails ebics:readiness
TENANT=tenant bin/rails ebics:capabilities
TENANT=tenant bin/rails ebics:monitor
TENANT=tenant FROM=2026-07-01 TO=2026-07-03 bin/rails ebics:btf_download
```

`billing:health` is read-only and prints each active bank connection's provider/name, health status, latest import date, runtime version, EBICS subscriber-key strength (`2048`/`4096`), and any key-rotation/error note (successful rotations show `4096`; failed HCS attempts stay visible as `HCS failed; kept 2048` until resolved).

`ebics:btf_download` uses the active connection's configured BTF tuple without falling back to a country preset. Pass `ACK=true` only when you accept that returned payment data may be marked consumed by the bank.

### Onboarding flow (H005)

Default subscriber key size is 4096-bit RSA (`KEY_BITS=2048` only if the bank explicitly requires it).

```sh
TENANT=tenant URL=https://ebics.bank.example/ebics HOST_ID=HOSTID \
  CLIENT_ID=CLIENTID PARTICIPANT_ID=PARTICIPANTID NAME="Bank name" \
  CONFIRM=true bin/rails ebics:onboarding:initialize

TENANT=tenant bin/rails ebics:onboarding:status
TENANT=tenant CONFIRM=true bin/rails ebics:onboarding:submit_ini
TENANT=tenant CONFIRM=true bin/rails ebics:onboarding:submit_hia
TENANT=tenant LOCALE=fr OUTPUT=tmp/tenant-ebics-letter.pdf bin/rails ebics:onboarding:letter
# After sending signed letter and receiving bank activation:
TENANT=tenant CONFIRM=true bin/rails ebics:onboarding:finalize
```

- `INI` and `HIA` are live bank calls with persisted `*_submit_started_at` markers. If a response is lost, **never** delete the row, regenerate keys, or resubmit until the bank confirms subscriber state.
- **HPB bootstrap trust boundary:** the first `HPB` response cannot be EBICS-signature-verified because it delivers the bank's public keys. Trust it only when the HTTPS endpoint, Host ID, identifiers, `HEV` check, and bank-side activation match the bank contract; compare bank-provided public-key fingerprints against the sanitized HPB summary when available.
- Pass `BANK_CONNECTION_ID=...` to `ebics:onboarding:letter` if multiple draft/onboarding rows exist.

### Subscriber key rotation (operator-only)

Do not expose key rotation in the admin UI or run live rotations across multiple tenants at once. Target is 4096-bit RSA via `HCS`; keep 2048-bit exceptions explicit in `status_details["key_rotation"]` when a bank does not advertise or rejects `HCS` while imports remain healthy.

1. **Inventory (read-only):** `bin/rails ebics:key_rotation:readiness` (optional `TENANT=...`). Treat a tenant as rotation-capable only when `state == "candidate"` (`HCS` advertised/confirmed), never just because keys are 2048-bit.
2. **First tenant for a bank — step by step:**
   ```sh
   TENANT=tenant CONFIRM=true bin/rails ebics:key_rotation:prepare
   TENANT=tenant bin/rails ebics:key_rotation:validate
   TENANT=tenant CONFIRM=true bin/rails ebics:key_rotation:submit
   TENANT=tenant CONFIRM=true bin/rails ebics:key_rotation:verify
   TENANT=tenant CONFIRM=true bin/rails ebics:key_rotation:promote
   ```
3. **Proven bank — single-tenant all-in-one:**
   ```sh
   TENANT=tenant CONFIRM=true bin/rails ebics:key_rotation:perform
   # Or batch helpers (plan/prepare accept TENANTS/PROVIDER; batch:perform accepts one TENANT only):
   PROVIDER=RAIFCHEC bin/rails ebics:key_rotation:batch:plan
   PROVIDER=RAIFCHEC CONFIRM=true bin/rails ebics:key_rotation:batch:prepare
   TENANT=tenant CONFIRM=true VERIFY_PAYMENTS=true bin/rails ebics:key_rotation:batch:perform
   ```
4. **Uncertain `submit` recovery:** do **not** retry `submit`. Run `verify` with pending keys; if it succeeds, run `promote`. If it fails, keep active keys and coordinate with the bank; once the bank confirms new keys were rejected and old keys still work, discard pending keys locally:
   ```sh
   TENANT=tenant CONFIRM=true REASON=bank_rejected_hcs bin/rails ebics:key_rotation:discard_pending
   ```
5. **Post-verification cleanup:** once live payment imports confirm the rotated keys, purge the retained `previous_key_rotation` blob locally:
   ```sh
   TENANT=tenant CONFIRM=true REASON=verified_after_rotation bin/rails ebics:key_rotation:purge_previous
   ```

## bunq & Mock

- **bunq:** prefer `TENANT=tenant BUNQ_API_KEY=... bin/rails bunq:setup` (handles installation/device/session registration and account selection).
- **mock:** local/test tenants only (`BankConnection.create!(provider: "mock", name: "Mock bank", active: true, state: "ready", credentials: { "password" => "secret" })`).

## Migration & recovery safety

`bank_connections` holds the only live payment-provider credentials (legacy `organizations` columns were removed irreversibly). Before deploying tenant-wide `bank_connections` migrations:

1. Take and verify a restorable backup of every tenant database.
2. Resolve any active/non-ready or duplicate onboarding rows without guessing lifecycle state.
3. Migrate all tenants and verify each active connection is `ready` with matching H005/BTF payment tuples.

Recovery from a destructive migration is **restore-only**.

## Verify payment imports

Always dry-run first, then pass `CONFIRM=true`:

```sh
bin/rails billing:payments:process TENANT=tenant          # or PROVIDER=ebics / ALL=true
bin/rails billing:payments:process TENANT=tenant CONFIRM=true
```
