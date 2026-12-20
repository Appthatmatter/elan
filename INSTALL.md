# Installing Élan on your iPhone (free, about 15 minutes the first time)

You don't need a Mac and you don't pay anything. GitHub builds the app for free on its Mac machines, and AltStore (which you already use) installs it.

---

## Part 1: Let GitHub build the app (one time only)

1. **Create a free GitHub account:** https://github.com/signup
2. **Create a repository.** At the top right, tap **+** → **New repository**.
   * Repository name: `elan`
   * Choose **Public**. Builds are free and unlimited for public repositories.
   * Click **Create repository**.
3. **Upload the files.** On the empty repository page, click **"uploading an existing file"**.
   * Unzip `Elan-source.zip` on your computer.
   * Open the `elan` folder. Select **everything inside it** (`Sources`, `Resources`, `content`, `tools`, `project.yml`, `README.md`, `INSTALL.md`, `LICENSE`, `SETUP-build.yml`…) and drag it onto the GitHub page.
   * Click **Commit changes**.
4. **Add the build recipe.** GitHub's uploader often skips hidden folders, so create this file by hand:
   * In your repository, click **Add file** → **Create new file**.
   * File name: type exactly `.github/workflows/build.yml`. The slashes create the folders automatically.
   * Open `SETUP-build.yml` (in the zip, or in the repository), copy **all** of its text, and paste it into the big box.
   * Click **Commit changes**.
5. **Wait for the build.** Open the **Actions** tab. A build named "Build Elan.ipa" starts by itself and takes about 5–10 minutes. A ✅ green check means it worked.
   * If you get a ❌ red cross, click it, open the failed step and copy the red error lines to Claude to get a fix.
6. **Get the app.** On the repository's main page, open **Releases** (right side) → the latest release → **Elan.ipa**.

## Part 2: Install with AltStore

**On the iPhone (easiest):**

1. In Safari, go to `https://github.com/YOUR-USERNAME/elan/releases/latest` and tap **Elan.ipa** to download it.
2. Open **AltStore** → **My Apps** → **+** (top left) → pick `Elan.ipa` from Downloads.

Your computer with AltServer must be on and on the same Wi-Fi, as for your usual weekly refresh.

**Or from the computer:** use the AltServer icon (menu bar on Mac, system tray on Windows) → **Sideload .ipa…** → choose `Elan.ipa`.

**Things to know about free AltStore:**

* AltStore refreshes Élan every 7 days together with your other apps, as usual.
* A free Apple ID can have at most **3 sideloaded apps at the same time**, and AltStore itself counts as one.
* Updating normally keeps your progress. When a new build appears, install it the same way over the old one. Still, before updating, export a backup (Élan → Réglages → *Exporter ma progression*), just in case.

## Part 3: First launch (30 seconds)

1. Choose your exam and its date, how many new cards per day, and a reminder time. Allow notifications.
2. **Get a better voice (recommended):** iPhone Settings → Accessibility → Spoken Content → Voices → French (Canada) → download an **Enhanced** or **Premium** voice. Élan picks the best installed voice automatically.
3. That's it. From now on, opening Élan drops you straight into your cards.

## Updating the cards later

Edit any file in `content/` directly on GitHub (pencil icon) and commit. A new `Elan.ipa` appears in Releases a few minutes later.
