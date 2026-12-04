---
name: updates
description: >
  Write CSA Admin user-facing update announcements/changelog entries, matching the
  existing app/views/updates format and TRANSLATIONS.md conventions. Draft English
  and French first by default, then add German, Italian, and Dutch only once the
  wording is finalized or explicitly requested.
when-to-use: Use when the user wants a user-facing update note, changelog entry, or announcement after a CSA Admin feature or change is complete.
argument-hint: "[feature or change description]"
disable-model-invocation: true
---

# Updates / Changelog Writer

Draft CSA Admin update announcements in `app/views/updates/` for admins and organization managers. Always inspect recent partials there first to match tone, length, and link style, and follow `TRANSLATIONS.md` for languages, tone, and wording.

## Workflow

1. Understand the change from conversation, diff, commit, and relevant files; focus on what users can now do, what changed in their workflow, and whether existing data/config is preserved.
2. Follow the two-phase process unless asked for all locales immediately: draft **English and French** first in Markdown blocks grouped by language; add **German, Italian, and Dutch** only after wording is approved.
3. When asked to create files, confirm date/slug and check for collisions before writing `app/views/updates/_YYYYMMDD_short_slug.<locale>.md.erb` (naming, single `#` heading, and straight quotes are enforced by `LocaleStructureTest` / `bin/locales check`).
4. Light-validate with `git --no-pager diff --check -- app/views/updates/_YYYYMMDD_slug.*.md.erb`. Full CI is unnecessary for text-only updates unless asked. Do not commit unless explicitly asked.

## Structure, tone, and links

- Start with one `#` heading, a brief why (when useful), practical bullets for what changed, optional `##` sections for scanability, and a short support line for large/risky changes.
- Write for non-technical admins: omit commit SHAs, migrations, backfills, internal class names, and test details. Avoid delivery jargon (`iframe`, API, job, migration) unless needed for user action (keep in parentheses or move to the handbook); briefly explain uncommon technical terms on first mention (e.g. geocoding).
- Keep it warm, direct, and human — no marketing fluff or over-explaining. Keep feature names consistent with `config/locales/features.yml` and translate meaning rather than word-for-word structure.
- For German/Dutch updates, prefer `TRANSLATIONS.md` impersonal admin tone while matching nearby update announcements if they use a slightly more direct announcement style.
- Use relative links (`/settings`, `/support`, `/handbook/...`) on the first meaningful mention of a page or feature without over-linking repeats.
