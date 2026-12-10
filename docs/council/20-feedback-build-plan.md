# Teacher feedback — build plan (approved 2026-11-23)

Source: `19-teacher-feedback-draft.md` (item numbers 1–11 refer to it). The owner approved building all of it. Common rules: `17-wave2-brief.md` (containers, `dirty:`, templates, no clipping at 1214/910 in bn + en, ARB bn + en with natural Bangla, no Material, tests) and `05-builder-protocol.md` (branch from origin/main → PR → full CI green → hand back once; the Chair merges).

## Decisions (owner's answers + Chair's calls)
- **Private tuition has fixed weekly days** → it uses the same weekly slots as a batch (slots required). Subject is optional.
- **Slip:** running number per year, format `{year}-{0001}` (e.g. `2026-0007`), never reused. Print/PDF in **A4** (default) and **80 mm receipt-printer** size, picked in the print dialog / settings.
- **Several centres:** each centre has **separate totals** (collection, dues, other income) and its own name/phone/address on slips and reminders. With only one centre the app looks exactly as today (no filters shown).
- **Bulk actions on students** (Chair's pick): Enrol in batch/tuition · Mark as left · Share fee reminders (one message per guardian via the existing reminder text) · Copy phone numbers · Export CSV · Clear. No bulk delete.
- **Reopened batch billing:** default = **skip** the closed months (the existing "waive" switch stays, default on); the teacher can turn it off to bill them.

## Wave 1 — no schema change (four builders in parallel, disjoint folders)
**W1-Students (Opus)** — `lib/features/students/**`, `lib/data/repositories/**/enrollments_*`, students ARB, tests.
- Item 6: "Joined this batch on" date (default today, can go back, not before the student's admission… allow any past date ≥ 2015) in every enrol flow (new-student form enrol section, Enrol in another batch, Add students to batch sheet in Students); enrolment ⋮ › "Change join date" (repo method to update `joinDate`; must not change billing start month; validate join ≤ end date and no overlap with another enrolment of the same batch).
- Item 6 (roll call side) is W1-Roll's.
- Item 4: enrolment ⋮ › "Change fee for this student" → amount (blank = use batch fee) + "from which month" (reuse the batch fee-change month chooser pattern), calls existing `setOverride`; enrolment card shows "Special fee ৳750" when set.
- Item 11 (student part): Rejoin asks "Back from" date (default today, can go back to the day after leaving); gap/waive logic uses that date.
- Item 10: multi-select on the Students list/table: Ctrl+click toggle, Shift+click range, Ctrl+A all, Esc clears; hover checkbox on desktop rows; long-press starts selection on phone. Selection bar (sticky, bottom of the list pane): "{n} selected" + the bulk actions above. Single-click without modifiers keeps opening the profile.
**W1-Batches (Sonnet)** — `lib/features/batches/**`, `lib/features/schedule/**`, `lib/data/repositories/**/batches_*`, batch ARB, tests.
- Item 9: "Archive" → "**Finish batch**" / bn "ব্যাচ শেষ করুন" everywhere (menus, dialog title/body/help, list section "Finished batches" / "শেষ হওয়া ব্যাচ", archived screen title, settings entry). Body: "No new dues after {month}. Records stay; you can reopen it." Unarchive → "**Reopen**" / "আবার চালু করুন".
- Item 11: Reopen asks "Classes started again on" (default today; range: day after it was finished → today). Billing restarts from that month; waive switch default on (skip closed months). Also an optional "Finished on" date when finishing (default today).
- Item 4: batch fee may be **0 or left blank** ("No fee yet" tag on the card; dues engine treats it as 0). Keep "from which month" for changes.
**W1-Fees (Opus)** — `lib/features/payments/**`, `lib/features/dues/**`, payments/dues ARB, tests.
- Item 7: month chips are **multi-select toggles** (non-consecutive allowed); amount auto-fills with the sum of the selected months' remaining fees; button "Record ৳3,000 for Jan–Mar" / "for Jan, Mar". Paid months shown greyed with ✓ (not selectable). A "More months…" chip opens a **month grid** popover (12 months, ‹ year ›, status per month: Paid · Due · Partial · Not due yet · Advance). Typing an amount still auto-spreads forward and clears the manual selection; "Split by month" stays as the advanced editor. Controller must support non-consecutive months.
**W1-Shell (Sonnet)** — `lib/features/settings/**` (appearance only), `lib/app/**` except `lib/app/ds/components/**` (root app, theme, shell), `lib/features/attendance/**`, `lib/core/settings/**`, tests.
- Item 8: Appearance › **Text size**: Small · Normal · Large · Extra large (0.9 / 1.0 / 1.15 / 1.3) with a live preview line; stored in settings; applied app-wide (`MediaQuery` text scaler × OS scale, clamped ≤ 1.5); desktop **Ctrl + = / Ctrl + − / Ctrl + 0**. No clipping at 1.3 in bn at 1214/910 (add a test at 1.3).
- Item 5: roll-call header date is a button (calendar icon) opening the date picker anchored under it (range: 2 years back → today, like "Another date"); unsaved changes guard still asks.
- Item 6 (roll call): on a past date, if enrolled students joined after it, a quiet footer line "{n} students joined after this date — Show". Show lists them; marking one asks once "Move {name}'s join date to {date}?" (uses W1-Students' repo method — coordinate via the interface name `updateJoinDate(enrollmentId, DateTime)` in `EnrollmentsRepository`; W1-Students adds it. If it isn't on main yet when you finish, ship the line + Show without the move and say so).

## Wave 2 — data layer (one builder, Opus) after wave 1 merges
Schema v2 migration (drift `onUpgrade`, tested from v1), backup/restore format + import of old backups, repositories, domain:
- `batches.kind` (`batch` | `tuition`, default `batch`); subject nullable for tuitions; unique-name check helper per kind.
- `payments.receiptNo` (per receipt, `{year}-{seq}`), allocator on save, backfill existing receipts in date order; `{receipt_no}` template variable.
- `places` table (id, name, phone, address, sortOrder, archived) seeded from the current centre settings; `batches.placeId` (default = the seeded place); repository + providers; per-place aggregation helpers for collection/dues/other income (`other_income.placeId` nullable = general).

## Wave 3 — features on the new data (parallel, disjoint)
- **W3-Tuition (Opus):** item 1 — New private tuition (form: unique name/ID, optional subject, fee, weekly slots, place, add 1+ students inline); Batches page "Private tuitions" group + tag; Today/week view tag; Add-student "Enrol in: Not yet · Batch · Private tuition" with a searchable picker (DS: `BhorSelect` search when > 6 options).
- **W3-Slip (Sonnet):** item 2 — slip number on receipt card, payment history, shared text; guardian phone on the slip; Print / Save PDF (A4 + 80 mm) via `printing` + `pdf`, rendering the receipt widget to an image for correct Bangla.
- **W3-Places (Opus):** item 3 — Settings › Places (list, add/edit, reorder); batch/tuition form picks a place; when > 1 place: an "All places ▾" filter on Today, Batches, Fees and separate totals per place; slips/reminders use the batch's place.

## Done
CI green per PR; Chair merges; Windows build downloaded; owner re-checks.
