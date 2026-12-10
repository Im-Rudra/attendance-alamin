# b277 re-walk — fixes (2026-11-22)

Source: the Chair's re-walk of Windows build b277 (Today, week view, roll call, part of Students), plus the nits from the first b277 pass. Each item has an ID, an owner and a done check. Common rules: `17-wave2-brief.md` (containers, `dirty:`, no clipping at 1214/910 in bn + en, ARB bn + en, no Material, tests, commit/PR trailers) and `05-builder-protocol.md` (branch from origin/main → PR → full CI green → hand back once).

## Fix-A · design system + roll call (Opus) — `lib/app/ds/**`, `lib/features/attendance/**`, `lib/features/dues/widgets/take_money_picker.dart`
- **X1 Menu labels clip.** The roll-call ⋮ item "Class did not happen (delete attendance)" is ellipsized. `showBhorMenu` must size to its longest label (min 220, max ~360), and wrap to 2 lines rather than ellipsize if still too long. No menu label anywhere may be cut.
- **X2 Roll-call banner run-on.** Several messages (ad-hoc class, draft restored, "Everyone is marked present…") are joined into one paragraph that reads as a run-on. Show one banner with each message on its own line (icon once), or a primary line + secondary lines; never two sentences on the same line.
- **X3 Class note container.** The class note (header ✎ and ⋮ › Class note, and the per-student note) opens a full-height side panel holding one text box, with Save inline and a huge empty area. Use an anchored popover-sized form (anchored to its trigger; small dialog when no anchor): multi-line field, autofocus, Save disabled until the text changed, `dirty:` wired.
- **X4 Absent row looks disabled/selected.** Marking a student Absent turns the whole row light grey and the Absent thumb is pale grey/white, so the row reads as selected or disabled. Absent = a calm danger tint on the thumb (like Present uses success), the row background stays normal (at most a very faint danger tint). Row hover/focus highlight must not look like a status.
- **X5 Row ⋯ menu duplicates the toggle.** On wide rows the ⋯ menu repeats Present/Absent/Late/Excused, which are already visible as buttons. On wide rows the menu only has the items not on the row (student note…); on narrow rows (where the toggle collapses) keep the full list.
- **X6 Confirm dialog gap.** `showBhorConfirm` with no body ("Attendance not saved. Save now?") leaves an empty band between the title and the buttons. No body → title then buttons with the normal gap.
- **X7 Picker popover.** The collect-fee student picker has extra blank space at its bottom, and the first click on a row is sometimes ignored (the second works). Popover hugs its content (max height + scroll); a single click on a row always selects it (check for focus-steal / tap-down vs hover rebuild / a first click that only focuses the field).

## Fix-B · Students + Batches (Sonnet) — `lib/features/students/**`, `lib/features/batches/**`, `lib/features/schedule/**`
- **X8 Batch shown without its subject.** Students list subtitle "01 · 10 AM batch", the profile's enrollment card title "10 AM batch", and the Students overview "Students per batch" show only the batch name. Use the same label as the Batches list (`batchLabel(l10n, subjectName, batchName)` → "Physics — HSC · 10 AM batch") everywhere a batch is named in Students; let it wrap, never clip.
- **X9 Guardian phone hidden.** The profile shows only a "Guardian · Copy number" button; the number itself never appears. Show the guardian phone (and the student's own phone if any) as text in the profile header, with copy (and call where supported) as icon actions next to it.
- **X10 Profile width.** At 1536 the profile panel is ~418 px while the table's Name column is very wide. Profile detail ≥ 440 (spec), nothing clips in bn.
- **X11 Add student name not autofocused.** The Add/New student panel must autofocus the name field (all entry points).
- **X12 "1 batches".** `batchGroupCount` and any other count strings in your ARB fragments must use ICU plurals in English ("1 batch" / "2 batches"); Bangla stays natural.
- **X13 Batch students table card doesn't hug its rows.** In Batches › detail › Students tab the card is taller than its rows. Card hugs content.
- **X14 Weekly routine shown twice** in Batches › Schedule tab (the glance list and the summary card). Show it once.

## Fix-C · Today (Sonnet) — `lib/features/home/**`, `lib/features/classes/**`
- **X15 Selected week block clips its time.** When a block is selected (outlined), its second line "10:00–11:00 AM" is cut at the bottom. Selection must not change the block's inner size (use an inset/overlay outline or keep padding constant); the title can take 2 lines and the time line must always be fully visible at 1-hour blocks.
- **X16 Week grid stops short.** The week card ends with a large empty gap below it while the grid scrolls inside (1 PM cut off). The week card fills the available height of the page (min sensible height), and the grid scrolls inside it.
- **X17 Grid lines too faint.** Hour lines are barely visible in dark mode. Use a visible-but-quiet hairline token (both themes); half-hour lines lighter.
- **X18 Change-time Save not pinned.** The reschedule/change-time side panel's Save must sit in the panel footer (`showBhorPanel(footer:)`), not inline under the fields.
