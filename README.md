# Jump Anywhere (Mac)

Prototype. Press a shortcut, letters appear over what is visible on the screen, type them to jump there.

| Shortcut | What gets letters | What the letters do |
|---|---|---|
| ⌃⌥J | buttons, links, fields, tabs, rows, menu bar, Dock | click, or focus a field |
| ⌃⌥K | words | put the cursor before the word (click there) |

- Shift on the last letter: right click.
- Tab changes the mode. Delete removes a letter. Esc, a click or a scroll closes the letters.
- After a jump, letters go nowhere for 0.25 s (0.7 s after a wrong letter), and a held key stays out until it goes up.
  Thus no stray letter gets into a document. Escape and shortcuts pass at once.
- Change the shortcuts in the menu bar icon, "Shortcuts and Permissions…".

## Build and open

    scripts/build.sh --open      # makes "build/Jump Anywhere.app" and starts it
    scripts/dmg.sh               # packs that app into build/Jump-Anywhere-VERSION.dmg for a release
    scripts/test.sh              # unit tests (Swift Testing, no Xcode needed)

## Permissions

The app asks for them from its window. Grant them in System Settings, Privacy & Security.

- **Accessibility**: find the controls, read the keys while letters are up, click.
- **Screen Recording**: OCR for words that an app does not give. Pictures stay in memory. The app has no network
  code and no code that saves a picture. Without this permission, the rest works.

### After a rebuild

There is no signing identity on this Mac, so the signature is ad hoc. macOS then ties the permissions to the exact
build (`codesign -d -r- "build/Jump Anywhere.app"` shows `cdhash`). A build with a code change is a new app to macOS,
although the switch in System Settings can still look on. Remove "Jump Anywhere" from both lists with the minus button
and grant it again. `build.sh` keeps the old bundle when nothing changed. A fixed certificate solves this.

## How it works

- `Sources/JumpCore`: labels, matching, coordinates, visibility, words. Pure and unit tested.
- `Sources/JumpKit`: accessibility scan (one thread per app, 0.6 s limit in total, 0.25 s per question), OCR, overlay,
  key tap, clicks.
- `Sources/JumpAnywhere`: menu bar app.
- `Sources/jumpctl`: developer tool, not in the app. `selftest` does real clicks in its own small window.
  `bench` measures shortcut to labels. `shot` pictures the labels over one window.

## Known limits

- Electron and Chromium apps build their accessibility tree only when asked, and need about 2 s. The app asks when it
  starts and when an app comes forward, so only the first seconds of an app give few letters. VS Code then reports a
  screen reader. Answer "No" there, or set `"editor.accessibilitySupport": "off"`.
- The letters stop when a password field is active, because macOS hides the keyboard then.
- OCR sometimes misses a word or takes an icon for text.

## License

[MIT](LICENSE)
