# Snaplet

A native macOS menu bar app for saving and restoring named window layouts. Requires macOS 14 or newer and Xcode's Swift toolchain.

## Build and run

One-time setup: create a **Self Signed Root / Code Signing** identity named **Snaplet** using Keychain Access → Certificate Assistant → Create a Certificate. Store it in your login Keychain. Use only the code-signing purpose and leave certificate-authority capability disabled. The configured certificate-pinned signature works without adding a trust rule. Then bind this project to its public certificate identity:

```sh
python3 scripts/configure-local-signing.py
```

Build and run:

```sh
./scripts/build-app.sh
open ".build/Snaplet.app"
```

Look for the overlapping rectangles icon in the menu bar near the clock. The app runs without a Dock icon. It opens the layout manager when Accessibility access is missing; otherwise it starts in the menu bar. Reopening the app also brings up the manager.

Click the menu bar icon to open the window palette. Its tiles fill, halve, quarter, center, move between displays, toggle full screen (where supported), or revert the selected window. Hover a tile to see its label.

On the main display, focus a window and choose **Dock Window**. To dock another window, focus it, reopen the palette, and choose an edge under **Dock Window**. This splits the most recently docked window. Choose **Float Window** to return the focused tile to its previous frame, or **Float All** to restore all docked windows. The individual window actions are available again after floating. Restoring a saved layout floats any docked windows first.

Drag a window by its title bar near a main display edge or the edge of another window. The outline shows where it will dock on release. Dropping against a floating window docks both windows into a split. When a docked window leaves the edge targets during a drag, it returns to its floating size. Drop it on another edge to reposition it or release away from an outline to float it. Press Escape to cancel.

Drag the divider between tiled windows to resize its two sides. Tiles in other splits keep their positions. If an app refuses a smaller size, Snaplet keeps the last accepted layout.

Press **Control–Option–Space** or choose **Layout Overview** from the menu bar to see a map of the tiled windows on the main display. Click a tile to select it. Press Escape, use the window’s close button, or press the shortcut again to return to your workspace.

In the overview, select a tile and choose **Focus Window** or **Focus Split** to expand it or its nearest enclosing split. Choose **Show Desktop** to get to floating windows. Use **Return to Layout** in the overview or menu bar to restore the previous tiled workspace.

Choose **Manage Layouts…** to open the layout manager. Arrange your windows, enter a name such as **Laptop** or **Development**, then save. To replace a preset, arrange your windows and click **Update** beside that preset in the manager. This keeps its name and replaces its saved windows and positions. If no eligible windows can be captured, the existing preset is kept. Restore a saved layout directly from the menu bar. Closing the layout manager leaves the app running; use **Quit Snaplet** from its menu to exit.

Use **Accessibility Settings** in the layout manager to grant Snaplet access to move and resize other apps' windows. Saved layouts are stored in `~/Library/Application Support/Snaplet/layouts.json`.

## Current limits

Apps must already be open. Layouts save absolute window positions; adapting them to changed display configurations and reliably distinguishing multiple windows with changing titles are future improvements. Automatic switching when displays change is not implemented.

Docking is limited to the main display and the current Snaplet session. If an app cannot fit its tile, Snaplet attempts to restore the previous frames.

## Development status

Snaplet is under active development and uses supported Apple APIs.

The app builds successfully, and the layout, geometry, and preset-persistence tests pass. Accessibility access is enabled for the current bundle identifier, and both existing presets were verified after the data-folder migration. Live window control still requires verification. Local builds use **Snaplet**. Its private key stays in your login Keychain. The ignored `.local/signing.json` stores only public certificate identification and the Keychain path. Keep it across clean builds.

The app's signing requirement pins its bundle identifier and this specific certificate. Changing either requires approving window-control access once. Subsequent builds reuse both identifiers. A missing identity stops the build with an error.

`SNAPLET_SIGNING_IDENTITY` is an explicit override. Setting it to `-` creates a temporary signature that can require renewed permission.

Full-screen actions work when the target app publishes the supported Accessibility full-screen button. Palette placement actions can be constrained by the target app's minimum size.

Run the geometry checks with `swift test`. These checks do not move any of your windows.

## Local signing identity

The project identity is **Snaplet**, self-signed with no organization or Apple Developer team. It was created in the login Keychain using Certificate Assistant, with only digital-signature/code-signing usage and certificate-authority capability disabled. It expires on **12 November 2027**. The private key was not exported. No additional user or system trust rule was added.

The local build scripts pin the app identity to this certificate and `local.snaplet.app`. The certificate's public SHA-1 identifier is stored in `.local/signing.json`; that file is ignored by Git and is independent of `.build/`.

## App identity and data

Snaplet uses the `local.snaplet.app` bundle identifier and a local signing certificate named **Snaplet**. When changing the bundle identifier or signing certificate, remove the previous Device Control and Data Access entry and add the newly signed app once; subsequent builds reuse this identity. Its preset data is stored in `~/Library/Application Support/Snaplet/layouts.json`. The executable, app bundle, window titles, and menu bar label use **Snaplet**.

## App icon

The icon source is `Packaging/AppIcon.png`, and the macOS icon bundle is `Packaging/Snaplet.icns`. `scripts/build-app.sh` regenerates the icon bundle when needed and includes it before signing the app. To regenerate only the icon bundle, run `./scripts/build-icon.sh`. The generation prompts are recorded in `Packaging/AppIcon.prompt.md`. The bundled icon was verified in About Snaplet and Device Control and Data Access. If System Settings keeps a generic placeholder after a rebuild, fully quit and reopen System Settings to refresh its view.
