//	Game controller input for the KEGS Mac front end.
//	This code is covered by the GNU GPL v3
//	See the file COPYING.txt or https://www.gnu.org/licenses/
//
// Feeds the first connected controller to the core as Apple II paddles 0/1
//  and buttons 0/1.  Select "Native Joystick 1" in the F4 joystick config.

import GameController

@MainActor
final class GameInput {
	private var active : GCController?

	func start() {
		let nc = NotificationCenter.default
		nc.addObserver(forName: .GCControllerDidConnect, object: nil,
				queue: .main) { [self] _ in
			MainActor.assumeIsolated {
				connect(GCController.controllers().first)
			}
		}
		nc.addObserver(forName: .GCControllerDidDisconnect,
				object: nil, queue: .main) { [self] _ in
			MainActor.assumeIsolated { disconnect() }
		}
		connect(GCController.controllers().first)
	}

	private func connect(_ pad: GCController?) {
		guard active == nil, let pad,
				let gamepad = pad.extendedGamepad else {
			return
		}
		active = pad
		print("Game controller: \(pad.vendorName ?? "unknown")")
		gamepad.valueChangedHandler = { pad, _ in
			// Thumbstick wins; otherwise use the d-pad.  The Apple II
			//  paddle range is -32768..32767 with y down.
			var x = pad.leftThumbstick.xAxis.value
			var y = -pad.leftThumbstick.yAxis.value
			if(x == 0 && y == 0) {
				x = pad.dpad.xAxis.value
				y = -pad.dpad.yAxis.value
			}
			let px = Int32(x * 32767)
			let py = Int32(y * 32767)
			let buttons = UInt32((pad.buttonA.isPressed ||
					pad.rightTrigger.isPressed ? 1 : 0) |
				(pad.buttonB.isPressed ||
					pad.leftTrigger.isPressed ? 2 : 0))
			EmuThread.shared.post {
				joystick_callback_update(buttons, px, py)
			}
		}
		EmuThread.shared.post { joystick_callback_init(1) }
	}

	private func disconnect() {
		guard let pad = active,
				!GCController.controllers().contains(pad) else {
			return
		}
		active = nil
		EmuThread.shared.post { joystick_callback_init(-1) }
		// Hand over to another controller if one is still connected
		connect(GCController.controllers().first)
	}
}
