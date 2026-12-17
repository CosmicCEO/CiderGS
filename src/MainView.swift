// $KmKId: MainView.swift,v 1.42 2024-09-15 13:55:35+00 kentd Exp $

//	Copyright 2019-2024 by Kent Dickey
//	This code is covered by the GNU GPL v3
//	See the file COPYING.txt or https://www.gnu.org/licenses/
//

import Cocoa
import CoreGraphics
import AudioToolbox
import MetalKit

class MainView: MTKView {

	var renderer : MetalRenderer?
	var fb = FrameBuffer()	// Replaced by the owning Window_info
	var current_flags : UInt = 0
	var mouse_moved : Bool = false
	var mac_warp_pointer : Int32 = 0
	var mac_hide_pointer : Int32 = 0
	var kimage_ptr : UnsafeMutablePointer<Kimage>!
	var closed : Bool = false

	let is_cmd = UInt(NSEvent.ModifierFlags.command.rawValue)
	let is_control = UInt(NSEvent.ModifierFlags.control.rawValue)
	let is_shift = NSEvent.ModifierFlags.shift.rawValue
	let is_capslock = NSEvent.ModifierFlags.capsLock.rawValue
	let is_option = NSEvent.ModifierFlags.option.rawValue


	override init(frame frameRect: NSRect, device: MTLDevice?) {
		super.init(frame: frameRect,
					device: device ?? MTLCreateSystemDefaultDevice())
		// Draw on every display refresh; draw() skips refreshes with no
		//  new emulator frame
		isPaused = false
		enableSetNeedsDisplay = false
		framebufferOnly = true
		clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
		renderer = MetalRenderer(view: self)
		registerForDraggedTypes([.fileURL])
	}

	convenience init(frame frameRect: NSRect) {
		self.init(frame: frameRect, device: nil)
	}

	required init(coder: NSCoder) {
		super.init(coder: coder)
	}

	// Dropping disk image files on the window mounts them
	override func draggingEntered(_ sender: NSDraggingInfo)
							-> NSDragOperation {
		return .copy
	}

	override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
		let urls = sender.draggingPasteboard.readObjects(
			forClasses: [NSURL.self],
			options: [.urlReadingFileURLsOnly: true]) as? [URL]
		guard let paths = urls?.map({ $0.path }), !paths.isEmpty else {
			return false
		}
		Disks.mount(paths: paths)
		return true
	}

	func windowDidResize(_ notification: Notification) {
		print("DID RESIZE")
	}
	// Run a core call on the emulator thread
	func emu(_ work: @escaping @Sendable (UnsafeMutablePointer<Kimage>) -> Void) {
		EmuThread.shared.post(kimage_ptr!, work)
	}

	override func performKeyEquivalent(with event: NSEvent) -> Bool {
		let keycode = event.keyCode
		let is_repeat = event.isARepeat
		let unicode_key = get_unicode_key_from_event(event)
		// print(".performKeyEquiv keycode: \(keycode), is_repeat: " +
		//					"\(is_repeat)")
		if(((current_flags & is_cmd) == 0) || is_repeat) {
			// If CMD isn't being held down, just ignore this
			return false
		}
		// Otherwise, manually do down, then up, for this key
		emu { k in
			adb_physical_key_update(k, Int32(keycode),
				UInt32(unicode_key), 0);
			adb_physical_key_update(k, Int32(keycode),
				UInt32(unicode_key), 1);
		}
		return true
	}

	override var acceptsFirstResponder: Bool {
		return true
	}

	func get_unicode_key_from_event(_ event: NSEvent) -> UInt32 {
		var unicode_key = UInt32(0);
		if let str = event.charactersIgnoringModifiers {
			//print(" keydown unmod str: \(str), " +
			//		"code:\(event.keyCode)")
			let arr_chars = Array(str.unicodeScalars)
			//print(" arr_chars: \(arr_chars)")
			if(arr_chars.count == 1) {
				unicode_key = UInt32(arr_chars[0]);
				//print("key1:\(unicode_key)")
			}
		}
		return unicode_key
	}
	override func keyDown(with event: NSEvent) {
		let keycode = event.keyCode
		let is_repeat = event.isARepeat;
		// print(".keyDown code: \(keycode), repeat: \(is_repeat)")
		//if let str = event.characters {
		//	print(" keydown str: \(str), code:\(keycode)")
		//}
		let unicode_key = get_unicode_key_from_event(event)
		if(is_repeat) {
			// If we do CMD-E, then we never get a down for the E,
			//  but we will get repeat events for that E.  Let's
			//  ignore those
			return
		}
		emu { k in
			adb_physical_key_update(k, Int32(keycode),
				UInt32(unicode_key), 0);
		}
	}

	override func keyUp(with event: NSEvent) {
		let keycode = event.keyCode
		// let is_repeat = event.isARepeat;
		// print(".keyUp code: \(keycode), repeat: \(is_repeat)")
		let unicode_key = get_unicode_key_from_event(event)
		emu { k in
			adb_physical_key_update(k, Int32(keycode),
				UInt32(unicode_key), 1);
		}
	}

	override func flagsChanged(with event: NSEvent) {
		let flags = event.modifierFlags.rawValue &
				(is_cmd | is_control | is_shift | is_capslock |
								is_option)
		var c025 = UInt32(0);
		if((flags & is_shift) != 0) {
			c025 |= 1;
		}
		if((flags & is_control) != 0) {
			c025 |= 2;
		}
		if((flags & is_capslock) != 0) {
			c025 |= 4;
		}
		if((flags & is_option) != 0) {
			c025 |= 0x40;
		}
		if((flags & is_cmd) != 0) {
			c025 |= 0x80;
		}
		let c025_val = c025
		emu { k in adb_update_c025_mask(k, c025_val, UInt32(0xc7)) }
		current_flags = flags
		//print("flagsChanged: \(flags) and keycode: \(event.keyCode)")
	}
	override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
		// This is to let the first click when changing to this window
		//  through to the app, I probably don't want this.
		return false
	}
	override func mouseMoved(with event: NSEvent) {
		//let type = event.eventNumber
		//print(" event type: \(type)")
		mac_update_mouse(event: event, buttons_state:0, buttons_valid:0)

	}
	override func mouseDragged(with event: NSEvent) {
		mac_update_mouse(event: event, buttons_state: 0,
							buttons_valid: 0)
	}
	override func otherMouseDown(with event: NSEvent) {
		mac_update_mouse(event: event, buttons_state:2, buttons_valid:2)
	}
	override func otherMouseUp(with event: NSEvent) {
		mac_update_mouse(event: event, buttons_state:0, buttons_valid:2)
	}

	override func mouseEntered(with event: NSEvent) {
		print("mouse entered")
	}
	override func rightMouseUp(with event: NSEvent) {
		mac_update_mouse(event: event, buttons_state:0, buttons_valid:4)
	}
	override func rightMouseDown(with event: NSEvent) {
		print("Right mouse down")
		mac_update_mouse(event: event, buttons_state:4, buttons_valid:4)
	}
	override func mouseUp(with event: NSEvent) {
		// print("Mouse up \(event.locationInWindow.x)," +
		//				"\(event.locationInWindow.y)")
		mac_update_mouse(event: event, buttons_state:0, buttons_valid:1)
	}
	override func mouseDown(with event: NSEvent) {
		//print("Mouse down \(event.locationInWindow.x)," +
		//				"\(event.locationInWindow.y)")
		mac_update_mouse(event: event, buttons_state:1, buttons_valid:1)
	}

	func mac_update_mouse(event: NSEvent, buttons_state: Int,
							buttons_valid: Int) {
		let location = event.locationInWindow
		let delta_x = event.deltaX
		let delta_y = event.deltaY
		let view_height = bounds.size.height
		// We're letting the Mac scale the window for us, so
		//  video_scale_mouse*() doesn't know the scale factor, so pass
		//  it in
		let x_width = Context_draw ? 0 : Int(bounds.size.width)
		let y_height = Context_draw ? 0 : Int(view_height)
		emu { k in
			var warp = Int32(0)
			let hide = adb_get_hide_warp_info(k, &warp)
			let raw_x = location.x
			let raw_y = view_height - 1 - location.y
				// raw_y is 0 at the top of the window now
			var x = video_scale_mouse_x(k, Int32(raw_x),
							Int32(x_width))
			var y = video_scale_mouse_y(k, Int32(raw_y),
							Int32(y_height))
			var do_delta = Int(0)
			if(warp != 0) {
				do_delta |= 0x1000;	// x,y are deltas
				x = Int32(delta_x)
				y = Int32(delta_y)
			}
			let ret = adb_update_mouse(k, x, y,
					Int32(buttons_state),
					Int32(buttons_valid | do_delta))
			let warp_x = video_unscale_mouse_x(k,
				Int32(A2_WINDOW_WIDTH/2), Int32(x_width))
			let warp_y = video_unscale_mouse_y(k,
				Int32(A2_WINDOW_HEIGHT/2), Int32(y_height))
			DispatchQueue.main.async {
				self.mouse_done(hide: hide, warp: warp,
					ret: ret, warp_x: CGFloat(warp_x),
					warp_y: CGFloat(warp_y))
			}
		}
	}

	// Back on the UI thread: hide/warp the host pointer as the core asks
	func mouse_done(hide: Int32, warp: Int32, ret: Int32,
					warp_x: CGFloat, warp_y: CGFloat) {
		if(warp != mac_warp_pointer) {
			mouse_moved = true
		}
		mac_warp_pointer = warp
		if(mac_hide_pointer != hide) {
			mac_hide_pointer(hide: hide)
		}
		mac_hide_pointer = hide
		if(ret != 0) {
			mouse_moved = true
		}
		guard let win = window else {
			return			// No valid window
		}
		if(mouse_moved) {
			var rect1 = NSRect.zero

			// If warp, warp cursor to middle of window.  Moving
			//  the cursor requires absolute screen coordinates,
			//  where y=0 is the top of the screen.  We must convert
			//  window coords (where y=0 is the bottom of the win).
			mouse_moved = false
			let scr_height = CGDisplayPixelsHigh(CGMainDisplayID());
			rect1.origin.x = warp_x
			rect1.origin.y = bounds.size.height - 1 - warp_y
			rect1.size.width = 1;
			rect1.size.height = 0;
			let screen_rect = win.convertToScreen(rect1)
			let screen_rect_y = CGFloat(scr_height) -
							screen_rect.origin.y
			let cg_loc = CGPoint(x: screen_rect.origin.x,
				y: CGFloat(screen_rect_y))
			if(warp != 0) {
				// Warp to middle of the window
				CGDisplayMoveCursorToPoint(CGMainDisplayID(),
								cg_loc);
			}
		}
	}

	func mac_hide_pointer(hide: Int32) {
		// print("Hide called: \(hide)")
		if(hide != 0) {
			CGDisplayHideCursor(CGMainDisplayID())
		} else {
			CGDisplayShowCursor(CGMainDisplayID())
		}
	}
	// The frame buffer follows the core's size on the emulator thread; the
	//  texture follows the frame buffer in draw()
	func initialize() {
		print("Initialize view called")
		emu { k in
			video_update_scale(k, Int32(video_get_x_width(k)),
				Int32(video_get_x_height(k)), Int32(1))
			if(Context_draw) {
				video_set_alpha_mask(UInt32(0xff000000))
				// Set video.c alpha mask, since 0 means
				//  transparent
			}
		}
	}

	override func draw(_ dirtyRect: NSRect) {
		renderer?.draw(frame: fb, view: self)
	}

	@objc func do_config(_ : AnyObject) {
		// Create a "virtual" F4 press
		//print("do_config")
		// Create a keydown for the F4 key (keycode:0x76)
		emu { k in
			adb_physical_key_update(k, Int32(0x76), 0, 0);

			// and create a keyup for the F4 key (keycode:0x76)
			adb_physical_key_update(k, Int32(0x76), 0, 1);
		}
	}

	@objc func do_copy_text(_ : AnyObject) {
		EmuThread.shared.post {
			if let cstr = cfg_text_screen_str() {
				let str = String(cString: cstr);
				DispatchQueue.main.async {
					self.put_clipboard(str)
				}
			}
		}
	}
	func put_clipboard(_ str: String) {
		NSPasteboard.general.clearContents();
		NSPasteboard.general.setString(str,
			forType: NSPasteboard.PasteboardType.string);
	}
	@objc func do_paste(_ : AnyObject) {
		// print("do_paste")
		let general = NSPasteboard.general;
		guard let str = general.string(forType: .string) else {
			print("Cannot paste, nothing in clipboard");
			return
		}
		let chars = Array(str.utf8)
		EmuThread.shared.post {
			for raw_c in chars {
				let c = UInt32(raw_c)
				let ret = adb_paste_add_buf(c)
				if(ret != 0) {
					print("Paste too large!")
					return;
				}
			}
		}
	}
}
