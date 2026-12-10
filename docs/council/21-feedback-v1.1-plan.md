# Teacher feedback on v1.1 (b312) — fix plan (draft, 2026-12-10)

Source: Google Doc "Hajira Khata 1.1_User Experience Review_" (14 issues). The teacher wrote "UI is much smoother than before". Resolved markers: issues **1** (Guardian's phone field) and **4** (Archive option) are struck through in the doc, so they're treated as resolved and not planned. The doc has no comments. Everything below is mapped to current main (after PRs #75–#82) by reading the code.

Size: S ≤ 1 day · M 2–4 days · L a week+. "Schema" = needs the next database version (v3).

## Open issues — status and fix

### 2. Class didn't happen / extra and make-up class — M, schema
**Teacher:** on a day without schedule the roll call shows the text "No class is scheduled at this time — it will be saved as an extra class". Wants buttons instead: **Extra class · Backup (make-up) class**. On scheduled days wants: **Cancelled by students · Cancelled by teacher · Cancelled for (reason)**.
**Now:** the banner is plain text; saving silently creates an extra class. Cancelling exists only from the Today class popover (one tap, no reason). Cancellations have an unused `note`; there's no "who cancelled" and no make-up link.
**Fix:**
- Unscheduled day: replace the banner with a choice card — **Extra class** / **Make-up class** (make-up shows the batch's recent cancelled classes to pick which one it replaces; optional).
- Scheduled day: a **"Class didn't happen ▾"** button in roll call (and in the Today class popover): Cancelled by students · Cancelled by me · Other reason… (text). Shows on the week view, the batch's Attendance tab ("Cancelled — by students") and a monthly count.
- Data: `schedule_exceptions.reason` (`students|teacher|holiday|other`) + `reason_text` + `makeup_for` (the cancelled occurrence).

### 3. Save closes the roll call; want several days in one go — S
**Now:** Save always leaves the screen. Date arrows/picker and drafts already exist.
**Fix:** Save keeps you on the page ("Saved ✓"). Next to it: **"Next class ›"** jumps to the batch's next scheduled day (or next day), plus "Previous unmarked class" hint. A separate **Done** closes. Keyboard: Ctrl+S save, Alt+→ next.

### 5. Holidays per batch / tuition / group — M, schema
**Now:** a holiday is just "cancel every class of every batch in this range"; it's not stored, so a batch made later isn't covered, and "undo" also un-cancels classes cancelled for other reasons.
**Fix:**
- Store holidays (`holidays` table: range, reason, scope). Scope chooser: **Everything · All batches · All private tuitions · Pick batches/tuitions** (multi-select, grouped by centre when there are several).
- Holiday list in Settings › Holidays with edit/delete (deleting restores only that holiday's classes). Batch ⋮ › "Holiday for this batch".
- Cancellations made by a holiday carry `reason=holiday` + the holiday id, so undo is exact.

### 6. Delete several wrong student entries — S
**Now:** only one at a time from the profile; the selection bar has no delete (on purpose).
**Fix:** add **Delete** to the selection bar (red, last, behind a divider). Confirm shows the total impact ("3 students · 5 payments · 40 attendance marks will be removed"), then an **Undo** toast (it's a soft delete, so restore is possible). If any selected student has payments, the confirm says so clearly.

### 7. "Add many at once" from Add student — S
**Now:** bulk add opens only from Batch ⋮ and needs a batch.
**Fix:** an **"Add many at once"** link in the Add student panel (Today › New…, Students › New student). The bulk panel gets the same "Enrol in: Not yet · Batch · Private tuition" choice (the service already supports no batch).

### 8. Select all button — S
**Now:** Ctrl+A works but there's no button.
**Fix:** **"Select all ({n})"** in the selection bar (selects the current filtered list), shown until everything is selected.

### 9. Keep data when installing a new version — S–M
**Now:** the data lives in `%APPDATA%\com.imrudra\Hajira Khata\attendance_alamin.sqlite`. The installer does **not** delete it on uninstall, and installing a new version over the old one keeps it. So the loss the teacher saw needs checking (likely the earlier copy was the portable zip/an older test build with a different data folder, or the data was in a different Windows user).
**Fix:**
- **Automatic backup** to `Documents\Hajira Khata\Backups` (daily on first open + after big changes; keep the last 10).
- **First-run rescue:** if the app starts empty and backups exist there, offer "Restore your data from {date}".
- Uninstaller asks "Keep your data?" (default: keep). Installer note: "Just install the new version over the old one — no need to uninstall."
- Tell the teacher now: don't uninstall; run the new setup.

### 10. Rejoin: choose coaching and batch — S
**Now:** rejoin silently reopens every batch they left on that date (even finished ones); no choice.
**Fix:** rejoin panel lists the batches/tuitions they left, with checkboxes (finished batches disabled with a note), plus **"Join a different batch instead"** → centre (only if > 1) → batch/tuition picker. Keeps the "Back from" date and waive choice.

### 11 + 14. Student's institution (school/college), also on the slip — S–M, schema
**Now:** no such field.
**Fix:** `students.institution` (optional) in the student form (main section, with suggestions from names already typed), profile, a Students list column/filter, CSV export, the **payment slip** and template variables `{institution}` and `{guardian_phone}` (guardian phone is already on the slip card since #80; add it to the shared text too).

### 12. "Admission class" — my own classes, no attendance, no fixed days — M, schema-light
**Now:** every class belongs to a batch with students; nothing like a class log.
**Fix (proposal):** a new kind next to Batch and Private tuition: **Class log** (e.g. "Admission classes" at a centre). No students, no weekly days, no fee. You add a class with date, time, centre and an optional topic/note; it shows on Today/week view, and the log page shows the month's list and **count per centre** (optionally hours and a per-class rate → monthly earning).
**Needs the teacher's answer** (see questions).

### 13. Export a batch's / centre's monthly attendance to a file — S–M
**Now:** one CSV for all batches of a month, one row per student per class.
**Fix:** **Export attendance** from Batch ⋮ and Batches › Attendance tab, and in Settings › Backup & export with filters (month, centre, batch). Formats: **Excel (.xlsx)** — students down, class dates across, P/A/L/E, totals and % per student, one sheet per batch — and **CSV** in the same layout (Bangla-safe). Package: `excel` (pure Dart).

## Order (proposed)
1. **Wave A — no database change (parallel):** 3 · 6 + 8 · 7 · 10 · 13 · 9 (auto-backup, rescue, installer).
2. **Wave B — database v3 (one builder):** cancel reason + make-up link, stored holidays with scope, student institution, class-log kind; migration from v2 with a safety copy; old backups still restore.
3. **Wave C — features on v3 (parallel):** 2 · 5 · 11+14 · 12.
Then: Windows build, owner checks, send to the teacher.

## Teacher's answers (2026-12-10) → decisions
1. **Admission classes:** some are paid **per class**, some **monthly**. Count **classes**, not hours. Some have fixed weekdays, some don't. → A new batch kind **Admission batch**: no students, no attendance; weekly days optional; pay type *per class* (rate) or *monthly* (amount); the teacher marks "Class held" (Today / roll call opens a one-tap "held" screen instead of the student list); monthly summary per centre: classes held and amount earned (rate × classes, or the monthly amount).
2. **Make-up class** is NOT tied to a missed class — just a label ("Extra class" vs "Make-up class"). **Cancelled classes record no attendance at all** (not absent); the reason (by students / by teacher / other text) is stored on the cancellation and shown.
3. The old version was installed with the **setup .exe** and data was lost on Windows → the uninstaller never deleted it, so check the teacher's PC for `%APPDATA%\com.imrudra\Hajira Khata\attendance_alamin.sqlite` (it may still be there; the new first-run rescue also looks for it). Wave B also checks that a failed v1→v2 upgrade can never start an empty database over the old file.
4. **Export:** choose **one or more batches** and **one or more months, or a whole year**. → extend the attendance report: multi-select batches/tuitions (grouped by centre), month range or year; one sheet per batch (months side by side or one block per month).
5. **Delete students with payments: yes**, with warning + undo, but first offer **"Mark as left instead"** in the confirm.

## Questions for the teacher (answered above)
1. **Admission classes (12):** are they paid per class by the coaching? Should the app count hours or money, or just the number of classes? Topic needed?
2. **Make-up class (2):** must a make-up be tied to a specific missed class, or just marked "make-up"? Should "cancelled by students" count as absent for those students?
3. **Lost data (9):** was the earlier version installed with the setup file or run from the zip? Same Windows user?
4. **Export (13):** is Excel fine, one sheet per batch? Anything else on it (guardian phone, fees)?
5. **Delete (6):** OK to delete students who already have payments (with a clear warning + undo)?
