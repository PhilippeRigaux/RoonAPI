# Roon Now Playing

A read-only Swift 6 display for Roon, built for Apple Silicon Macs with macOS 13 or later. A menu bar item lets you select a server, playback zone and screen.

## Set up the display

1. Open **Roon Now Playing.app** in your logged-in macOS session. If macOS prompts for local network access, allow it.
2. In your Roon remote, open **Settings → Extensions**, then enable **Roon Now Playing**.
3. Open the menu bar item and use **Roon Server** and **Zone** to select what to follow. Use **Display** to select the screen. The app remembers your selections. If you have not selected a screen, the app prefers the only portrait display, then the only external display, then the primary display.
4. To open the same menu while the cover is visible, right-click or Control-click the cover. You can also press Escape when the window receives keyboard input.

The layout follows the selected screen's current size and orientation. Portrait places a square cover above the title, artist, album and playback position. Landscape places the square cover to the left of the track information. The cover retains its aspect ratio.

The full-screen display appears when the selected zone plays. After ten continuous seconds of pause, the display hides and the pointer returns. Resuming playback before the ten seconds are up keeps the display visible. Stopping playback or losing the selected zone hides the display. If the selected screen is disconnected, the display waits for that screen to return or for you to choose another. Use the menu bar item to change your choices or quit the app.

## Start from a script

Point your display script at the full path to the app bundle. For example, copy the built app to your user Applications folder and run this command from the graphical macOS user session when the script detects that the screen is on.

```bash
/usr/bin/open -g -a "$HOME/Applications/Roon Now Playing.app"
```

The app sits in the menu bar until Roon reports that the zone is playing. Use your display script to control the launch time.

## Build from source

Run this from the repository root with Xcode selected as your developer tools.

```bash
./NowPlaying/macOS/bundle-app.sh
```

The script creates `dist/Roon Now Playing.app` and `dist/RoonNowPlaying-macOS-arm64.zip`. It checks the arm64 architecture and minimum OS, applies an ad hoc local signature, then verifies the ZIP by extracting and validating the app.
