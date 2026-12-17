// $KmKId: AppDelegate.swift,v 1.32 2024-09-15 13:55:35+00 kentd Exp $

//	Copyright 2019-2024 by Kent Dickey
//	This code is covered by the GNU GPL v3
//	See the file COPYING.txt or https://www.gnu.org/licenses/
//
// /Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/
//  Developer/SDKs/MacOSX.sdk/System/Library/Frameworks/CoreAudio.framework/
//  Versions/A/Headers

import Cocoa

let Context_draw = false
	// Default: use safe draw function.
	// If true, use NSGraphicsContext.current.data to try to write
	//  directly to screen memory (in a different ARGB format)

// What the emulator thread tells the UI thread about one window
struct Win_state {
	var active : Int32 = 0
	var a2_width = 0
	var a2_height = 0
	var x_xpos = 0
	var x_ypos = 0
	var x_width = 0
	var x_height = 0
	var frame_changed = false
	var copy_text : String? = nil
}

// Emulator-thread half of a window: everything here touches the core, so it is
//  only used on the emulator thread (read_state() also before it starts).
final class Win_emu: @unchecked Sendable {
	let kimage_ptr : UnsafeMutablePointer<Kimage>
	let frame = FrameBuffer()
	var last_active = Int32(-1)
	var last_a2_height = 0

	init(_ kimage_ptr: UnsafeMutablePointer<Kimage>) {
		self.kimage_ptr = kimage_ptr
	}

	func read_state() -> Win_state {
		let k = kimage_ptr
		var st = Win_state()
		st.active = video_get_active(k)
		st.a2_width = Int(video_get_a2_width(k))
		st.a2_height = Int(video_get_a2_height(k))
		st.x_xpos = Int(video_get_x_xpos(k))
		st.x_ypos = Int(video_get_x_ypos(k))
		st.x_width = Int(video_get_x_width(k))
		st.x_height = Int(video_get_x_height(k))
		return st
	}

	// After each run_16ms().  Copies any new Apple II pixels into frame;
	//  returns the state to send to the UI thread, or nil if nothing it
	//  cares about changed.
	func poll() -> Win_state? {
		var st = read_state()
		if(st.active != 0) {
			var rect = Change_rect(x:0, y:0, width:0, height:0)
			frame.lock.lock()
			if(frame.width != st.a2_width ||
					frame.height != st.a2_height) {
				frame.resize(width: st.a2_width,
							height: st.a2_height)
			}
			for i in 0...MAX_CHANGE_RECTS {
				let valid = video_out_data(frame.pixels,
					kimage_ptr, Int32(frame.width), &rect,
					Int32(i))
				if(valid == 0) {
					break
				}
				st.frame_changed = true
				frame.dirty = true
			}
			frame.lock.unlock()
			if(adb_get_copy_requested() != 0),
					let cstr = cfg_text_screen_str() {
				st.copy_text = String(cString: cstr)
			}
		}
		let changed = st.frame_changed || (st.copy_text != nil) ||
			(st.active != last_active) ||
			(st.a2_height != last_a2_height)
		last_active = st.active
		last_a2_height = st.a2_height
		return changed ? st : nil
	}
}

@MainActor
class Window_info {
	var x_win : NSWindow? = nil
	var mac_view : MainView? = nil
	var emu : Win_emu! = nil
	var title : String = ""
	var app_delegate : AppDelegate! = nil
	var mac_a2_height : Int = 0
	var user_closed = false

	var kimage_ptr : UnsafeMutablePointer<Kimage> { emu.kimage_ptr }

	func set_kimage(_ kimage_ptr : UnsafeMutablePointer<Kimage>!,
				title: String, delegate: AppDelegate!) {
		self.emu = Win_emu(kimage_ptr)
		self.title = title
		self.app_delegate = delegate
	}

	func create_window(_ st: Win_state) {
		let k = kimage_ptr
		let width = st.x_width
		let height = st.x_height
		let windowRect = NSRect(x: st.x_xpos, y: st.x_ypos, width: width,
							height: height)
		var window : NSWindow!
		var view : MainView!
		let style : NSWindow.StyleMask = [.titled, .closable,
								.resizable]

		window = NSWindow(contentRect: windowRect,
			styleMask: style,
			backing: .buffered, defer: false)

		let viewRect = NSRect(x: 0, y: 0, width: windowRect.size.width,
						height: windowRect.size.height)
		print("About to init MainView");
		view = MainView(frame: viewRect)
		print("About to set kimage_ptr");
		view.kimage_ptr = kimage_ptr;
		view.fb = emu.frame
		print("About to call initialize");
		view.initialize()
		view.closed = false 

		window.delegate = app_delegate
		window.contentView = view
		window.makeKeyAndOrderFront(app_delegate)
		window.acceptsMouseMovedEvents = true
		window.title = title
		window.showsToolbarButton = true
		window.contentAspectRatio = NSSize(width: width, height: height)

		EmuThread.shared.post(k) { k in
			video_set_active(k, Int32(1))
			video_update_scale(k, Int32(width), Int32(height),
									Int32(1))
		}

		x_win = window
		mac_view = view
		mac_a2_height = height;
		window.makeKey()
	}

	// UI thread: act on a state from emu_poll()
	func apply(_ st: Win_state) {
		if(st.active == 0) {
			user_closed = false
		}
		if let view = mac_view {
			if(st.a2_height != mac_a2_height) {
				mac_resize_window(st)
			}
			if(st.active == 0 && !view.closed) {
				print("a2_active 0 on \(title), calling close")
				x_win!.orderOut(x_win)
				view.closed = true
			} else if(st.active != 0 && view.closed &&
							!user_closed) {
				print("Opening closed window \(title)")
				view.closed = false
				x_win!.orderFront(x_win)
				x_win!.makeKey()		// Move to front
			}
			if(st.active != 0 && !view.closed) {
				if let text = st.copy_text {
					view.put_clipboard(text)
				}
			}
		} else if(st.active != 0) {
			print("Opening window \(title)")
			create_window(st)
		}
	}

	// User clicked the close box on a non-main window
	func user_close() {
		let k = kimage_ptr
		EmuThread.shared.post(k) { k in video_set_active(k, Int32(0)) }
		if let view = mac_view, !view.closed {
			x_win!.orderOut(x_win)
			view.closed = true
			user_closed = true	// Ignore states already in flight
		}
	}

	func mac_resize_window(_ st: Win_state) {
		let k = kimage_ptr
		let a2_height = st.a2_height
		let a2_width = st.a2_width
		let ratio = CGFloat(a2_height) / CGFloat(a2_width)

		let cur_width = x_win!.frame.size.width
		let new_height = cur_width * ratio	// CGFloat
		var newframe = x_win!.frame		// NSRect
		mac_a2_height = a2_height
		newframe.size.height = new_height
		x_win!.contentAspectRatio = NSSize(width: a2_width,
							height: a2_height)
		x_win!.setFrame(newframe, display: true, animate: true)
		mac_view!.initialize()
		let wf = x_win!.frame
		EmuThread.shared.post(k) { k in
			video_update_scale(k, Int32(wf.width),
						Int32(wf.height), 0)
			video_update_xpos_ypos(k, Int32(wf.origin.x),
						Int32(wf.origin.y))
		}
	}

	func update_window_size(width: Int, height: Int) {
		let k = kimage_ptr
		EmuThread.shared.post(k) { k in
			video_update_scale(k, Int32(width), Int32(height), 0);
		}
	}
}

@main
@MainActor
class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {

	var mainwin_info = Window_info();
	var debugwin_info = Window_info();
	let game_input = GameInput()

	func find_win_info(_ window: NSWindow) -> Window_info {
		if(mainwin_info.x_win == window) {
			return mainwin_info
		}
		return debugwin_info
	}
	// Power-cycle the emulated Apple IIgs
	@objc func menu_hard_reset(_:AnyObject) {
		EmuThread.shared.post { do_hard_reset() }
	}
	@objc func show_settings(_:AnyObject) {
		SettingsWindow.shared.show()
	}
	// Disk images dropped on the Dock icon or opened from the Finder
	func application(_ application: NSApplication, open urls: [URL]) {
		Disks.mount(paths: urls.map { $0.path })
	}
	@objc func do_about(_:AnyObject) {
		print("About")
		if let ver_str = Bundle.main.infoDictionary?[
				"CFBundleShortVersionString"] as? String {
			NSApplication.shared.orderFrontStandardAboutPanel(
				options: [.applicationVersion: "\(ver_str) (KEGS 1.38)",
					.version: "", .applicationName: "CiderGS"])
		}
	}
	func applicationDidFinishLaunching(_ aNotification: Notification) {
		// This is your first real entry point into the app
		print("start!")
		set_menu_for_kegs()
		main_init()
	}

	func applicationWillTerminate(_ aNotification: Notification) {
		// Insert code here to tear down your application
	}

	func applicationShouldTerminateAfterLastWindowClosed(
				_ theApplication: NSApplication) -> Bool {
		// Application will close if main window is closed
		return true
	}
	func windowDidBecomeKey(_ notification: Notification) {
		if let w = notification.object as? NSWindow {
			if(w == mainwin_info.x_win) {
				EmuThread.shared.post { adb_mainwin_focus(Int32(1)) }
				//print("Main window became KEY")
			}
		}
		//print("DidbecomeKey")
		// If window focus is changing, turn off key repeat
		EmuThread.shared.post { adb_kbd_repeat_off() }
	}
	func windowDidResignKey(_ notification: Notification) {
		//print("DidResignKey")
		EmuThread.shared.post {
			adb_kbd_repeat_off()
			adb_mainwin_focus(Int32(0))
		}
		CGDisplayShowCursor(CGMainDisplayID())
	}
	func windowDidMove(_ notification: Notification) {
		//print("DidMove")
		if let w = notification.object as? NSWindow {
			let win_info = find_win_info(w)
			let k = win_info.kimage_ptr
			let origin = w.frame.origin
			EmuThread.shared.post(k) { k in
				video_update_xpos_ypos(k, Int32(origin.x),
							Int32(origin.y))
			}
		}
	}

	func windowWillResize(_ window: NSWindow, to frameSize: NSSize)
								-> NSSize {
		// print("WILL RESIZE app \(frameSize)")
		let width = Int(frameSize.width)
		let height = Int(frameSize.width)
		let win_info = find_win_info(window)
		win_info.update_window_size(width: width, height: height)
		return frameSize
	}
	func windowShouldClose(_ window: NSWindow) -> Bool {
		print("windowShouldClose")
		let win_info = find_win_info(window)
		if(mainwin_info.x_win == window) {
			// User has clicked the close box on the main emulator
			//  window.  Just exit the app
			NSApp.terminate(window)
			return true		// Let main window close
		} else {
			win_info.user_close()
			return false
		}
	}

	func set_menu_for_kegs() {
		let appname = "CiderGS"
		if let menu = NSApp.mainMenu {
			show_menu(menu, depth: 0)
			menu.removeAllItems()

			print("Installing my menu now")
			let kegs = NSMenu(title: appname)
			kegs.addItem(withTitle: "About \(appname)",
				action: #selector(AppDelegate.do_about(_:)),
				keyEquivalent: "")
			kegs.addItem(NSMenuItem.separator())
			kegs.addItem(withTitle: "Hard Reset",
				action: #selector(AppDelegate.menu_hard_reset(_:)),
				keyEquivalent: "")
			kegs.addItem(withTitle: "Settings…",
				action: #selector(AppDelegate.show_settings(_:)),
				keyEquivalent: ",")
			kegs.addItem(NSMenuItem.separator())
			let quit_item = NSMenuItem(title: "Quit \(appname)",
				action: #selector(NSApplication.terminate(_:)),
				keyEquivalent: "q")
			quit_item.keyEquivalentModifierMask = [.option,
								.command ]
			kegs.addItem(quit_item)
			let kegs_item = NSMenuItem()
			kegs_item.title = appname
			kegs_item.submenu = kegs
			menu.addItem(kegs_item)

			// First menu of "Kegs" now done.  Add "Edit" menu
			let edit = NSMenu(title: "Edit")
			edit.addItem(withTitle: "Copy Text Screen",
				action: #selector(MainView.do_copy_text(_:)),
				keyEquivalent: "")
			edit.addItem(NSMenuItem.separator())
			edit.addItem(withTitle: "Paste",
				action: #selector(MainView.do_paste(_:)),
				keyEquivalent: "")
			let edit_item = NSMenuItem()
			edit_item.title = "Edit"
			edit_item.submenu = edit
			menu.addItem(edit_item)

			// Edit menu of "Kegs" now done.  Add "Config" menu
			let config = NSMenu(title: "Config")
			config.addItem(withTitle: "Configuration  F4",
				action: #selector(MainView.do_config(_:)),
				keyEquivalent: "")
			let config_item = NSMenuItem()
			config_item.title = "Config"
			config_item.submenu = config
			menu.addItem(config_item)
		
			show_menu(menu, depth: 0)
		}
	}

	func show_menu(_ menu: NSMenu, depth: Int) {
		if(depth >= -10) {
			return	// HACK: remove to see debug output!
		}
		print("menu at depth \(depth): \(menu.title)")
		if(depth > 5) {		// Prevent infinite recursion
			return
		}
		for menuit in menu.items {
			print("menuit: depth:\(depth) \(menuit.title)")
			print("  keyeq:\(menuit.keyEquivalent)")
			print("  modifiers:\(menuit.keyEquivalentModifierMask)")
			print("  isSeparator:\(menuit.isSeparatorItem)")
			if let sub = menuit.submenu {
				show_menu(sub, depth: depth+1)
			}
		}
	}

	var mainWindow : NSWindow!
	var mainwin_view : MainView!
    
	func main_init() {
		var kimage_ptr : UnsafeMutablePointer<Kimage>!
		var rect = NSRect.zero

		let argc = CommandLine.argc
		let argv = CommandLine.unsafeArgv
		parse_argv(argc, argv, 3);

		rect.size.width = 2560
		rect.size.height = 1440
		if let screen = NSScreen.main {
			rect = screen.frame
		}
		kegs_init(24, Int32(rect.size.width), Int32(rect.size.height),
						Int32(1))
		if(Context_draw) {
			video_set_blue_mask(UInt32(0x0000ff))
			video_set_green_mask(UInt32(0x00ff00))
			video_set_red_mask(UInt32(0xff0000))
		} else {
			video_set_red_mask(UInt32(0x0000ff))
			video_set_green_mask(UInt32(0x00ff00))
			video_set_blue_mask(UInt32(0xff0000))
		}
		video_set_palette()
		kimage_ptr = video_get_kimage(Int32(0))
		mainwin_info.set_kimage(kimage_ptr, title: "CiderGS",
							delegate: self)
		kimage_ptr = video_get_kimage(Int32(1))
		debugwin_info.set_kimage(kimage_ptr, title: "Debugger",
							delegate: self)

		mainwin_info.create_window(mainwin_info.emu.read_state())
		game_input.start()
		let wins = [mainwin_info, debugwin_info]
		let emus = wins.map { $0.emu! }
		EmuThread.shared.start {
			for (win, emu) in zip(wins, emus) {
				if let st = emu.poll() {
					DispatchQueue.main.async { win.apply(st) }
				}
			}
		}
	}

}

