https://github.com/user-attachments/assets/5d593d27-78e7-40d4-adc2-53782dbbafe4

# Kenar 0.8.0

Kenar is a menu bar app for Apple silicon Macs running macOS 14 or later. Slide one finger along a trackpad edge to adjust a level or send a command. Double-tap a corner to run a shortcut.

**Build 13** adds [Smart Timeline](#smart-timeline) for Safari and Chrome. Swipe to seek through a video or hold a corner for temporary 2× playback. Open **Video** in the panel footer to try the demo without sending commands to a browser.

Kenar loads Latin Modern Roman Regular, Bold and Italic from its bundle without installing system fonts. The unmodified OpenType files come from a local Tectonic distribution. See the [font notice](Resources/Fonts/NOTICE.txt).

## Get started

1. Quit trackpad.pro. Kenar suspends **Active** mode while the other app is running to avoid processing gestures twice.
2. Click the trackpad icon in the menu bar. Kenar starts in **Practice** every time. Drag the handles on the panel to try the sample levels.
3. For physical gestures, leave cursor and click protection on. If prompted, enable Kenar under **System Settings → Privacy & Security → Accessibility**. On a German Mac, look for **Datenschutz & Sicherheit → Bedienungshilfen**. Check the shield in the panel.
4. Rest one finger on the **right edge** without clicking. Slide up to raise the sample volume or down to lower it. Try the **left edge** for display brightness. The starting position never sets the level.
5. Choose **Active**. Park the pointer over an empty part of the panel. Make a short right-edge swipe and check that the volume changes while the pointer stays still. Lift your finger, then move from the centre to resume normal pointing.

| Mode | Behaviour |
| --- | --- |
| Practice | Previews levels and command names without changing system levels or running commands. Closing the panel stops listening. |
| Active | Uses actual levels and runs commands. Gestures continue with the panel closed. |
| Off | Stops gesture detection. |

Right-click the menu bar icon to stop, resume or quit. Hover over it to see the current profile.

## Cursor and click protection

Protection starts on the first eligible touch, before the movement threshold. Kenar holds the pointer at its starting position and blocks new button presses with their matching drags and releases. An existing drag continues. By default, a second finger or a swipe away from the edge cancels the gesture. An external mouse shares the system pointer and may be affected during the hold.

Lifting your finger releases the pointer immediately. After a recognised swipe or an assigned corner touch, Kenar blocks delayed clicks for another 60 ms. A new centre touch ends that interval. If touch data stops arriving, the hold expires after 125 ms.

When macOS allows it, Kenar temporarily disconnects pointer motion from the device. It corrects drift on each touch sample and on a separate timer that runs about every 4 ms. The panel reports peak movement in screen points, sample count and blocked presses. Brief movement between checks can go undetected. Only the latest summary stays in memory.

**If gestures stop working**, check Accessibility and the shield first. With protection enabled, physical gestures wait for permission and a working event filter. Moving or rebuilding a locally signed copy may require renewed permission. If the switch is on but Kenar still reports missing access after a restart, remove the old Kenar entry and grant access to the current copy.

Turning protection off under **Settings → General** leaves only level adjustments available. The pointer can move and clicks can reach other apps. Corner actions and commands require protection.

## Smart Timeline

Connect the browser you use, then choose **Active** and bring the video tab to the front. Keep cursor and click protection on. Pausing gestures or selecting **Off** stops video control. The demo in **Video** works without a browser connection.

**Wait for Kenar’s menu bar icon to change from a trackpad to a play symbol before swiping.** Hover over it to confirm the active edge. Smart Timeline temporarily uses the **Bottom** edge, or **Top** if you select it in **Video**. Your saved profiles stay intact. If the play symbol is missing, avoid swiping. The usual assignment, such as **Clipboard**, may run instead.

### Connect Safari

1. Open a regular Safari tab with a YouTube video or a recorded lecture. Leave Safari running.
2. In **Safari → Settings → Advanced**, enable **Show features for web developers** if the Developer tab is hidden. In **Safari → Settings → Developer**, enable **Allow JavaScript from Apple Events**. Leave **Allow Remote Automation** off.
3. In Kenar, choose **Video → Safari → Connect Safari**. Approve the macOS request to control Safari. If you previously declined, check **System Settings → Privacy & Security → Automation → Kenar → Safari**.
4. Return to the video. With **Active** and protection enabled, Kenar runs a small bundled script about every 520 ms while Safari is frontmost. It looks for a visible video in the active tab, including accessible frames from the same origin.

**Safari’s JavaScript setting applies browser-wide.** Other apps you have authorised to automate Safari can also run scripts in webpages. To stop Kenar’s checks, disconnect Safari in **Video**. You can then turn the JavaScript setting off and revoke Kenar’s Automation access. See [Apple’s Developer settings guide](https://developer.apple.com/documentation/safari-developer-tools/developer-settings).

### Connect Chrome (optional)

1. Choose **Video → Chrome → Prepare extension**. Kenar copies the local extension to `~/Library/Application Support/Kenar/Timeline`, registers a Native Messaging host for this extension and reveals the folder in Finder.
2. Open `chrome://extensions` in Chrome. Enable **Developer mode**, choose **Load unpacked** and select that **Timeline** folder. Use **⌘⇧G** in the folder picker to paste the path.
3. Reload any open YouTube tabs. The extension runs automatically on YouTube and its privacy-enhanced embeds. On another lecture site, click **Kenar · Smart Timeline** in Chrome’s Extensions menu to grant access to that tab. Repeat after navigating to a different site.

Chrome needs no browser-wide JavaScript permission for Apple Events. If you move Kenar or update the extension, prepare it again, reload the extension in Chrome and refresh the video page. To stop using it, disconnect Chrome in **Video** and disable or remove the extension in Chrome.

### Control playback

| Gesture | Result |
| --- | --- |
| Slide right or left | Seek forward or back, including while paused. Slow, medium and fast swipes move 1, 5 and 10 seconds per step respectively. |
| Hold still in either corner of the selected edge for 0.45 seconds | Play at 2× while held. Start playback first. Lift to restore the previous speed. |
| Double-tap a corner | Run the existing corner shortcut. |

The hold uses the full corner size from Settings. The wider corner area does not extend the swipe band. At normal sensitivity each step takes about 5% of the trackpad width. The selected edge’s sensitivity and reversed direction still apply. Precision mode reduces movement to a quarter of its usual effect. The net change per swipe is limited to 120 seconds in either direction, within the player’s seekable range.

Use one clearly visible, on-demand HTML5 video. Live streams, ads, hidden players and pages with several competing videos can be unavailable. If an embedded lecture is missed, open the player directly in its own tab. Safari cannot inspect cross-origin frames, and Chrome’s temporary tab access may exclude them. Some sites override playback speed or restrict seeking. These gestures control supported browser videos only.

## Experimental Scale

Open **Scale** in **Practice** or **Active** with Accessibility permission and cursor and click protection enabled. Scale requires a built-in Force Touch trackpad. Opening the sheet pauses all normal Kenar gestures until you close it.

**Use only small, clean, light, dry objects with no sharp edges.** Kenar provides no load rating or accuracy guarantee. This experiment is unsuitable for laboratory measurements. Keep samples, liquids, chemicals and heavy objects off the trackpad. Use a calibrated balance for critical work.

### Object (default)

1. Clear the trackpad, select **Start** and lift both hands. Wait for **Place the item**.
2. Gently place one item in the centre and let go. If the trackpad detects a touch, Kenar discards the current readings. Clear the surface and wait for the prompt again.
3. After 1.5 seconds of stable readings, Kenar stops measuring and holds the result in raw sensor units.

For approximate grams, first measure an object of known mass. Once its raw result appears, enter its mass in grams and choose **Set reference**. Subsequent measurements use a single proportional conversion through zero and round to whole grams. **Reset** clears the reference.

Object mode uses a separate, private force-centroid signal. Its availability has been checked only on Apple silicon running macOS 26.5. Some objects may never produce a sustained signal. Kenar leaves the reading unavailable if the signal is missing and never reports that as 0 g.

### Fingertip

1. Clear the trackpad and select **Start** for a session of up to 60 seconds.
2. Rest one fingertip lightly on the surface until **Ready** appears. To reset the baseline, remove the object, keep your fingertip in place and press **T** for **Tare**.
3. Place the item beside your fingertip. Keep your finger still and maintain the same light pressure. Even a small change can alter the uncalibrated estimate in grams.
4. Remove the item **before lifting your finger**. A stable result remains visible after you lift.

In either mode, press **Esc** to stop measuring. Choose **Done** to close the sheet and restore normal gesture handling. Closing the sheet clears the result and reference. Kenar saves no raw sensor data.

## Application profiles

With **Automatic switching** on, **Active** follows the frontmost app. Apps without a profile use **Shared layout**. Opening Kenar keeps the last external app visible in the panel. Switching apps cancels a gesture in progress. Lift your finger before starting another.

On first setup, Kenar checks for four starter apps. It creates profiles for installed apps only if protection is on, at least one gesture is enabled and the shared top edge is free. Each profile copies the shared layout and changes just the top edge.

| Application | Swipe right | Swipe left |
| --- | --- | --- |
| Google Chrome | Next tab | Previous tab |
| Spotify | Next track | Previous track |
| Visual Studio Code | Next open editor | Previous open editor |
| Preview | Page down | Page up |

Use **Profiles → Add starter profiles** to add missing profiles later. Put the commands on the top edge, bottom edge or lower corners, or copy the shared layout unchanged. The lower left corner goes back and the lower right goes forward. Existing profiles and the shared layout stay intact. Deleted profiles stay deleted on relaunch.

- **Add an app.** In **Profiles → Add application**, select a running app or choose one from disk without launching it. Start with a copy of the shared layout, a template for browsing, music, coding or reading, or a disabled profile.
- **Edit a layout.** Click the app name in **Profiles**. The editor stays on that profile even if focus changes. Each profile keeps its own edge and corner assignments, width, sensitivity, directions, corner size and timing. Later shared edits leave those settings intact.
- **Try a profile.** In **Practice**, select the profile and go back to the main panel. The preview stays pinned until you click the return arrow or change modes.
- **Exclude an app.** Turn off its profile switch to stop gestures in that app. Deleting its profile restores the shared layout. Turning off **Automatic switching** temporarily bypasses all profiles, including exclusions.
- **Reset a profile.** Copy the shared layout into the selected profile to replace its edge and corner settings. Its enabled state stays the same.

Mode, pointer protection, the on-screen indicator, the saved layout and preferences under **Gestures** and **Devices** apply across apps.

## Settings

### Side swipes

Choose the finger count for the left and right trackpad edges in **Settings → Gestures → Side swipes**.

| Mode | Side edge controls |
| --- | --- |
| One finger (default) | Use one finger. Two fingers scroll normally. |
| Two fingers | Slide two fingers together. A single finger leaves the pointer free. |
| Both | Either a one-finger or a stacked two-finger swipe works. |

For a two-finger swipe, enable pointer protection, then place one finger above the other inside the same side strip. Slide both together up or down. Lift both before the next gesture. The midpoint sets the swipe start area. The selected mode applies across profiles and preserves each profile’s width, direction, sensitivity and actions.

Top and bottom swipes, corner taps, Magic Mouse and Scale keep their existing behavior. Two-finger recognition depends on the private macOS trackpad contact layout. Choose **One finger** to disable it.

### General

Set the base width of all four edges in the selected layout from 2% to 10% of the surface. Reduce it if you trigger gestures accidentally. A swipe starting in the centre and moving to an edge does not adjust a level.

When the right edge controls volume, it has a small extra margin outside the top and bottom assignments. With the default 4.5% width you can start within the outer 6% and continue within 10.5%. A brief drift into the next 2% pauses changes for up to 50 ms. Coming back in time resumes from your new finger position without jumping. Going farther inward, adding a finger or changing contacts cancels the gesture. Check **Settings → Edges → Right** for the start width in your layout.

| Layout | Brightness | Volume | Sensitivity | Width |
| --- | --- | --- | --- | --- |
| Standard | Left | Right | 1.0× | 4.5% |
| Left-handed | Right | Left | 1.0× | 4.5% |
| Fine | Left | Right | 0.6× | 3.5% |
| Horizontal | Bottom | Top | 1.0× | 4.5% |
| Four edges | Left | Right | 1.0× | 3% |

**Four edges** adds keyboard backlight at the top and text rewriting at the bottom. The default shared layout leaves both horizontal edges and all corners unassigned.

Kenar saves changes automatically and keeps earlier settings on upgrade. Before trying a preset, save a personal copy. The single saved layout restores edge functions, directions, sensitivity and width. It leaves corners and protection unchanged. Resetting the shared layout also resets gesture and device preferences and re-enables protection and indicators. App profiles and your saved copy survive.

### Edges

Choose a physical edge, then a function. **Off** clears the assignment. Reverse direction or adjust sensitivity from 0.4× to 2.0× per edge. If volume changes too quickly, try 0.6× on the right. Where two edges meet, the first clear movement selects the axis.

| Function | Up or right | Down or left |
| --- | --- | --- |
| Display brightness | Brighter | Dimmer |
| Volume | Louder | Quieter |
| Keyboard backlight | Brighter | Dimmer |
| Microphone | Unmute | Mute |
| Clipboard | Copy | Paste |
| Media | Next track | Previous track |
| Rewrite selection | Shorten | Make formal |
| Window, horizontal | Right half | Left half |
| Window, vertical | Top half | Bottom half |
| Two windows, side by side | Front window on right | Front window on left |
| Two windows, stacked | Front window above | Front window below |
| Tabs | Next tab | Previous tab |
| Pages | Page down | Page up |
| Editors | Next editor | Previous editor |
| Zoom | Zoom in | Zoom out |

The first three functions adjust continuously. For commands, travel at least 10% of the surface along the chosen axis. Reverse by another 10% to trigger the opposite microphone, clipboard, media or navigation command. Window and rewrite actions fire once per swipe.

### Corners

Choose a corner and an action. Double-tap the same corner lightly with one finger. The command fires on the second lift. Dragging, swiping, holding or adding a finger cancels the double-tap. **Off** clears that corner.

**Set up all corners** replaces four assignments after confirmation. The top left opens screenshot tools, top right toggles playback, bottom left returns to the previous app and bottom right toggles sound mute.

Corner size ranges from 5% to 14% along each axis and defaults to 8%. Linking it to edge width adds five percentage points within those limits. The interval from the first lift to the second touch is adjustable from 180 to 500 ms and defaults to 320 ms.

Other actions include opening Kenar, showing a level, launching an app, running an Apple Shortcut, toggling Night Shift, arranging windows and using navigation or text commands. To resume paused gestures, double-tap the pause corner again or use the menu bar.

### Gestures

- Restrict starts on the left and right edges to the upper or lower 25%, 50% or 75%, or use the full edge. Requiring **Fn** or **Control** for swipes leaves double-taps unchanged.
- Enable precision for quarter-speed level changes, or hold **Shift + Option** during a slide.
- **Haptic feedback** is on by default. In **Active** and **Practice**, the first change in the displayed percentage gives a light tick. Continue sliding for another tick about every five percentage points. Levels still change smoothly. Fast swipes skip ticks to keep them at least 90 ms apart. Holding at a limit produces no further ticks. The same switch controls command and corner feedback.
- Use a compatible Force Touch trackpad with haptic feedback enabled in macOS. The system controls the physical strength and may suppress feedback. The on-screen sliders in **Practice** use the same tick spacing.
- Choose the macOS or Kenar indicator for brightness and volume. **General** controls indicator visibility independently of haptics.

### Devices

Enable Magic Trackpad and Magic Mouse separately. The built-in trackpad remains available. Kenar uses one device of each type and keeps simultaneous touches on different surfaces separate. With Magic Mouse connected and enabled, protected swipes also suppress scroll events. Refresh to rescan connections.

The microphone action toggles mute on the default input without changing gain. An optional menu bar marker shows when that input is muted and in use. Conferencing apps may use another input or their own mute state. The marker cannot confirm privacy.

## Command behaviour and limits

- **Navigation and clipboard.** Kenar sends shortcuts to the frontmost process. Tabs use Control–Tab and Control–Shift–Tab, editors use ⌘⌥→ and ⌘⌥←, pages use Page Down and Page Up, zoom uses ⌘= and ⌘−, and copy and paste use ⌘C and ⌘V. Custom shortcuts and keyboard layouts can change the result. In a continuous PDF view, Page Down may advance one screen.
- **Media.** macOS chooses the player, even under the Spotify profile. The indicator confirms that Kenar sent the key event. Playback depends on the player.
- **Apps and Shortcuts.** Choose a local Mac app. Kenar checks the saved path and bundle identifier each time. Reselect moved apps. Gestures pause while the chooser is open. Enter the exact name of a trusted Apple Shortcut. Its actions can start immediately, and Kenar cannot verify completion.
- **Rewrite.** Requires macOS 26 with Apple Intelligence ready. Select up to 2,000 characters in an editable field. **Active** replaces the selection directly after rechecking the app, field, range and text. Secure fields and some web editors are unsupported. Review names and numbers carefully.
- **Windows.** Use a normal, resizable window. Tile, centre, maximise, restore or move it to the next display. Displays cycle from left to right, then top to bottom for vertically aligned screens. Maximising respects the menu bar and Dock. Tiling can exit full screen. Pairs use a second window from the same app first, then the previous app. Kenar remembers the original size and position of up to 16 windows per session. Display changes, other Spaces and dialogs can limit placement.
- **Levels.** Kenar controls the built-in display and the current adjustable audio output. Brightness stops at 5% and a downward swipe leaves an already dimmer screen alone. A volume slide preserves mute and stops if the output changes. While sliding, Kenar sends the latest level to the audio device up to 60 times a second and refreshes the volume overlay up to 30 times a second. Lifting finishes the last adjustment. Video detection changes leave an ongoing volume or brightness slide alone. Some digital outputs have fixed levels.

## Privacy and compatibility

Preferences stay on this Mac. Profiles store app names and bundle identifiers. App-launch actions store the local path and bundle identifier. Kenar keeps no app usage or touch history. It checks modifier keys and filters pointer events without reading typed text, clipboard contents or microphone audio. Window commands inspect geometry and state without storing titles or contents. An explicit rewrite sends only the selected text to Apple's on-device model.

Smart Timeline checks video visibility and playback state inside the browser. Page addresses and media sources stay in the page or extension’s memory for matching the current video. Kenar does not save them or receive page text, titles, video content or browsing history. The browser integrations exchange temporary identifiers, playback commands and status locally. Safari uses Apple Events. Chrome uses [Native Messaging](https://developer.chrome.com/docs/extensions/develop/concepts/native-messaging) and a per-user Unix socket. Neither integration opens a web server.

Kenar makes no network requests. Websites, apps and shortcuts can use their own permissions and network connections. Seeking may cause the player to fetch another part of the video.

This Apple silicon build targets macOS 14 and later and was developed on macOS 26.5. It is ad hoc signed for local development and has no Developer ID signature or Apple notarisation. If macOS blocks a downloaded copy, build from source. External display brightness and launch at login are unsupported. MultitouchSupport, CoreBrightness, OSD and DisplayServices are private macOS interfaces. System updates may change them. Controls stop when their required hardware or interfaces are unavailable.

## Build and test

For all features, use Swift 6 and Xcode Command Line Tools with the macOS 26 SDK. The project downloads no external packages. From the extracted Kenar directory, run the following commands.

```sh
./Scripts/build.sh
open build/Kenar.app
```

The script runs tests, creates the icon and app bundle, and verifies the local signature. Open `Package.swift` in Xcode to inspect the sources. Use the script to produce the menu bar app.

To run just the tests, use `./Scripts/build.sh test`. With Node.js installed, you can run the web controller checks separately. They use simulated browsers, videos and clocks.

```sh
node --test Tests/TimelineWeb/*.js
```

After a full build, check hardware access with the diagnostic command.

```sh
./build/Kenar.app/Contents/MacOS/Kenar --diagnose
```

Diagnostics briefly open the touch stream and check whether volume and brightness can be read. They leave system levels unchanged. Restricted terminals and sessions without a desktop may report missing devices.

The Swift and C suites cover settings migration, profile switching, queued touches, gesture thresholds, pointer recovery, command targets and device selection. Physical pointer behaviour, external devices, multiple displays and model output need separate checks. In **Practice**, try each edge and verify that centre starts are ignored. Then repeat the volume test in **Active**.

### Source guide

- `Sources/EdgeCore` contains gesture recognition, thresholds, window geometry and level limits.
- `Sources/KenarDevice` connects touch input and display brightness to macOS through C.
- `Sources/Kenar` contains the SwiftUI panel, AppKit menu bar, audio controls, commands and indicators.
- `Resources/SafariVideo.js` and `Resources/Timeline` contain the Safari controller and Chrome extension.
- `Tests` contains the Swift, C and JavaScript checks.

The touch implementation references the [TrackMagic header](https://github.com/calftrail/TrackMagic/blob/master/MultitouchSupport.h) and [Remotastic field definitions](https://github.com/lauschue/Remotastic/blob/main/MultitouchSupport.h). Both are development references only.
