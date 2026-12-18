//	Mounting disk images from the Mac UI (drag and drop, Finder open).
//	This code is covered by the GNU GPL v3
//	See the file COPYING.txt or https://www.gnu.org/licenses/

import Foundation

enum Disks {
	// Pick a slot from what the image holds (see DiskKind), take the first
	//  empty drive there, and insert it.  Emulator thread only.
	static func mount(path: String) {
		let slot = DiskKind.slot(forPath: path)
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
