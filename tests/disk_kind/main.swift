// Checks DiskKind's slot choice.  Run from the repo root:
//   swiftc src/DiskKind.swift tests/disk_kind/main.swift -o /tmp/disk_kind_test && /tmp/disk_kind_test
import Foundation

let dir = NSTemporaryDirectory() + "disk_kind_test_\(getpid())/"
try! FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(atPath: dir) }

var failures = 0
func check(_ name: String, _ data: Data, _ want: Int32) {
	let path = dir + name
	try! data.write(to: URL(fileURLWithPath: path))
	let got = DiskKind.slot(forPath: path)
	if(got != want) {
		print("FAIL \(name): slot \(got), wanted \(want)")
		failures += 1
	}
}
func zeros(_ n: Int) -> Data { Data(count: n) }
func le32(_ v: Int) -> [UInt8] { (0..<4).map { UInt8((v >> (8 * $0)) & 0xff) } }
func twoImg(format: Int, blocks: Int, dataLen: Int) -> Data {
	var h = Data(count: 64)
	h.replaceSubrange(0..<4, with: Array("2IMG".utf8))
	h.replaceSubrange(0x0c..<0x10, with: le32(format))
	h.replaceSubrange(0x14..<0x18, with: le32(blocks))
	h.replaceSubrange(0x1c..<0x20, with: le32(dataLen))
	return h + zeros(dataLen)
}
func gzip(_ n: Int) -> Data {			// a real gzip of n zero bytes
	let p = Process()
	p.executableURL = URL(fileURLWithPath: "/usr/bin/gzip")
	p.arguments = ["-c"]
	let inp = Pipe(), out = Pipe()
	p.standardInput = inp
	p.standardOutput = out
	try! p.run()
	inp.fileHandleForWriting.write(zeros(n))
	inp.fileHandleForWriting.closeFile()
	let d = out.fileHandleForReading.readDataToEndOfFile()
	p.waitUntilExit()
	return d
}
func zip(_ n: Int) -> Data {
	try! zeros(n).write(to: URL(fileURLWithPath: dir + "payload"))
	let p = Process()
	p.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
	p.currentDirectoryURL = URL(fileURLWithPath: dir)
	p.arguments = ["-q", "z.zip", "payload"]
	try! p.run()
	p.waitUntilExit()
	return try! Data(contentsOf: URL(fileURLWithPath: dir + "z.zip"))
}

check("dsk", zeros(143_360), 6)
check("nib", zeros(232_960), 6)
check("d13", zeros(116_480), 6)
check("800k", zeros(819_200), 5)
check("400k", zeros(409_600), 5)
check("1600k", zeros(1_638_400), 7)
check("1440k", zeros(1_474_560), 7)
check("32mb", zeros(33_553_920), 7)
check("2mg_800k_prodos", twoImg(format: 1, blocks: 1600, dataLen: 819_200), 5)
check("2mg_140k_prodos", twoImg(format: 1, blocks: 280, dataLen: 143_360), 6)
check("2mg_800k_nolen", twoImg(format: 0, blocks: 0, dataLen: 819_200), 5)
check("2mg_hd", twoImg(format: 1, blocks: 65_535, dataLen: 65_535 * 512), 7)
var woz = Data(count: 80); woz.replaceSubrange(0..<4, with: Array("WOZ2".utf8)); woz[21] = 2
check("woz35", woz, 5)
woz[21] = 1
check("woz525", woz, 6)
check("800k.gz", gzip(819_200), 5)
check("140k.gz", gzip(143_360), 6)
check("1600k.gz", gzip(1_638_400), 7)
check("800k.zip", zip(819_200), 5)
check("empty", Data(), 6)
check("tiny_gz", Data([0x1f, 0x8b, 8]), 6)

print(failures == 0 ? "all ok" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
