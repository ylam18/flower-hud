# Flower

A macOS quick-launcher. **Hold** a configurable trigger (a mouse button *or* a keyboard key)
and a radial "flower" of app icons fans out around your cursor. Move toward an app and
**release** to open it — Flower brings the app's existing window forward, or launches it
fresh if it isn't running.

Flower follows your **Dock** until you edit **Settings → Items**. Your first edit saves the
list you see. Changes in Flower leave your Dock alone.

## Download & install

**[Download Flower for Mac](https://github.com/ylam18/flower-hud/releases/latest/download/Flower.zip)**
(macOS 13 or later, Apple Silicon and Intel).

Flower is not notarized by Apple, so macOS blocks the installer the first time. You allow it once:

1. Unzip the download. Inside the **Flower** folder, double-click **Install Flower.command**.
   When macOS blocks it, close the message.
2. Go to **System Settings → Privacy & Security**, scroll down and click **Open Anyway**, then
   enter your password. The button stays for about an hour after the block.
3. The installer copies Flower into your Applications folder and opens it. A 🌸 icon appears in
   your menu bar. Allow **Accessibility** when Flower asks.

The exact wording can differ between macOS versions. See **[SHARING.md](SHARING.md)** for the full
walkthrough, including permissions and updates.

## Build from source (developers)

Prefer to build it yourself?

**Requirements**
- macOS 13 (Ventura) or later
- Xcode Command Line Tools (`xcode-select --install`) — full Xcode is **not** required

```bash
./build.sh       # compiles and assembles Flower.app (Apple Silicon)
open Flower.app  # launches it (menu-bar icon only — no Dock icon)
```

For Intel: `ARCH=x86_64 ./build.sh`. To rebuild the shareable `Flower.zip` (universal binary
+ installer), run `./package.sh`.

### First launch

1. Flower appears as a ❀ icon in the menu bar.
2. It will ask for **Accessibility access** — this is required to detect your trigger button
   anywhere on the system. Grant it in **System Settings → Privacy & Security → Accessibility**.
3. The trigger activates automatically the moment access is granted — no relaunch needed.

### Using it

- **Default trigger:** a side mouse button (button 4 / "back"). Rebind it in
  **menu bar → Settings → General**.
- Hold the trigger → the flower appears at your cursor → move toward an app → release to open it.
- Releasing while the cursor is still near the center selects nothing.

## Settings

- **General** — record and confirm a key or mouse button, set login behavior and check access.
  Accessibility is required. Screen Recording is optional for previews.
- **Items** — search **Add Apps…**, select across searches and press **⌘Return** to add in
  selection order. Use the arrow keys and Return to select, or drop a local app into the picker.
  **Add Command…** adds a link, file or folder, system action or script. Links can target any app.
  Drag to reorder or use Option–Up/Down. Delete removes the selected item.
- Clearing the list keeps it empty until you add something or choose **Copy from Dock**.
  Older empty presets start following the Dock when you first open Items and Dock apps are
  available. If an older preset was inactive, use **Review saved items…** to import it.
- **Theme** — choose the look of the ring for its next opening.

## How it works

| Concern | Approach |
|---|---|
| Background agent (no Dock icon) | `NSApplication` with `.accessory` activation policy + `LSUIElement` |
| Global trigger (mouse **or** key) | one `CGEventTap` (`Sources/FlowerHUD/Trigger`) — needs Accessibility |
| Overlay at the cursor | non-activating, transparent `NSPanel` (`Sources/FlowerHUD/Flower`) |
| Petal selection | computed from cursor angle/distance, not hover — works through a click-through panel |
| App list | Dock order until first edit, then the saved Items list (`Apps/PresetStore`) |
| Launch / switch | `NSWorkspace.openApplication` (`Apps/AppLauncher`) |

## Notes & limitations

- **Window previews need Screen Recording.** Drilling into an app fans out its open windows; hovering
  a window shows a small live thumbnail in a floating frame. Capturing that image requires the
  **Screen Recording** permission (System Settings → Privacy & Security → Screen Recording) — separate
  from Accessibility. The first hover triggers the one-time system prompt; grant it and previews
  appear. Minimized/off-screen windows have no capturable image, so they simply show no preview.
- **Not sandboxed.** Reading the Dock and installing a global event tap both preclude the App
  Store sandbox. The download is not notarized, so macOS asks people to allow it once.
- **Trigger choice matters.** The bound key/button is *consumed* while held (so it doesn't also
  type or click). Avoid binding a primary mouse button or a common typing key — a side button or
  an unused key is ideal.
- **Dock reading is best-effort** (no public API). If it comes back empty, retry in Items
  or add apps and commands manually.
- Building uses `swiftc` directly because SwiftPM's manifest API doesn't link under Command Line
  Tools alone. `Package.swift` is kept for opening the project in full Xcode later.
