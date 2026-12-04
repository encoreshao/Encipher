## What and why

<!-- What does this change do, and why is it needed? Link the issue it closes, e.g. "Closes #12". -->

## How it was tested

<!-- Tests added or updated, and what you checked by hand. -->

- [ ] `swift test` passes in `Packages/EncipherKit`
- [ ] UI tests pass, if the change touches the app
- [ ] Tried on: <!-- macOS / iPhone / iPad, with OS versions -->

## Screenshots

<!-- For visible changes: before and after, on each platform affected. Delete this section otherwise. -->

## Checklist

- [ ] No secrets are logged, and no analytics, tracking or third-party network calls are added
- [ ] Stored data still opens after upgrading: new migrations only, new item fields are optional or have defaults, and a new fixture is added if a stored format changed
- [ ] Cryptography or backup format changes were discussed first and update `TECH_PLAN.md` / `docs/BACKUP_FORMAT.md`
- [ ] New user-facing text is in `Localizable.xcstrings`, with translations or a note that they're missing
- [ ] `xcodegen generate` was re-run if files were added or moved
