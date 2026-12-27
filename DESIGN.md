# Design Conventions

UI and visual conventions for the admin and members portals. Read this when working on ActiveAdmin pages, members views, or CSS.

## CSS

Native no-build CSS served by Propshaft (`admin.css` / `member.css` importing `shared/`, `admin/`, `members/`).

- **New widget:** add a sheet next to its siblings, `@import` it from the portal entry, and name the thing (`.panel-action-row`). Do not attach long utility strings to a one-off `div`.
- **Tokens:** colors and space live in `shared/tokens.css`. Numbered greys/greens stay put; semantic names flip on `html.dark` / `.dark`. Do not invent tokens for 1–2× pairs, hover-only greens, status inversions, or CodeJar hex.
- **Dark mode:** stored preference is `system|light|dark` on `html[data-theme]`; paint via `html.dark` / `.dark` (enforced by Stylelint; `mailer.css` is the only exception).
- **Classes:** name the thing, not the paint (`.btn`, `.status-tag`, `.panel`). Prefix portal chrome (`member-app`, `member-nav`, `admin-*`) and Stimulus state maps (`member-menu-open`); page widgets stay unprefixed (`shop-cart`, `billing-card`).
- **Utilities:** tiny helpers live in `shared/utilities.css` (`is-*`, `cluster`/`stack`, `icon-*`, type helpers). Do not grow a spacing scale in HTML. Tooltip/menu visibility is nested (`.tooltip.is-visible`).
- **ActiveAdmin gem markup:** style with descendant selectors; do not fork gem templates to rename classes.
- **Spacing & media queries:** members page gutter uses `--inline-space` (`1rem` mobile, `1ch` from `48rem`) with matching bleeds. Admin page gutter is `--admin-inline` on `body.admin` (`0.625rem`, `1.25rem` from `64rem`): header, grid, page warnings, and the stuck form-action bleed. Formtastic and tables stay `rem` (do not find-replace `rem`). Repeat width breakpoint `rem` values in `@media` (`40rem` / `48rem` / `64rem` / `70rem`); `@custom-media` waits for a newer Safari floor (currently 16.6). Viewport-height gates are separate: the sticky depot map in `members/maps.css` sticks at `height >= 51.25rem` (with `width >= 48rem`) and grows at `height >= 60rem` (with `width >= 64rem`). Those heights stay off the width list; `51.25rem` is the room the registration column needs for a sticky map, not a step on `40/48/64/70`.

## Icons

- **Source:** [Lucide](https://lucide.dev) SVGs in `app/assets/images/icons/{name}.svg` (24×24, `stroke-width="1.5"`, no `class` — enforced by `DesignConventionsTest`, which exempts `logo.svg`). Non-Lucide exceptions: `logo.svg` (brand mark), `banknotes` (Heroicon, plural bills), and `redo-off` (hand-made, basket shift declined).
- **Usage:** render via `icon("name")`, `panel "Title", icon: "name"`, or `f.inputs "Title", icon: "name"` (place `icon:` before extra options; titled fieldsets only). Size and mute icons in CSS (`.icon-5` / `.panel-title-icon` / `.fieldset-title-icon`).
- **Consistency:** one icon per concept across nav, panels, and fieldsets. The panel icon for a concept **must** match the nav icon when one exists.

### Icon Mapping

#### Resource / Model Icons

| Concept                       | Icon Name          | Nav | Notes                                                                                          |
| ----------------------------- | ------------------ | :-: | ---------------------------------------------------------------------------------------------- |
| Member                        | `users`            |  ✓  | Plural for collections                                                                         |
| Producer                      | `user-round-group` |     | Shared shop and basket content source                                                          |
| Membership                    | `calendar-range`   |  ✓  |                                                                                                |
| Delivery                      | `calendar`         |     |                                                                                                |
| Delivery Cycle                | `calendar-cog`     |     | `delivery.rb` action link and memberships chart; `Support::AppLink` maps it to `calendar-days` |
| Basket                        | `shopping-bag`     |  ✓  | Paniers nav (basket_content.rb)                                                                |
| Shop / Shop Orders            | `shopping-basket`  |  ✓  | Shop nav (active_admin.rb)                                                                     |
| Activity                      | `handshake`        |  ✓  | Nav uses same icon                                                                             |
| Invoice / Billing             | `banknotes`        |  ✓  | ⚠️ Custom Heroicon (no Lucide plural)                                                          |
| Payment                       | `banknotes`        |  ✓  | Same as above                                                                                  |
| Absence                       | `tent`             |     |                                                                                                |
| Temporary address             | `clock-fading`     |     | Overlay row; CTA uses `map-pin-house`                                                          |
| Email / Mails                 | `mails`            |  ✓  | Plural; nav uses `mail`, newsletter form `MailDelivery` fieldset uses `send-horizontal`        |
| Newsletter                    | `megaphone`        |     |                                                                                                |
| Mail Template                 | `mail`             |     |                                                                                                |
| Announcement                  | `megaphone`        |     | Same as newsletter                                                                             |
| Bidding Round                 | `scale`            |     | Also basket content distribution and content price gap chart                                   |
| Shares                        | `receipt-text`     |     | Settings, member panel, and form inputs                                                        |
| Basket Content                | `sprout`           |     | Settings uses `shopping-bag` (matches nav)                                                     |
| Price reduction               | `ticket-percent`   |     | Not the shop tag icon                                                                          |
| Promotion                     | `ticket-percent`   |     | Amount panel/fieldset; registration URL panel uses `link`                                      |
| Member / Price Reduction Card | `id-card`          |     | Cards action/panel/inputs; member account name row                                             |
| Permission / Rights           | `key`              |     | Permissions link and rights/superadmin fieldsets                                               |
| Bank Connection / VAT         | `landmark`         |     | Settings sections; EBICS setup CTAs use `cable`                                                |
| Dashboard (nav)               | `house`            |  ✓  | `dashboard.rb` nav and `Support::AppLink`                                                      |
| Other (nav)                   | `ellipsis`         |  ✓  | `active_admin.rb` overflow menu                                                                |

#### Non-Model / Generic Panel Icons

| Concept                               | Icon Name                | Notes                                                                                                                                                                                                           |
| ------------------------------------- | ------------------------ | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Details                               | `notebook-text`          | ID, dates, validation info                                                                                                                                                                                      |
| Contact                               | `contact-round`          | Name, email, phone, address                                                                                                                                                                                     |
| Org communication                     | `messages-square`        | Org email, phone, social                                                                                                                                                                                        |
| Billing (panel)                       | `banknotes`              | ⚠️ Custom Heroicon; shop settings uses `receipt-text`                                                                                                                                                           |
| Billing action / Local currency       | `banknote`               | Lucide singular; recurring/future billing buttons and local currency settings                                                                                                                                   |
| Amount / Pricing                      | `receipt-text`           | Monetary breakdown, invoice settings/items/amount, membership amount, shop billing, price reduction invoice panels, monetary analytics charts                                                                   |
| Annual fee / Billing cycle            | `calendar-sync`          | Annual fee settings/fieldset and billing year division chart                                                                                                                                                    |
| Extra / Cap                           | `coins`                  | Basket price extra (settings, chart) and price reduction cap                                                                                                                                                    |
| Calendar / Pace charts                | `calendar-days`          | Calendar panels, delivery cycle deliveries panel, iCal links, activity period, pace charts; also `Support::AppLink` for `DeliveryCycle`                                                                         |
| Early exits                           | `calendar-x`             | Memberships analytics early exits chart                                                                                                                                                                         |
| Opening / Schedule                    | `calendar-clock`         | Special delivery opening, absence included settings, scheduled newsletters                                                                                                                                      |
| Notes (member)                        | `notepad-text`           | Member notes (admin and account view), special delivery description, newsletter templates, activity presets (`Support::AppLink` maps `Newsletter::Template` to `megaphone` and `ActivityPreset` to `handshake`) |
| Structured content / Logic            | `notebook-pen`           | Newsletter content fieldset and activity participations demanded Liquid logic fieldset                                                                                                                          |
| Sections / Variants                   | `list-tree`              | Newsletter template sections and shop product variants fieldsets                                                                                                                                                |
| Newsletter feed / Publication         | `rss`                    | Newsletter publication panel and index indicator                                                                                                                                                                |
| Send / MailDelivery form              | `send-horizontal`        | Newsletter `MailDelivery` fieldset and send/submit actions                                                                                                                                                      |
| Member information                    | `newspaper`              | Member information settings section and member footer link                                                                                                                                                      |
| New member fee / Complements          | `circle-plus`            | New member fee settings section, memberships complements chart, and member CTA                                                                                                                                  |
| Feature activation                    | `toggle-left`            | Organization settings feature activation fieldset                                                                                                                                                               |
| Documents / Fulfillment               | `clipboard-check`        | Documents to validate settings fieldset, onboarding checklist, and activity fulfillment rate chart                                                                                                              |
| Basket shift                          | `redo`                   | Absence basket shifts settings fieldset and member basket shift UI (`redo-off` when declined)                                                                                                                   |
| Registration URL / Link               | `link`                   | Promotion registration URL panel                                                                                                                                                                                |
| Comments / Notes (activity & absence) | `message-square-text`    | ActiveAdmin comments, absence and activity-participation notes & tooltips, support ticket messages, registration content                                                                                        |
| Waiting / Pending                     | `clock`                  | Waiting membership                                                                                                                                                                                              |
| Config / Settings                     | `sliders-horizontal`     | Configuration options                                                                                                                                                                                           |
| Renewal                               | `refresh-cw`             | Membership renewal                                                                                                                                                                                              |
| Sheets / PDF                          | `file-spreadsheet`       | PDF sheet documents                                                                                                                                                                                             |
| Attachments                           | `paperclip`              | File attachments                                                                                                                                                                                                |
| Notifications                         | `mail-check`             | Email notifications                                                                                                                                                                                             |
| Registration / Form                   | `form`                   | Member registration form                                                                                                                                                                                        |
| Recipients                            | `users`                  | Mail recipients list                                                                                                                                                                                            |
| Preview / Visibility                  | `eye`                    | Content/PDF preview, depot/delivery cycle visibility, and shop product availability                                                                                                                             |
| Carpooling                            | `car`                    | Carpooling info                                                                                                                                                                                                 |
| State / Status                        | `circle-check-big`       | State/validation info                                                                                                                                                                                           |
| Address / Location                    | `map`                    | Physical address                                                                                                                                                                                                |
| Overdue Notices                       | `mail-warning`           | Overdue/reminder notices                                                                                                                                                                                        |
| Periods                               | `calendar-range`         | Delivery cycle periods                                                                                                                                                                                          |
| Information                           | `info`                   | Info/help text                                                                                                                                                                                                  |
| Missing Deliveries                    | `triangle-alert`         | Warning/missing data                                                                                                                                                                                            |
| Support                               | `life-buoy`              | Help / support                                                                                                                                                                                                  |
| Updates                               | `gift`                   | What's new                                                                                                                                                                                                      |
| Handbook                              | `book-open`              | Handbook links, nav, search, and EBICS setup instructions                                                                                                                                                       |
| Account / Member space                | `circle-user-round`      | Admin user menu, members header menu, member space panel                                                                                                                                                        |
| Connection / Setup                    | `cable`                  | EBICS bank connection setup button/submit                                                                                                                                                                       |
| Analytics                             | `chart-no-axes-combined` | Historical year-over-year                                                                                                                                                                                       |

### Adding New Icons

1. Find the icon on [Lucide](https://lucide.dev)
2. Download the SVG and save to `app/assets/images/icons/{name}.svg`
3. Set `stroke-width="1.5"` and remove the `class` attribute
4. Use via `icon("name")`, `panel "Title", icon: "name"`, or `f.inputs "Title", icon: "name"`
