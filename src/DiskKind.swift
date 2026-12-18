//	Work out which drive a disk image belongs in.
//	This code is covered by the GNU GPL v3
//	See the file COPYING.txt or https://www.gnu.org/licenses/
//
// No core calls here, so it can be tested on its own (tests/disk_kind_test.swift).

import Foundation

enum DiskKind {
	// The slots KEGS uses: 5 is 3.5" floppies, 6 is 5.25", 7 is SmartPort
	//  hard disks.
	static let slot35 = Int32(5)
	static let slot525 = Int32(6)
	static let slotHard = Int32(7)

	// 5.25" images are 140KB (.dsk/.do/.po), 113KB (.d13) or 228KB (.nib).
	// 3.5" floppies are 800KB, or 400KB single-sided.  Everything else,
	//  such as a 1.44MB or 1600KB image, is a SmartPort hard disk.
	static func slot(forBytes bytes: Int) -> Int32 {
		if(bytes <= 300_000) {
			return slot525
		} else if(bytes == 409_600 || bytes == 819_200) {
			return slot35
		}
		return slotHard
	}

	static func slot(forPath path: String) -> Int32 {
		let url = URL(fileURLWithPath: path)
		guard let data = try? Data(contentsOf: url, options: .alwaysMapped)
		else {
			return slot525			// Unreadable: let insert_disk complain
		}
		return slot(forBytes: imageBytes(data))
	}

	private static func le32(_ d: Data, _ off: Int) -> Int {
		guard off + 4 <= d.count else {
			return 0
		}
		let i = d.startIndex + off
		return Int(d[i]) | Int(d[i + 1]) << 8 | Int(d[i + 2]) << 16 |
							Int(d[i + 3]) << 24
	}

	private static func hasPrefix(_ d: Data, _ bytes: [UInt8]) -> Bool {
		return d.starts(with: bytes)
	}

	// Size of the disk the image holds, looking inside the wrapper if any
	static func imageBytes(_ d: Data) -> Int {
		if(hasPrefix(d, Array("2IMG".utf8))) {
			// 2IMG: format at 0x0c (1 = ProDOS order, which also has a
			//  block count at 0x14), data length at 0x1c
			let blocks = le32(d, 0x14)
			if(le32(d, 0x0c) == 1 && blocks > 0) {
				return blocks * 512
			}
			let len = le32(d, 0x1c)
			return len > 0 ? len : max(d.count - 64, 0)
		}
		if(hasPrefix(d, Array("WOZ1".utf8)) ||
					hasPrefix(d, Array("WOZ2".utf8))) {
			// The INFO chunk is first: disk type is byte 1 of it
			//  (1 = 5.25", 2 = 3.5"); the sizes are the usual ones
			let type = d.count > 21 ? d[d.startIndex + 21] : 1
			return type == 2 ? 819_200 : 143_360
		}
		if(hasPrefix(d, [0x1f, 0x8b])) {
			// gzip: the last 4 bytes are the unpacked size (mod 4GB)
			return d.count >= 18 ? le32(d, d.count - 4) : d.count
		}
		if(hasPrefix(d, [0x50, 0x4b, 0x03, 0x04])) {
			return zipFirstEntryBytes(d) ?? d.count
		}
		return d.count
	}

	// Uncompressed size of the first entry in a zip, from its central directory
	private static func zipFirstEntryBytes(_ d: Data) -> Int? {
		var pos = d.count - 22
		while(pos >= max(0, d.count - 22 - 65_535)) {
			if(le32(d, pos) == 0x06054b50) {		// End of directory
				let cd = le32(d, pos + 16)
				guard cd + 28 <= d.count, le32(d, cd) == 0x02014b50 else {
					return nil
				}
				return le32(d, cd + 24)
			}
			pos -= 1
		}
		return nil
	}
}
