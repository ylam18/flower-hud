# Installing Flower

Flower is a menu-bar app: hold a trigger (a side mouse button by default), a ring
of your apps blooms around the cursor, and releasing over one opens it.

It's a small app shared directly (not from the App Store) and not notarized by Apple,
so macOS blocks it until you allow it once. Two steps:

### 1. Run the installer
1. [Download Flower](https://github.com/ylam18/flower-hud/releases/latest/download/Flower.zip)
   and unzip it. Inside the **Flower** folder, double-click **Install Flower.command**.
2. macOS says it can't check the file. Close the message.
3. Go to **System Settings → Privacy & Security**, scroll down and click **Open Anyway**,
   then enter your password. The button stays for about an hour after the block. If it's
   gone, double-click the installer again.

The installer copies Flower into your Applications folder and opens it. A 🌸 icon appears
in your menu bar. macOS may also ask to let Terminal use your Downloads folder: allow it,
because the installer runs from there.

The exact wording can differ between macOS versions.

> **Updating:** choose **Quit Flower** from its menu-bar icon, then download the new version
> and run its installer the same way. If the trigger stops working afterwards, quit Flower,
> remove it from **System Settings → Privacy & Security → Accessibility**, then open it from
> Applications and allow it again.

### 2. Grant the permissions Flower asks for
On first launch a **Welcome to Flower** window walks you through two permissions,
each with a button that opens the exact System Settings pane:

- **Accessibility** *(required)* — lets Flower detect your trigger globally. The
  trigger starts working the moment you flip it on (no relaunch).
- **Screen Recording** *(optional)* — only for the live window-preview thumbnails.
  You may need to relaunch Flower once after granting this.

Each row flips to a green checkmark as soon as the grant lands. Click **Done** when
you're set.

---

## Using it
- **Open the ring:** hold the trigger (default = mouse side button), move toward
  an app, release to launch it. Set your own trigger in **Settings**.
- **Drill into windows:** while holding, drag *outward* over an app to fan out its
  open windows + "New Window."
- **Settings:** click the menu-bar flower → **Settings…** — pick your apps, rebind
  the trigger, choose "Launch at login," and pick a **Theme** (12 flower themes).

Enjoy 🌸
