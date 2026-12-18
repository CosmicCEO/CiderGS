# CiderGS

**Version 1.0.1**, based on KEGS 1.38.

A native Apple Silicon fork of [KEGS](https://kegs.sourceforge.net/) 1.38, the Apple IIgs emulator by Kent Dickey.

The emulation core is unchanged KEGS. The Mac front end is rewritten around Metal, a dedicated emulator thread, Swift 6, GameController, and a native settings window with drag-and-drop disk mounting.

- Requires macOS 14 or later and Xcode with Swift 6. Builds arm64 only.
- License: GPL-3.0, same as KEGS (`doc/COPYING.txt`). KEGS is copyright Kent Dickey; this fork keeps his notices.
- Base: the untouched KEGS 1.38 import is tagged `kegs-1.38` on the `upstream` branch. Everything on `main` after it is this fork.

## Build and run

```bash
xcodebuild -project CiderGS.xcodeproj -scheme CiderGS -configuration Release build
```

The app is `CiderGS.app`, ad-hoc signed with the hardened runtime and not notarized. If Gatekeeper blocks the first launch, right-click the app and choose Open.

**ROM:** no ROM is included or downloaded. Supply your own Apple IIgs ROM 01 or ROM 03 file and place it where KEGS looks for it (see `doc/README.ROM.files.txt`). ROM files are in `.gitignore`.

**Disks:** drop disk images on the emulator window or the Dock icon, open them from the Finder, or use `CiderGS > Settings…`. KEGS's own F4 configuration panel still works. The `-s5d1 <path>` style command-line options still work.

## What this fork changes

### 1. Xcode project
`CiderGS.xcodeproj` builds the app directly, so the upstream `Makefile` and `comp_swift` script (which hardcode an Xcode install path) are not needed. One target, `CiderGS`; arm64; macOS 14 deployment target; Swift 6 language mode; C compiled with `-O2` in Release; icon copied from `lib/kegsicon.icns` by a run-script phase. `LSMinimumSystemVersion` in `Info.plist` is 14.0 to match.

### 2. Metal renderer (`MetalRenderer.swift`, `Shaders.metal`)
`MainView` is now an `MTKView` instead of drawing through a `CGContext`. `video.c` still fills the same RGBX pixel buffer; each frame is copied into one of three shared `rgba8Unorm` textures, guarded by a semaphore, so the GPU never reads a texture that is being rewritten. A fullscreen-triangle vertex shader and a sharp-bilinear fragment shader scale the image: pixels stay crisp at non-integer scales and in full screen. Textures are recreated when the Apple II frame size changes (for example when status lines are toggled).

### 3. Emulator on its own thread (`EmuThread.swift`)
The KEGS core is not thread-safe, so exactly one thread now calls into it after startup.
- `EmuThread` runs `run_16ms()` in a loop at user-interactive QoS. `run_16ms()` paces itself with its own sleep, so that sleep no longer blocks the UI thread, and emulation keeps running during menu tracking and window resizes (the old main-thread timer did not).
- The UI never calls the core directly. Keyboard, mouse, focus, window moves and resizes, paste, text-screen copy, config and reset actions are posted as closures to the emulator thread, which runs them just before the next tick.
- Mouse handling (scaling, hide/warp-pointer decisions) runs on the emulator thread; the result comes back to the main thread to hide or warp the host cursor.
- After each tick the emulator thread converts any changed pixels into a lock-guarded `FrameBuffer` and sends a small per-window state (active, size, frame changed, copy text) to the main thread, which opens, closes, and resizes windows from it. The debugger window works through the same path.

### 4. Display-link frame pacing
The `MTKView` draws on every display refresh. `FrameBuffer.dirty` marks new emulator output; a refresh with nothing new does no GPU work, unless the drawable was resized and needs refilling. Presentation is aligned to the display refresh, and idle CPU stays low. The emulator still paces itself at its own ~61 Hz rate, so on a 60 Hz display an occasional frame is repeated or dropped.

### 5. Swift 6 and strict concurrency
The whole target builds in Swift 6 language mode with no Swift warnings. `Window_info` is split into `Win_emu` (emulator thread: core reads, frame buffer) and a `@MainActor` UI half. `EmuThread` and `FrameBuffer` are `Sendable` by lock discipline; core image pointers cross threads in a small `KPtr` wrapper. `@NSApplicationMain` became `@main`.

### 6. GameController (`GameInput.swift`)
The IOKit HID joystick code is gone, including its main-thread writes to core globals. The first connected controller drives Apple II paddles 0 and 1 (left stick, or d-pad if the stick is centered) and buttons 0 and 1 (A or right trigger, B or left trigger). Values reach the core through the existing `joystick_callback_*()` routines on the emulator thread. Connect and disconnect are handled, including handing over to another controller. Select "Native Joystick 1" in the F4 joystick configuration to use it.

### 7. Settings window and disk mounting (`SettingsWindow.swift`, `Disks.swift`)
- `CiderGS > Settings…` (Cmd-,) is a SwiftUI window with CPU speed, ZipGS speed, a status-lines switch, and the S5/S6/S7 drives with Choose… and Eject. It refreshes once a second from the core, so disks mounted from the F4 panel show up too.
- Dropping image files on the emulator window, dropping them on the Dock icon, or opening them from the Finder mounts them. `Info.plist` declares document types for `dsk do po 2mg 2img hdv woz nib gz zip`.
- The drive is chosen from what the image holds (`DiskKind.swift`): 5.25" sizes (up to ~300 KB: 140 KB `.dsk/.do/.po`, `.nib`, `.d13`) go to S6; 800 KB and 400 KB images go to the 3.5" slot S5; anything else, such as a 1.44 MB or 1600 KB image or a larger `.hdv`/`.2mg`, goes to a SmartPort hard-disk slot S7. 2IMG headers are read (block count or data length), WOZ files use their disk-type field, and `.gz` and `.zip` use the unpacked size. The first empty drive in the slot is used, otherwise drive 1 is replaced. `tests/disk_kind/main.swift` checks the rules, and CI runs it.
- The core is reached through four small accessors added to `config.c` (`cfg_get_setting`, `cfg_set_setting`, `cfg_mounted_disk_path`, `cfg_eject_disk`), which also mark the config for auto-update.

### 8. Hard Reset
`CiderGS > Hard Reset` power-cycles the emulated machine: `do_hard_reset()` (in `sim65816.c`) clears all RAM, leaves the battery-backed BRAM alone, sets the ROM 03 power-on bit, and runs the normal reset, so the ROM cold-boots. It has no keyboard shortcut, to avoid accidental use.

### 9. C-side cleanups
- All 10 `-Wshorten-64-to-32` warnings fixed with explicit casts (`config.c`, `dyna_type.c`, `engine_c.c`, `scc_unixdriver.c`, `unshk.c`, `woz.c`, `joystick_driver.c`).
- The Mac IOKit HID block in `joystick_driver.c` is removed; the Mac build uses the generic callback joystick routines.

## Files added or heavily changed

| File | Purpose |
| --- | --- |
| `CiderGS.xcodeproj/` | Xcode project |
| `src/MetalRenderer.swift`, `src/Shaders.metal` | Metal drawing and scaling |
| `src/EmuThread.swift` | Emulator thread, work queue, `FrameBuffer`, `KPtr` |
| `src/AppDelegate.swift` | App start-up, windows, menus, per-window state |
| `src/MainView.swift` | Metal view, input, drag-and-drop target |
| `src/GameInput.swift` | GameController input |
| `src/SettingsWindow.swift`, `src/Disks.swift` | Settings window, disk mounting |
| `src/config.c`, `src/sim65816.c`, `src/protos_base.h` | Accessors, `do_hard_reset`, prototypes |

## Status

Verified: the app builds clean in Release; ROM 03 boots; System 6.0.4 and the bundled demo boot and render; mouse, keyboard, F4 configuration panel, full screen, status-line toggle and resize, Settings window (speed, status lines, eject), mounting by opening a file from the Finder, and Hard Reset (cold boot after reset).

Not verified: sound output, the debugger window, copy and paste of the text screen, a physical game controller, the drag gesture itself (it shares the mounting code path that was tested), and the Choose… file dialog.

Not carried over from KEGS's other platform front ends or from GSport: ImageWriter printing, Uthernet networking, and the AppleTalk bridge. The serial-port code from KEGS is unchanged.

## Credits

KEGS: Kent Dickey, <https://kegs.sourceforge.net/>. This fork is not affiliated with or endorsed by him. See `doc/CHANGES.txt` and the other files in `doc/` for upstream documentation.
