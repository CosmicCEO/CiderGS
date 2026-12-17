//	Mounting disk images from the Mac UI (drag and drop, Finder open).
//	This code is covered by the GNU GPL v3
//	See the file COPYING.txt or https://www.gnu.org/licenses/

import Foundation

enum Disks {
	// Pick a slot and drive from the image's size, then insert it.
	// Emulator thread only.
	// shortcut: gz/zip sizes are unknown without unpacking, so they go in
	//  the 5.25" slot; use the settings window to choose another drive.
	static func mount(path: String) {
		let attrs = try? FileManager.default.attributesOfItem(atPath: path)
		let size = (attrs?[.size] as? NSNumber)?.intValue ?? 0
		let ext = (path as NSString).pathExtension.lowercased()
		let slot : Int32
		if(ext == "gz" || ext == "zip" || size <= 300_000) {
			slot = 6			// 5.25" (140KB .dsk/.po/.woz)
		} else if(size <= 1_700_000) {
			slot = 5			// 3.5" (800KB/1.44MB)
		} else {
			slot = 7			// SmartPort hard disk
		}
		let num_drives = (slot == 7) ? Int32(MAX_C7_DISKS) : 2
		var drive = Int32(0)			// Replace drive 1 if all full
		for d in 0..<num_drives {
			if(String(cString: cfg_mounted_disk_path(slot, d)).isEmpty) {
				drive = d
				break
			}
		}
		insert_disk(slot, drive, path, 0, nil, -1, 0)
	}

	static func mount(paths: [String]) {
		EmuThread.shared.post {
			for path in paths {
				mount(path: path)
			}
		}
	}
}
