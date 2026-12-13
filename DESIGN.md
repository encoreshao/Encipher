# Encipher design rules

Rules the Mac, iPad and iPhone apps follow. Check new screens against them before merging.

## Layout (Mac and iPad wide)

- The window is three fixed columns: vault rail (84pt), list column (340pt), detail pane. It is not a
  `NavigationSplitView`, and the content runs under the title bar (`ignoresSafeArea(edges: .top)`).
- Nothing goes in the macOS window toolbar. With the content under the title bar, a `.toolbar` item
  lands beside the close, minimise and zoom buttons, away from the page it belongs to.
- Wrap every `.toolbar` in a page shown in the detail pane in `#if os(iOS)`. On the Mac, give the page
  this top bar instead (see `ItemEditView`, `VaultEditorView`, `RecentlyDeletedView`):

  ```swift
  .safeAreaInset(edge: .top, spacing: 0) {
      HStack { /* leading button or title */ Spacer() /* actions */ }
          .controlSize(.large)
          .padding(.horizontal, 20)
          .padding(.vertical, 12)
          .background(Theme.paper)
          .overlay(alignment: .bottom) { DashedDivider() }
  }
  ```

- Settings pages put their main button at the bottom: use `settingsAction`.

## Buttons

- Primary action: `.borderedProminent` with the accent colour, plus `.keyboardShortcut(.defaultAction)`
  or the command shortcut that saves.
- Destructive action in a bar: `.bordered` with `.tint(.red)` and `role: .destructive`. Never
  `.borderedProminent`; ask with a `confirmationDialog` before anything that can't be undone.
- Icon buttons in the list header: `CircleButton` (36pt circle, `Theme.card` fill with a hairline;
  the accent fill is only for New Item).
- Secondary capsule actions ("Edit", "Use Touch ID"): `.buttonStyle(.soft)`.
- Don't use a bare default-style `Button` in chrome; pick one of the above.

## Selection and focus

- The current vault in the rail: a 2pt ring in the vault's colour, a soft glow in the same colour and a
  28pt pill at the rail's edge. Other vaults brighten and show a 10pt pill on hover or keyboard focus.
- A custom-shaped `.plain` button whose frame is bigger than what it draws (rail cells, badges, cards)
  gets `.focusEffectDisabled()` with `@FocusState` driving its own highlight. The system focus ring is
  a rectangle around the whole frame and clashes with rounded shapes. Never just disable the ring:
  keyboard users have to see where focus is.
- List selection uses the system `List(selection:)` highlight; don't draw a second one on top. Custom
  sidebars (Settings, Quick Access) fill the selected row with `Theme.selection` and add `.isSelected`.

## Shapes, colour and type

- Colours come from `Theme` (`Apps/Shared/Theme.swift`), which has a warm light and a warm dark value for
  each: `paper` behind pages, `sidebar` for the rail, list column and Settings sidebar, `card` for grouped
  content, popups and toasts, `tile` for icon tiles and filled fields, `hairline` for borders and dividers,
  `selection` for selected rows. Don't use system greys or `Color.primary.opacity` for new surfaces.
- Grouped content is a `.card()` (white, 1pt hairline, radius 18). Rows inside it are split by
  `DashedDivider`, never a solid `Divider`. Group headers are `.title3` (Settings) or `.subheadline`
  (item page) in `.secondary`, not bold or uppercase.
- A row that opens a page leads with an `IconTile` (grey line symbol on a `tile` square).
- Page titles and hero lines use the serif: `.pageTitle` (30pt) or `.serif(size)`. Everything else stays
  in the system sans.
- Corners are `.continuous`. Radii: 10 (rail buttons, fields, selected rows), 13 (vault ring), 14 (notices,
  toast), 18 (cards), 20 (popups).
- Warnings are orange, errors red, Lock and sign-out style actions `Theme.danger`, secondary text
  `.secondary`.

## Checking a change

Look at a new screen on the Mac in light and dark mode, with Full Keyboard Access on (System Settings ›
Keyboard › Keyboard navigation), tabbing through it, and on an iPhone-size simulator.
