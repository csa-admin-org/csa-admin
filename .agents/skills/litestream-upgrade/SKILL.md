---
name: litestream-upgrade
description: >
  Operator runbook for upgrading the host Litestream binary on
  isle.thibaud.gg. Use only when explicitly invoked. Covers checking the
  live version, reading release notes, installing the official linux-arm64
  .deb, verifying replication, a restore drill, rollback, and the Mac
  Homebrew bump. Not for Query API, locale copy, regenerating host config,
  or a normal app deploy.
when-to-use: Use when the user invokes litestream-upgrade or asks to upgrade Litestream on isle.
argument-hint: "[target litestream version]"
disable-model-invocation: true
---

# Litestream upgrade

Host `litestream.service` on `isle.thibaud.gg` (not a Kamal accessory; may also replicate other apps on the host). Config is `/etc/litestream.yml` (`lib/litestream_config.rb`, `bin/rails litestream:config:server`), databases under `/storage/csa-admin`, replicas on Backblaze B2 (`csa-admin-litestream`), systemd drop-in `TimeoutStopSec=180`.

Never print access keys or secret fields. Never name tenants in chat — report counts only. SSH uses Secretive / Touch ID.

Do **not** run `litestream:config:server` for a binary bump (it rewrites host YAML and restarts the service).

## 1. Check version and release notes

```bash
ssh isle.thibaud.gg 'litestream version; dpkg -l litestream; systemctl is-active litestream; systemctl show litestream -p TimeoutStopUSec --value'
```

Read release notes at https://github.com/benbjohnson/litestream/releases from live version to target. Stop and report if config format, replica/LTX layout, or `sync-interval` semantics changed. Same-series LTX patches continue existing replicas — do not wipe the bucket or reshape `$BACKUP_PATH/litestream`.

## 2. Install

`isle` is `aarch64`: download `litestream-<version>-linux-arm64.deb` and `checksums.txt`, verify with `sha256sum -c` (never reuse an old checksum). Keep the currently installed `.deb` on the host for rollback and record `sha256sum /etc/litestream.yml` without printing the file.

```bash
sudo dpkg --force-confold -i /tmp/litestream-<version>-linux-arm64.deb
```

`--force-confold` preserves `/etc/litestream.yml`. Do not enable packaged systemd hardening during a routine bump without verifying `/storage/csa-admin` read access and replica egress.

## 3. Verify & restore drill

Confirm: `litestream version` matches target, `systemctl is-active litestream` is active, `TimeoutStopUSec` is `180s`, `/etc/litestream.yml` sha256 is unchanged, `litestream databases` matches expected DB count, and `journalctl -u litestream -n 100 --no-pager` shows healthy replication/compaction.

Restore one DB to a temp path (never over a live file):

```bash
litestream restore -o /tmp/restore-check.sqlite3 <db>
sqlite3 /tmp/restore-check.sqlite3 'PRAGMA integrity_check;'
rm -f /tmp/restore-check.sqlite3
```

(Or locally after rclone sync: `TENANT=<one> bin/rails litestream:restore`, then `PRAGMA integrity_check;` on `storage/development_<tenant>.sqlite3` — never name the tenant in chat.)

## 4. Rollback & Mac parity

Rollback: reinstall the saved previous `.deb` with `sudo dpkg --force-confold -i` (leave config untouched).

Bump Mac local binary so restore tooling matches the host (`brew update && brew upgrade benbjohnson/litestream/litestream`), confirming `/opt/homebrew/bin/litestream` is not shadowed by a stale `~/bin/litestream`.
