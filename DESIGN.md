---
name: Echo
description: A calm desktop workspace for comparing local files and drives.
colors:
  primary: "#006b59"
  primary-container: "#d7f2e9"
  secondary: "#335f91"
  neutral-bg: "#fdfefe"
  neutral-surface: "#eff5f5"
  neutral-ink: "#152d31"
  neutral-muted: "#4c6369"
  neutral-line: "#d6e1e1"
  danger: "#ae3528"
typography:
  display:
    fontFamily: ".SF Pro Display, .SF Pro Text, Segoe UI, sans-serif"
    fontSize: "25px"
    fontWeight: 700
    lineHeight: 1.32
    letterSpacing: "-0.6px"
  title:
    fontFamily: ".SF Pro Text, Segoe UI, sans-serif"
    fontSize: "19px"
    fontWeight: 600
    lineHeight: 1.32
    letterSpacing: "-0.3px"
  body:
    fontFamily: ".SF Pro Text, Segoe UI, sans-serif"
    fontSize: "14px"
    fontWeight: 400
    lineHeight: 1.32
    letterSpacing: "0px"
  label:
    fontFamily: ".SF Pro Text, Segoe UI, sans-serif"
    fontSize: "13px"
    fontWeight: 600
    lineHeight: 1.32
    letterSpacing: "0px"
rounded:
  control: "7px"
spacing:
  xs: "4px"
  sm: "8px"
  md: "16px"
  lg: "24px"
components:
  button-primary:
    backgroundColor: "{colors.primary}"
    textColor: "#ffffff"
    rounded: "{rounded.control}"
    padding: "9px 17px"
    height: "43px"
  button-secondary:
    backgroundColor: "{colors.neutral-bg}"
    textColor: "{colors.primary}"
    rounded: "{rounded.control}"
    padding: "8px 13px"
---

# Echo desktop design

People organizing files across computers and external drives need to distinguish copies with identical names. Lead with the location, then the evidence, then the decision. At confirmation, show the full path going to Trash or Recycle Bin beside its destination label. Show the independent copy to keep directly below it. Leave similar media out of cleanup.

## Surfaces and actions

The shared Flutter theme lives in [lib/design.dart](lib/design.dart). Keep native window controls. Use a continuous sidebar, aligned toolbar and flat lists. Use a divider when it helps a reader follow a row. Reserve the strongest filled action for the next step. Use compact vector icons for familiar actions and a text label for consequential ones. Sidebar and inspector controls collapse as space narrows. Give paths the available width before showing secondary details.

| Role | Light | Dark | Use |
|---|---|---|---|
| Ink | #152d31 | #ecf4f2 | Filenames and headings |
| Secondary ink | #4c6369 | #acc1c4 | Paths, units and supporting detail |
| Canvas | #fdfefe | #152025 | Workspace and inputs |
| Panel | #eff5f5 | #1d2b31 | Sidebar, inspection and drop areas |
| Divider | #d6e1e1 | #34474c | Between adjacent rows |
| Primary | #006b59 | #69e2bf | Active view, progress, next step |
| Selection | #d7f2e9 | #174d45 | Selected or targeted surface |
| Focus | #335f91 | #a8cdff | Keyboard focus and focused input borders |
| Warning | #ae3528 | #ffad9c | Errors and proposed removal |

Respect the system setting by default and persist explicit appearance choices. Pair color with text and icons. Hover adds a light tint. Focus remains distinct from hover. Selection and inspection are separate states. Arrow keys inspect files, Space toggles an eligible target and Escape dismisses dialogs. Show platform names for Quick Look, Trash and Recycle Bin.

## Type and rhythm

Use SF Pro Text on macOS, SF Pro Display for large headings and Segoe UI on Windows. Align counts with tabular figures. Use 25 logical pixels for page titles, 19–21 for section and dialog headings, 14–15 for body text and 11–13 for labels. Keep line height near 1.32. Lay out groups with 24 pixels of outer space, 16 between related blocks, 8 between controls and 4 within compact metadata. Use a 7 pixel control radius. Give icon buttons a 40 pixel target. Keep long paths selectable at confirmation.

## Workflow conventions

- **New scan** starts with a single drop area, folder picker and recent locations. Advanced settings expand in place. Keep start disabled without a location.
- **Scan progress** shows stage, measured counters, current path, pause and cancellation. Show duplicate counts only when known. Keep progress factual while estimates are unavailable.
- **Review** uses a lazy list, toolbar filters, file context menus, a resizable inspector where space permits and persistent selection totals. Avoid inferring a keeper from list order. Long comparisons use explicit pages.
- **Photos and folders** use paired previews and aligned headings. Keep comparative measurements close to each image. Prefer names such as Copy, Keep both and Skip conflict over technical codes.
- **Dialogs and settings** use short headings, labeled fields and visible cancel actions. Search narrows the settings list. Empty views explain the state and offer a next step where available. Errors should identify affected paths, preserve the selection when possible and direct users to History for interrupted work.
- **Motion** uses a 160 ms transition for changes such as a drop target and zero duration for the shared reduced-motion helper. Button feedback is 130 ms. Tooltips wait 450 ms. Audit framework transitions separately before claiming full reduced-motion coverage.

See the [visual review](docs/UX_REVIEW.md) for evidence and open checks.

## Project Vault

Lead with the question “Which projects can safely save the most space?” The Savings sort orders projects by high-confidence exclusion bytes, then size. A large dependency folder with no reliable evidence stays out of that estimate. Explain zeroes and uncertainty in the inspector. Use measured ZIP sizes only after verification.

Keep the project hierarchy and checkboxes separate from inspection. Arrow keys move the focused row, Space selects and Enter opens details. Compact windows wrap the header and omit the Modified column. Keep overview totals disjoint. Show the exact selected paths, the proposed omissions and unencrypted-archive warning before the primary action. Changing an inclusion or optional npm choice requires another preview. Default to archiving with the source intact.

Use a persistent scrollbar in the guide and name the root component. Treat extracted source, commands still to review and an independently verified ZIP as distinct states. File operations offers Restore copy only where evidence exists. Its confirmation names both paths and explains the loss of original metadata. See [rendered Vault views](docs/screens/vault/README.md).

## Extended review controls

Keep Quick suggestions, All folder pairs and Include subfolders available even with no matches. Align the selector with the results and explain the current scope in one line where space permits. The live comparison action stays separate. In linked photo previews, show near-black and near-white sample percentages beside the image. Explain that lighting, borders and editing can affect both. Avoid a recommendation to remove a photo based on these cues.

Show the internal file link option only when a selected project reports links and the operation retains the original. Describe the loss of link semantics before selection. Label each materialized file in the exact preview.
