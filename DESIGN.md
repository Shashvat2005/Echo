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

# Design System: Echo

## Overview
**Creative North Star: “The Local File Desk.”** Echo uses the quiet structure of a desktop workbench: clear source locations, aligned file details, and a steady sea-green accent that marks the next useful action. Its native Flutter controls keep the interface familiar on macOS and Windows, while paired system appearances preserve the same hierarchy in light and dark mode.

The visual language is compact and practical. Paths, file names, and keep or move decisions remain readable in dense review screens; color supports those labels rather than carrying meaning alone.

**Key Characteristics:**
- Cool white and deep teal surfaces with sea-green actions.
- Compact, aligned text with tabular numerals.
- Destination and selection labels pair color with words and icons.

## Colors
A cool, low-glare neutral foundation carries a restrained green action color; dark mode shifts the same roles to deep slate and bright mint.

### Primary
- **Sea Green** (#006b59): Main actions, active navigation, progress, and selected destination labels. In dark mode this role is #69e2bf.
- **Soft Green Surface** (#d7f2e9): Selected controls and active drop targets. Dark mode uses #174d45.
- **Blue Focus** (#335f91): Secondary accent and visible keyboard focus. Dark mode uses #a8cdff.

### Neutral
- **Cool White** (#fdfefe): Main light canvas and control surface; dark equivalent is #152025.
- **Pale Slate** (#eff5f5): Low-emphasis panels and drop surface; dark equivalent is #1d2b31.
- **Deep Teal Ink** (#152d31): Main text; dark equivalent is #ecf4f2.
- **Muted Teal Gray** (#4c6369): Secondary text and supporting icons; dark equivalent is #acc1c4.
- **Quiet Divider** (#d6e1e1): Borders and separators; dark equivalent is #34474c.
- **Warm Red** (#ae3528): Selected move-to-trash state and errors; dark equivalent is #ffad9c.

**The Labeled Decision Rule.** A destructive or protective state uses its written destination label alongside its color and icon.

## Typography
**Display / Body / Label-Mono Fonts:** macOS uses SF Pro Text and SF Pro Display for larger headings; Windows uses Segoe UI. Tabular figures are enabled throughout for stable numeric columns. The system favors compact, readable desktop text over decorative display styles.

### Hierarchy
- **Display** (700, 25px, 1.32 line-height, -0.6px tracking): Primary page heading.
- **Headline** (600, 21px, 1.32, -0.45px): Dialog and section headings.
- **Title** (600, 19px, 1.32, -0.3px): Panels and prominent controls.
- **Body** (400, 14–15px, 1.32): File names, paths, and supporting instructions.
- **Label** (500–600, 11–13px, 1.32): Tabs, compact metadata, and control labels.

## Layout
A desktop navigation rail anchors a flexible work area. The scan home centers its content in a maximum 992px column with 32px side padding; the sidebar remains distinct from the page canvas. Review screens use dense aligned rows and a details pane. The base rhythm is 8px, with 24px outer gutters and larger 16–32px section intervals. Keep file identity and destination visible together as layouts narrow.

## Elevation & Depth
The interface is predominantly flat. Surface tones, fine one-pixel dividers, and selected fills separate regions; avoid adding decorative shadows. Existing dialogs and popup menus use framework elevation where they need separation.

## Shapes
Controls and ordinary surfaces use a consistent 7px corner radius. The folder drop surface is a larger 12px rounded rectangle with a thin outline and a selected fill while dragging. Dividers are quiet and one pixel; selected review rows use a tinted fill instead of an oversized border.

## Components
- **Primary buttons** are compact filled sea-green controls with white labels (43px minimum height, 17px horizontal and 9px vertical padding). Disabled actions use the framework’s muted treatment. Focus receives a 2px secondary-color outline.
- **Secondary buttons** keep a light surface and green label, with a fine border for outlined actions. Text actions use slightly tighter 13px horizontal padding.
- **Inputs** are dense, filled fields with 14px horizontal and 13px vertical content padding. Use a quiet outline at rest and a 1.8px green outline on focus.
- **Navigation** uses a narrow desktop rail, simple Material icons, and a pale green selected background in light mode (deep green in dark mode). Labels remain visible with the icon.
- **Folder drop surface** pairs a custom folder illustration with a clear prompt and folder picker. Its background and border respond to drag state; the prompt names the action.
- **File review rows** align a checkbox, name and path, then the keep or trash destination at the far edge. Group headers and the right detail pane use tonal separation and thin dividers.
- **Destination labels** combine a small icon, explicit action word, and state color: green for Keep, muted for locked, red for Trash.

**The Path-and-Decision Rule.** Keep the file path adjacent to the file name and keep its resulting destination visible in the same row or detail context.

## Do's and Don'ts
### Do:
- **Do** use system light and dark appearances with the same role hierarchy.
- **Do** use tabular figures for sizes, counts, and timestamps.
- **Do** pair state color with a readable label or icon.
- **Do** keep dividers thin and use surface tones to organize dense lists.

### Don't:
- **Don't** use color alone to distinguish Keep, Trash, or protected states.
- **Don't** introduce decorative shadows to ordinary cards or rows.
- **Don't** hide paths or destination outcomes when showing file decisions.
