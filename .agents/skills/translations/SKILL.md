---
name: translations
description: Use when editing CSA Admin translations, locale YAML files, Liquid mail/newsletter templates, update announcements, or any user-facing copy. Covers the app-specific side-by-side i18n format, supported languages, two-phase translation workflow, and voice/tone rules from TRANSLATIONS.md.
---

# CSA Admin Translations

Read `TRANSLATIONS.md` (the canonical reference for languages, tone, wording, and Liquid templates) before editing `config/locales/**/*.yml`, user-facing UI/handbook copy, Liquid templates, or update announcements.

## Two-Phase Workflow

1. **Active development:** add `_en`, plus `_fr` when wording is significant enough to matter. Do not eagerly translate unstable copy into all five languages unless asked.
2. **Once wording is finalized:** add `_de`, `_it`, and `_nl` for YAML files. For Liquid templates (DB-backed, exported as `<name>.<locale>.liquid`), add extra languages only when requested.

Run `bin/locales check` after editing locales (enforces `_:` side-by-side structure, completeness, interpolation/Liquid tokens, straight quotes, Swiss German `ss`, US English spelling, French attached punctuation, and `épicerie`). Follow `TRANSLATIONS.md` for Admin UI vs member/handbook tone (`DE` impersonal vs `Du`, `NL` impersonal vs `je`, `FR` `vous`, `IT` `voi` vs `tu`).
