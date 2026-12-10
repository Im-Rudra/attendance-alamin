# Teacher feedback — improvement draft (2026-11-23)

Source: "User Experience Review_Hajira Khata" (Google Doc, 11 items + 3 notes by the teacher). The teacher's screenshots come from an older build. Every item below is mapped to the **current app** (main after PRs #72–#74, Windows build b286) by reading the code. Nothing here is built yet; this is a draft to agree on first.

Legend: **Status** = Still a problem · Partly · Solved. **Size** = S (≤ 1 day) · M (2–4 days) · L (a week+, needs a data change).

---

## Already solved (the teacher's own notes) — confirm, then make easier to find

| # | Teacher's note | Current app | Improvement |
|---|---|---|---|
| 4a | Different fee per student (Physics 1000 / Combo 750): use "Special monthly fee (optional)" when enrolling. | Correct. Stored per enrolment with history (`enrollment_fees`). | The field is hidden inside the enrol section and **can't be changed later** (no UI calls `setOverride`). See item 4. |
| 7b | Several months in one payment: use "Split by month" in Collect fee. | Correct. Also works by typing a bigger amount (it spreads forward). | Teacher expected to tap several month chips. See item 7. |
| 9c | Finish a batch so dues stop: Archive it. | Correct. Archive asks "Last month to bill"; no dues after that. | The word "Archive" doesn't say "finished". See item 9. |

---

## Item by item

### 1. Private tuition (একক / প্রাইভেট টিউশন) — Status: Partly · Size: L
**Teacher:** has private tuitions (1–2 students); today must create a whole batch. Wants "Add private tuition" with its own unique name/ID, shown on the dashboard next to batches. Add-student form: "Enrol in batch / private tuition" with 3 choices — Not yet · Private tuition (list) · Batch (list, searchable).
**Now:** only Subject → Batch. A batch can hold 1 student and be named freely, but create **requires** a subject and at least one weekly slot, names aren't unique, and the student form's batch select has no search.
**Proposal:**
- Add a **kind** to batches: `Batch` or `Private tuition` (one DB column + migration; no separate table, so attendance, dues, receipts all keep working).
- "New" menu and Batches page: **New batch** and **New private tuition**. Private tuition form: unique name/ID (required, checked), subject optional, monthly fee, schedule optional (days can be flexible), students added right there (1 or more).
- Batches page: a **Private tuitions** group under the subject groups, each card tagged "Private". Today/dashboard shows their classes like batches, with the tag.
- Add-student form: section "**Enrol in**" with a 3-way choice: Not yet · Batch · Private tuition; the list under it is a **searchable** picker (DS: add a search box to `BhorSelect` when > 6 options).
- Unique name check for both kinds (warn on duplicate within the same kind).
**Ask the teacher:** does a private tuition have fixed weekly days? If two siblings study together, is the fee per student or one fee for the tuition?

### 2. Payment slip: print + PDF + slip number — Status: Still a problem · Size: M
**Teacher:** print or save a PDF slip; payment history shows each month's slip number. Slip has: centre name, student, guardian phone, slip number, month(s), amount, batch.
**Now:** no slip number (the internal receipt id is a hidden UUID), no print/PDF (share as text only). The in-app receipt card has centre, student + roll, batch, months, method, date, amount — **no guardian phone, no number**.
**Proposal:**
- **Slip number**: sequential per year, e.g. `2026-0001`, given when the payment is saved (new column; existing payments get numbers in date order on migration). Shown in payment history rows, on the receipt card, in the shared text (`{receipt_no}` variable in the template editor).
- Receipt card adds **guardian phone** and the slip number; centre phone/address if set.
- **Print / Save PDF** buttons on the receipt (⋮ and the receipt card): render the receipt card to an image and wrap it in a PDF (keeps Bangla text shaping correct — the `pdf` package can't shape Bangla reliably). Windows: system print dialog + "Save as PDF"; Android: share/save PDF. Packages: `printing` (+ `pdf` for the wrapper).
- Paper size: A5 by default, option for 80 mm thermal later.
**Ask:** number format (per year / never resets)? A5 or small thermal printer?

### 3. Teaching at several coaching centres — Status: Still a problem · Size: L
**Now:** one global "Coaching center" setting (name, phone, address); batches have no centre.
**Proposal:**
- **Places/centres list** in Settings (name, phone, address). The current one becomes the default.
- Each batch / private tuition picks a place (default = last used). Receipts and reminders use the batch's place.
- Filters by place on Today, Batches, Fees (a chip "All places ▾"); monthly collection can be split per place.
- Private tuitions can use a place like "Student's home".
**Ask:** does each centre collect fees separately (separate totals needed), or is it all the teacher's own income?

### 4. Batch fee required / packages / changing a student's fee — Status: Mostly solved · Size: S–M
**Now:** monthly fee is required (blank blocks Save; 0 is allowed). Special fee per student exists (4a). Fee changes already work **from a chosen month onward** — earlier months keep the old fee ("New fee from which month?"), so past records are not touched. That answers the teacher's question.
**Gaps & proposal:**
- **Change a student's special fee later** (S): enrolment ⋮ › "Change fee for this student" → amount + "from which month" (same sheet as the batch fee). Uses the existing `setOverride`.
- **Fee packages** per batch (M, optional): named fees like "Only Physics ৳1000", "Combo ৳750". Enrol picks a package instead of typing a special fee; switching package asks "from which month". Batch fee = the default package.
- Allow saving a batch with fee **0 / "decide later"** (S) with a clear "No fee set" tag, so setup isn't blocked.
- Show "Special fee ৳750" on the student's enrolment card so it's visible.

### 5. Roll call: date not clickable, only one day back at a time — Status: Partly · Size: S
**Now:** in roll call the date is plain text; only ‹ › arrows. A date picker exists elsewhere (Batches › Attendance › "Another date", up to 2 years back).
**Proposal:** make the header date a button (with a calendar icon) that opens the same date picker, anchored under it; keep the arrows; keyboard Alt+←/→ stays. Days with a class are marked in the picker; unsaved changes ask before switching (guard already exists).

### 6. Student added today can't be marked on earlier dates — Status: Partly · Size: S–M
**Now:** roll call lists students whose **enrolment join date** ≤ that date. For a brand-new student the join date = the "Admission date" (in More details, can be backdated) — but that's hidden and easy to miss. Enrolling an **existing** student into a batch always uses today, and the join date can't be edited later.
**Proposal:**
- Show "**Joined this batch on**" (default today, can go back) in every enrol flow (Add student, Enrol in another batch, Add students to batch, Bulk add).
- Enrolment ⋮ › "Change join date" (doesn't change billing; billing start month stays separate and is shown next to it).
- Roll call on a past date: a quiet line at the bottom — "2 students joined after this date — **Show**". Showing them lets the teacher mark them, and asks once "Move Rafin's join date to 18 Nov?".

### 7. Collect fee: only ~6 month buttons, no calendar, can't pick several — Status: Partly · Size: M
**Now:** chips = the first 6 **unpaid** months of that enrolment; tapping one picks the **start month** (others un-highlight); several months work only by typing a bigger amount or using "Split by month". No way to pick an arbitrary month.
**Proposal:**
- Month chips become **multi-select toggles** (tap Jan, Feb, Mar → all three on). Amount fills in automatically with the sum of their fees; the button reads "Record ৳3,000 for Jan–Mar".
- Show **paid** months too (greyed with ✓) so the teacher sees the whole picture, and a "**More months…**" chip that opens a **month grid** (12 months per year, ‹ year ›) with each month's status: Paid · Due · Partial · Not due yet.
- Typing an amount still spreads forward; "Split by month" stays as the advanced option for odd amounts.
- Needs: controller support for non-consecutive months (allocation already per month, so mostly UI + validation).

### 8. Font size in Appearance — Status: Still a problem · Size: S–M
**Now:** no setting; only the OS scale applies (sidebar/bottom bar clamp at 1.3×).
**Proposal:** Appearance › **Text size**: Small · Normal · Large · Extra large (0.9 / 1.0 / 1.15 / 1.3), live preview, applied app-wide; desktop shortcuts **Ctrl + = / Ctrl + − / Ctrl + 0**. Must pass the no-clipping check at 1.3× in Bangla at 1214 and 910 widths (golden tests).

### 9. Close a finished batch/tuition — Status: Solved (needs better wording) · Size: S
**Now:** Archive does exactly this (dues stop after the chosen last month).
**Proposal:** rename the action to "**Finish batch** (শেষ করুন)" / "Finish tuition", explaining "No new dues after {month}. Records stay; you can reopen it." The list section stays "Finished batches" (was "Archived"). Same for private tuitions.

### 10. Select several students with Ctrl — Status: Still a problem · Size: M
**Now:** one row at a time; no multi-select or bulk actions.
**Proposal:** desktop: Ctrl+click / Shift+click / Ctrl+A select rows; a checkbox appears on hover; phone: long-press to start selecting. A **selection bar** shows "3 selected" with actions: Enrol in batch/tuition · Collect fee (one by one) · Mark as left · Share/Export CSV · Clear. Esc clears the selection.
**Ask:** which bulk actions matter most?

### 11. Unarchive can't use an earlier date — Status: Still a problem · Size: M
**Now:** unarchive (and student rejoin) never ask a date; they use today. Archive also uses today.
**Proposal:** "Reopen batch" asks "**Classes started again on**" (default today, can go back to the day after it was finished). Billing restarts from that month; the existing "Waive the months in between?" choice stays. Same date field for student **Rejoin**, and an optional "Finished on" date when finishing.

---

## Suggested order

1. **Quick wins (≈ 1 week, one PR each area):** 5 clickable roll-call date · 9 "Finish" wording · 6 join-date field + edit · 4 change special fee later / fee 0 allowed · 11 reopen/rejoin date · 8 text size.
2. **Next (≈ 1–2 weeks):** 7 multi-month chips + month grid · 2 slip number + receipt PDF/print · 10 multi-select.
3. **Bigger, after talking to the teacher:** 1 private tuition · 3 multiple centres · 4 fee packages.

All follow the existing rules: Bangla first, no Material, side panels/popovers per the container rule, unsaved-changes guard, nothing clips at 1214/910, tests + CI green, debug APKs only for testing.

## Questions for the teacher
1. Private tuition: fixed weekly days or flexible? Fee per student or one fee for the tuition?
2. Slip: number format (per year?), paper size (A5 or thermal)?
3. Several centres: do you need separate totals per centre?
4. Bulk actions on students: which ones would you use?
5. Reopened batch: should the months it was closed be billed or skipped by default?
