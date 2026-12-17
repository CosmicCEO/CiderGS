//	Native settings window for the KEGS Mac front end.
//	This code is covered by the GNU GPL v3
//	See the file COPYING.txt or https://www.gnu.org/licenses/
//
// Speed, status lines and the disk drives.  The core is only touched through
//  EmuThread; the model keeps a copy for SwiftUI, refreshed once a second.

import SwiftUI
import AppKit

struct DiskRow: Identifiable, Sendable {
	let slot : Int32
	let drive : Int32
	var name : String

	var id : Int32 { slot * 100 + drive }
	var label : String {
		let kind = (slot == 5) ? "3.5\"" : (slot == 6) ? "5.25\"" : "HD"
		return "S\(slot) D\(drive + 1)  \(kind)"
	}
}

@MainActor @Observable
final class SettingsModel {
	nonisolated static let layout : [(Int32, Int32)] = [(5, 0), (5, 1), (6, 0), (6, 1),
						(7, 0), (7, 1), (7, 2), (7, 3)]
	var speed = 3
	var zip = 16
	var status = true
	var disks = SettingsModel.layout.map {
		DiskRow(slot: $0.0, drive: $0.1, name: "")
	}

	func refresh() {
		EmuThread.shared.post {
			let speed = Int(cfg_get_setting(0))
			let zip = Int(cfg_get_setting(1))
			let status = cfg_get_setting(2) != 0
			let rows = SettingsModel.layout.map {
				DiskRow(slot: $0.0, drive: $0.1, name: String(
					cString: cfg_mounted_disk_path($0.0, $0.1)))
			}
			DispatchQueue.main.async {
				self.speed = speed
				self.zip = zip
				self.status = status
				self.disks = rows
			}
		}
	}

	func set(_ which: Int32, _ val: Int) {
		switch(which) {
		case 0: speed = val
		case 1: zip = val
		default: status = (val != 0)
		}
		let v = Int32(val)
		EmuThread.shared.post { cfg_set_setting(which, v) }
	}

	func choose(_ row: DiskRow) {
		let panel = NSOpenPanel()
		panel.message = "Choose a disk image for \(row.label)"
		panel.begin { [self] result in
			guard result == .OK, let url = panel.url else {
				return
			}
			let (slot, drive, path) = (row.slot, row.drive, url.path)
			EmuThread.shared.post {
				insert_disk(slot, drive, path, 0, nil, -1, 0)
			}
			refresh()
		}
	}

	func eject(_ row: DiskRow) {
		let (slot, drive) = (row.slot, row.drive)
		EmuThread.shared.post { cfg_eject_disk(slot, drive) }
		refresh()
	}
}

struct SettingsView: View {
	@Bindable var model : SettingsModel

	var body: some View {
		Form {
			Section("Speed") {
				Picker("CPU speed", selection: Binding(
					get: { model.speed },
					set: { model.set(0, $0) })) {
					Text("Unlimited").tag(0)
					Text("1.0 MHz").tag(1)
					Text("2.8 MHz").tag(2)
					Text("8.0 MHz (ZipGS)").tag(3)
				}
				Picker("ZipGS speed", selection: Binding(
					get: { model.zip },
					set: { model.set(1, $0) })) {
					ForEach([8, 16, 32, 64, 128], id: \.self) {
						Text("\($0) MHz").tag($0)
					}
				}
				Toggle("Show status lines", isOn: Binding(
					get: { model.status },
					set: { model.set(2, $0 ? 1 : 0) }))
			}
			Section("Disks") {
				ForEach(model.disks) { row in
					HStack {
						Text(row.label).monospaced()
						Text(row.name.isEmpty ? "(empty)" :
							(row.name as NSString)
							.lastPathComponent)
							.lineLimit(1)
							.truncationMode(.middle)
							.foregroundStyle(row.name.isEmpty ?
								.secondary : .primary)
						Spacer()
						Button("Choose…") {
							model.choose(row)
						}
						Button("Eject") {
							model.eject(row)
						}.disabled(row.name.isEmpty)
					}
				}
				Text("You can also drop disk images onto the emulator window.")
					.font(.caption)
					.foregroundStyle(.secondary)
			}
		}
		.formStyle(.grouped)
		.frame(width: 560, height: 480)
		.onReceive(Timer.publish(every: 1, on: .main, in: .common)
							.autoconnect()) { _ in
			model.refresh()
		}
	}
}

@MainActor
final class SettingsWindow {
	static let shared = SettingsWindow()
	private let model = SettingsModel()
	private var window : NSWindow?

	func show() {
		if(window == nil) {
			let host = NSHostingController(
						rootView: SettingsView(model: model))
			let win = NSWindow(contentViewController: host)
			win.title = "CiderGS Settings"
			win.styleMask = [.titled, .closable]
			win.isReleasedWhenClosed = false
			window = win
		}
		model.refresh()
		window?.center()
		window?.makeKeyAndOrderFront(nil)
		NSApp.activate()
	}
}
