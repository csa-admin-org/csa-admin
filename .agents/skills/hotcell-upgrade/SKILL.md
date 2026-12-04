---
name: hotcell-upgrade
description: >
  Operator runbook for upgrading Hot Cell gems, cell image config, and CI
  conformance pin in CSA Admin. Use only when explicitly invoked. Covers
  client/server lockfiles, manual cell file updates, conformance SHA, and
  automated or manual release of the activestorage-hotcell accessory. Not for Query
  API, locale copy, or a normal app deploy.
when-to-use: Use when the user invokes hotcell-upgrade or asks to upgrade Hot Cell.
argument-hint: "[target hotcell version]"
disable-model-invocation: true
---

# Hot Cell upgrade

## Steps

1. Bump `activestorage-hotcell-client` in `Gemfile` and `activestorage-hotcell-server` / `hotcell-server` in `hotcell/Gemfile` to the same version, then refresh both lockfiles (`bundle update activestorage-hotcell-client` and `cd hotcell && bundle update`, keeping Linux platforms in `hotcell/Gemfile.lock`).
2. Read every upstream `basecamp/hotcell` `CHANGELOG.md` `Upgrading` section between the old and target versions.
3. Apply manual updates to `hotcell/Dockerfile` and `hotcell/config.rb` — the installer never rewrites existing files (check limits, packages, and runtime env vars).
4. Bump the pinned `basecamp/hotcell` `ref:` SHA and `# vX.Y.Z` comment in `.github/workflows/ci.yml` (`hotcell` job).
5. Run `bin/ci` until green (`HotCellTest` enforces version parity, Linux lockfile platforms, CI tag sync, and `OMP_NUM_THREADS` vs `config/deploy.yml` `cpus`).
6. Confirm `kernel.yama.ptrace_scope >= 1` on `isle.thibaud.gg` (Hot Cell refuses to boot at `0`).
7. Merge to `main` so `.github/workflows/deploy.yml` runs `bin/hotcell-release` (or run `bin/hotcell-release [--force]` manually), then inspect `bundle exec kamal hotcell-logs`.
