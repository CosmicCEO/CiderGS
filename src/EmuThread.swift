//	Emulator thread for the KEGS Mac front end.
//	This code is covered by the GNU GPL v3
//	See the file COPYING.txt or https://www.gnu.org/licenses/
//
// The C core is not thread-safe, so exactly one thread (this one) calls into
//  it after startup.  The UI thread never calls the core directly: it post()s
//  a closure, which runs here just before the next run_16ms().  The only
//  state shared with the UI thread is FrameBuffer, guarded by its lock.

import Foundation

// The core's Kimage pointers are only dereferenced on the emulator thread, so
//  they may be passed to it.
struct KPtr: @unchecked Sendable {
	let ptr : UnsafeMutablePointer<Kimage>
}

final class EmuThread: @unchecked Sendable {
	// Sendable by hand: pending is only touched while holding lock
	static let shared = EmuThread()
	private let lock = NSLock()
	private var pending : [@Sendable () -> Void] = []

	// Queue work for the emulator thread.  Safe from any thread.
	func post(_ work: @escaping @Sendable () -> Void) {
		lock.lock()
		pending.append(work)
		lock.unlock()
	}

	// Queue work that takes a core image pointer
	func post(_ k: UnsafeMutablePointer<Kimage>,
			_ work: @escaping @Sendable (UnsafeMutablePointer<Kimage>)
								-> Void) {
		let kp = KPtr(ptr: k)
		post { work(kp.ptr) }
	}

	// Run the emulator.  afterFrame runs on the emulator thread after each
	//  run_16ms(); run_16ms() sleeps to pace itself to real time.
	func start(afterFrame: @escaping @Sendable () -> Void) {
		let thread = Thread { [self] in
			while true {
				lock.lock()
				let work = pending
				pending.removeAll(keepingCapacity: true)
				lock.unlock()
				for item in work {
					item()
				}
				let ret = run_16ms()
				afterFrame()
				if(ret != 0) {
					DispatchQueue.main.async { exit(ret) }
					return
				}
			}
		}
		thread.name = "CiderGS emulator"
		thread.qualityOfService = .userInteractive
		thread.start()
	}
}

// The Apple II screen as RGBX pixels.  The emulator thread updates it in
//  place; the UI thread copies it to a texture.  Both hold lock meanwhile.
final class FrameBuffer: @unchecked Sendable {
	// Sendable by hand: every field is only touched while holding lock
	let lock = NSLock()
	var pixels : UnsafeMutablePointer<UInt32>? = nil
	var width = 0
	var height = 0
	var dirty = false	// New pixels since the last draw

	// Caller holds lock
	func resize(width: Int, height: Int) {
		pixels?.deallocate()
		pixels = .allocate(capacity: width * height)
		pixels!.initialize(repeating: 0, count: width * height)
		self.width = width
		self.height = height
	}

	deinit {
		pixels?.deallocate()
	}
}
