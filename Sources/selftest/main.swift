// castburn 自测：纯函数断言（无需光驱，无需 XCTest——本机 CLT 无测试框架）。
// 运行：swift run selftest   （全过退出码 0，任一失败退出码 1）

import CastBurnEngine
import Foundation

var failures = 0

func check(_ name: String, _ cond: @autoclosure () -> Bool) {
    if cond() {
        print("✅ \(name)")
    } else {
        failures += 1
        print("❌ \(name)")
    }
}

// ── DiscStatus.classify ──────────────────────────────────────

check("无光驱 → .noDrive",
      DiscStatus.classify(hasDrive: false, mediaPresent: false, mediaBlank: false,
                          mediaAppendable: false, hasAudioSession: false, sessionCount: 0)
      == .noDrive)

check("有光驱无盘 → .noMedia",
      DiscStatus.classify(hasDrive: true, mediaPresent: false, mediaBlank: false,
                          mediaAppendable: false, hasAudioSession: false, sessionCount: 0)
      == .noMedia)

check("空白盘 → .blank",
      DiscStatus.classify(hasDrive: true, mediaPresent: true, mediaBlank: true,
                          mediaAppendable: false, hasAudioSession: false, sessionCount: 0)
      == .blank)

check("已刻 1 session 可追加 → .appendable",
      DiscStatus.classify(hasDrive: true, mediaPresent: true, mediaBlank: false,
                          mediaAppendable: true, hasAudioSession: false, sessionCount: 1)
      == .appendable)

/// 真机实测（HL-DT-ST GT33N + open multi-session DVD）：CDBOW 对已刻且未关闭的盘
/// 会同时报 mediaIsBlank=true 和 mediaIsAppendable=true，必须落到 .appendable。
check("open multi-session（blank+appendable 同时为真）→ .appendable",
      DiscStatus.classify(hasDrive: true, mediaPresent: true, mediaBlank: true,
                          mediaAppendable: true, hasAudioSession: false, sessionCount: 1)
      == .appendable)

check("已关闭 → .sealed",
      DiscStatus.classify(hasDrive: true, mediaPresent: true, mediaBlank: false,
                          mediaAppendable: false, hasAudioSession: false, sessionCount: 2)
      == .sealed)

check("音频盘 → .audio（最高优先级）",
      DiscStatus.classify(hasDrive: true, mediaPresent: true, mediaBlank: false,
                          mediaAppendable: false, hasAudioSession: true, sessionCount: 1)
      == .audio)

// ── DiscStatus.freeBytes ─────────────────────────────────────

let s = DiscStatus(kind: .appendable, mediaType: "CD-R",
                   sessionCount: 2, freeSectors: 1000, blockSize: 2048)
check("freeBytes = 1000 × 2048", s.freeBytes == 1000 * 2048)

// ── BurnOptions 默认值 ───────────────────────────────────────

let def = BurnOptions()
check("默认开校验", def.verify)
check("默认最高速", def.maxSpeed)
check("默认烧后挂载", def.mountAfter)
let custom = BurnOptions(verify: false, maxSpeed: false, mountAfter: false)
check("三项可关", !custom.verify && !custom.maxSpeed && !custom.mountAfter)

// ── RouteB：路线 B（cdrecord）命令行组装 ─────────────────────

let img = RouteB.imageArgs(files: ["/a", "/b"], output: "/tmp/x.iso", nextSessionStart: nil)
check("镜像参数含 -udf -r -V", img.contains("-udf") && img.contains("-r") && img.contains("-V"))
check("默认卷标 CASTBURN", img[img.firstIndex(of: "-V")! + 1] == RouteB.volumeLabel)
check("首写不带 -C", !img.contains("-C"))
check("-o 位于文件列表之前", img.firstIndex(of: "-o")! < img.count - 1)

let imgAppend = RouteB.imageArgs(files: ["/a"], output: "/x.iso", nextSessionStart: 93952)
check("追刻 -C 0,93952", imgAppend[imgAppend.firstIndex(of: "-C")! + 1] == "0,93952")

let burnFirst = RouteB.burnArgs(device: "IODVDServices/0", image: "/x.iso", append: false)
check("首写含 dev= -waiti -multi -data",
      burnFirst.first == "dev=IODVDServices/0" && burnFirst.contains("-waiti")
          && burnFirst.contains("-multi") && burnFirst.contains("-data"))
check("首写不带 -force", !burnFirst.contains("-force"))
check("追刻加 -force", RouteB.burnArgs(device: "IODVDServices/0", image: "/x.iso", append: true).contains("-force"))

check("首写无需 -fix", RouteB.fixArgs(device: "IODVDServices/0", append: false) == nil)
check("追刻须 dev= -waiti -force -fix",
      RouteB.fixArgs(device: "IODVDServices/0", append: true) == ["dev=IODVDServices/0", "-waiti", "-force", "-fix"])

// ── DiscReader：读盘（xorriso）解析与命令行组装 ──────────────
// 样例文本均为 xorriso 1.5.8 真机输出（fixture: experiments/make-ms-fixture.sh）。

let tocSample = """
Media summary: 3 sessions, 81 data blocks, 162k data, 589g free
ISO session  :   1 ,        32 ,        26s , FIXTURE
ISO session  :   2 ,        64 ,        27s , FIXTURE
ISO session  :   3 ,        96 ,        28s , FIXTURE
Media summary: 3 sessions, 81 data blocks, 162k data, 589g free
"""
let sessions = DiscReader.parseTOC(tocSample)
check("parseTOC 出 3 个 session", sessions.count == 3)
check("parseTOC 序号/起始扇区",
      sessions.map(\.index) == [1, 2, 3] && sessions.map(\.startSector) == [32, 64, 96])
check("parseTOC 扇区数与卷标",
      sessions.map(\.sizeSectors) == [26, 27, 28] && sessions.allSatisfy { $0.volumeId == "FIXTURE" })
check("缺省 session = 最新", DiscReader.defaultSessionIndex(in: sessions) == 3)
check("空 session 列表 → nil", DiscReader.defaultSessionIndex(in: []) == nil)

let tocNoVolid = "ISO session  :   1 ,        32 ,        26s ,\n"
check("parseTOC 空卷标 → nil", DiscReader.parseTOC(tocNoVolid).first?.volumeId == nil)

// xorriso 数字段前的多空格 + 引号转义（名字里的单引号 → '"'"'）
let lsdlSample = """
drwxr-xr-x    1 0        0               0 Oct 16 18:46 '/'
-rw-r--r--    1 501      20             12 Oct 16 18:46 '/a.txt'
-rw-r--r--    1 501      20             16 Oct 16 18:46 '/it'"'"'s.txt'
drwxr-xr-x    1 501      20              0 Oct 16 18:46 '/sub'
-rw-r--r--    1 501      20             12 Oct 16 18:46 '/sub/b.txt'
-rw-r--r--    1 501      20             16 Oct 16 18:46 '/weird name.txt'
-rw-r--r--    1 501      20         123456 Oct 16  2025 '/old.txt'
"""
let timesSample = """
2026.10.16.104625  '/'
2026.10.16.104625  '/a.txt'
2026.10.16.104625  '/it'"'"'s.txt'
2026.10.16.104625  '/weird name.txt'
"""
let entries = DiscReader.mergeEntries(lsdlOutput: lsdlSample, timesOutput: timesSample)
check("mergeEntries 7 项", entries.count == 7)
check("根在最前", entries.first?.path == "/")
check("目录标记", entries.first(where: { $0.path == "/sub" })?.isDirectory == true)
check("含空格名字与大小", entries.first(where: { $0.path == "/weird name.txt" })?.sizeBytes == 16)
check("单引号名字反转义", entries.first(where: { $0.path == "/it's.txt" })?.sizeBytes == 16)
check("带年份的 ls 日期也被接受", entries.first(where: { $0.path == "/old.txt" })?.sizeBytes == 123456)
check("mtime 与路径对齐", entries.first(where: { $0.path == "/a.txt" })?.mtimeUTC == "2026.10.16.104625")
check("无 mtime 的文件为 nil", entries.first(where: { $0.path == "/sub/b.txt" })?.mtimeUTC == nil)

check("shellUnquote 常规", DiscReader.shellUnquote("'/plain'") == "/plain")
check("shellUnquote 空格", DiscReader.shellUnquote("'/a b'") == "/a b")
check("shellUnquote 单引号转义", DiscReader.shellUnquote("'/it'\"'\"'s.txt'") == "/it's.txt")

let e = DiscEntry(path: "/sub/b.txt", isDirectory: false, sizeBytes: 1)
check("DiscEntry.name/parent", e.name == "b.txt" && e.parent == "/sub")
check("DiscEntry 根无 parent", DiscEntry(path: "/", isDirectory: true, sizeBytes: 0).parent == nil)

check("tocArgs", DiscReader.tocArgs(target: "/dev/disk4") == ["-indev", "/dev/disk4", "-toc"])
let treeArgs = DiscReader.treeArgs(target: "/dev/disk4", startLba: 93952)
check("treeArgs 含 -load lba 93952", treeArgs.prefix(5) == ["-indev", "/dev/disk4", "-load", "lba", "93952"])
check("treeArgs 同跑 lsdl 与 show_time mus",
      treeArgs.contains("lsdl") && treeArgs.contains("show_time") && treeArgs.contains("mus"))

let exArgs = DiscReader.extractArgs(target: "/dev/disk4", startLba: 93952, items: ["/a.txt", "/sub"], dest: "/tmp/d")
check("extractArgs 允许覆盖", exArgs.prefix(2) == ["-osirrox", "on:o_excl_off"])
check("extractArgs 保结构（dest+盘内路径）",
      exArgs.suffix(6) == ["-extract", "/a.txt", "/tmp/d/a.txt", "-extract", "/sub", "/tmp/d/sub"])

// mergeSessions：-toc 只认 PVD 链，cdrecord 追刻盘的 rzone 大间隙断链 → 用 CDBOW track 起点补漏（2026-12-04 实测）
let tocS1 = DiscSession(index: 1, startSector: 0, sizeSectors: 167, volumeId: "S1")
let merged = DiscReader.mergeSessions(tocSessions: [tocS1], tracks: [track("0", 167), track("93952", 432)])
check("mergeSessions 用 track 起点补 -toc 漏掉的 session",
      merged == [tocS1, DiscSession(index: 2, startSector: 93952, sizeSectors: 432, volumeId: nil)])
check("mergeSessions -toc 已覆盖的 track 不重复加",
      DiscReader.mergeSessions(tocSessions: [tocS1], tracks: [track("0", 167)]).count == 1)

check("服务在线判定（xorrisoPath 与 available 一致）",
      (DiscReader.xorrisoPath != nil) == DiscReader.available)

// 设备名判定必须先于「路径存在」：/dev/rdisk4 是真实节点，按文件放行会把设备直接交给
// xorriso（sg-dummy 编译 → "not MMC and -drive_class 'caution' '/dev'"）。
check("deviceShortName 裸名", DiscReader.deviceShortName("disk4") == "disk4")
check("deviceShortName /dev 前缀", DiscReader.deviceShortName("/dev/disk4") == "disk4")
check("deviceShortName rdisk 归一", DiscReader.deviceShortName("/dev/rdisk4") == "disk4")
check("deviceShortName rdisk 裸名归一", DiscReader.deviceShortName("rdisk4") == "disk4")
check("deviceShortName 多位数", DiscReader.deviceShortName("/dev/disk12") == "disk12")
check("deviceShortName 镜像路径返回 nil", DiscReader.deviceShortName("/tmp/fixture-ms.iso") == nil)
check("deviceShortName stdio: 返回 nil", DiscReader.deviceShortName("stdio:/tmp/x.iso") == nil)
check("deviceShortName 非设备名（disk4s1）返回 nil", DiscReader.deviceShortName("/dev/disk4s1") == nil)

// 设备节点归一化（票 #08）：diskutil 节点，与 deviceShortName 的 rdisk→disk 归一用途不同
check("diskNode：disk4 → /dev/disk4", DiscReader.diskNode(bsdName: "disk4") == "/dev/disk4")
check("diskNode：/dev/disk4 幂等", DiscReader.diskNode(bsdName: "/dev/disk4") == "/dev/disk4")
check("diskNode：/dev/rdisk4 保持原始设备", DiscReader.diskNode(bsdName: "/dev/rdisk4") == "/dev/rdisk4")
check("diskNode：空串 → /dev/（既定行为）", DiscReader.diskNode(bsdName: "") == "/dev/")

// mount(8) 解析：光盘挂的是整盘节点 /dev/disk4（无 s0），只认 diskNs* 会把「挂着」当「没挂」
check("mountPoint 整盘节点（光盘实际形态）",
      DiscReader.mountPoint(inMountLine: "/dev/disk4 on /Volumes/刻录 (cd9660, local, read-only)",
                            disk: "disk4") == "/Volumes/刻录")
check("mountPoint 分片节点（UDF 挂载）",
      DiscReader.mountPoint(inMountLine: "/dev/disk4s0 on /Volumes/CASTBURN (udf, local)",
                            disk: "/dev/disk4") == "/Volumes/CASTBURN")
check("mountPoint 别的盘不匹配",
      DiscReader.mountPoint(inMountLine: "/dev/disk5 on /Volumes/X (cd9660)", disk: "disk4") == nil)
check("mountPoint 前缀陷阱（disk44 ≠ disk4）",
      DiscReader.mountPoint(inMountLine: "/dev/disk44 on /Volumes/X (cd9660)", disk: "disk4") == nil)
check("mountPoint 系统卷不匹配",
      DiscReader.mountPoint(inMountLine: "map auto_home on /System/Volumes/Data/home (autofs)", disk: "disk4") == nil)
check("mountPoint 无 on 字段返回 nil",
      DiscReader.mountPoint(inMountLine: "/dev/disk4", disk: "disk4") == nil)
// ── DiscImage：设备盘转镜像（readcd，brew xorriso 无 MMC 后端）──

check("sectors 为半开区间", DiscImage.sectorsArg(endExclusive: 131072) == "sectors=0-131072")
let rcArgs = DiscImage.readcdArgs(devAddress: "IODVDServices/0", image: "/tmp/x.img", endExclusive: 100)
check("readcdArgs 顺序与内容",
      rcArgs == ["dev=IODVDServices/0", "f=/tmp/x.img", "sectors=0-100", "retries=8"])

func track(_ start: String?, _ len: Int64?) -> TrackInfo {
    TrackInfo(sessionNumber: 1, trackNumber: 1, trackType: "closed", sessionFormat: "dvddata",
              startAddress: start, lengthSectors: len, packetSize: 2048)
}

// 写盘的「预留未写」空 track：CDBOW 报的 length 是剩余可写容量（2026-10-19 真机实测：0+190112 与 218800+2079088 同在）
func emptyTrack(_ start: String?, _ len: Int64?) -> TrackInfo {
    TrackInfo(sessionNumber: 2, trackNumber: 2, trackType: "invisible", sessionFormat: "dvddata",
              startAddress: start, lengthSectors: len, packetSize: 2048, isEmpty: true)
}
let rangesText: ([(start: Int64, end: Int64)]) -> [String] = { $0.map { "\($0.start)-\($0.end)" } }
check("blockRanges 跳过空 track（否则算出整盘容量，readcd 读到盘尾报「读取不完整」）",
      rangesText(DiscImage.blockRanges(tracks: [track("0", 190112), emptyTrack("218800", 2079088)], capacityEnd: nil)) == ["0-190112"])
check("blockRanges 只有空 track → 空",
      DiscImage.blockRanges(tracks: [emptyTrack("218800", 2079088)], capacityEnd: nil).isEmpty)
check("blockRanges = start..start+len",
      rangesText(DiscImage.blockRanges(tracks: [track("32", 800)], capacityEnd: nil)) == ["32-832"])
check("blockRanges 首 track 用驱动器自报末端钳制（CDBOW open track 长度是假值）",
      rangesText(DiscImage.blockRanges(tracks: [track("0", 65264), track("93952", 432)], capacityEnd: 320)) == ["0-320", "93952-94384"])
check("blockRanges 后续 track 不钳制（open 盘自报容量只覆盖首个 session）",
      rangesText(DiscImage.blockRanges(tracks: [track("0", 320), track("93952", 432)], capacityEnd: 320)) == ["0-320", "93952-94384"])
check("blockRanges 按起点排序",
      rangesText(DiscImage.blockRanges(tracks: [track("93952", 65264), track("32", 800)], capacityEnd: nil)) == ["32-832", "93952-159216"])
check("blockRanges 空 tracks → 空", DiscImage.blockRanges(tracks: [], capacityEnd: nil).isEmpty)
check("blockRanges 信息不全 → 空", DiscImage.blockRanges(tracks: [track(nil, nil)], capacityEnd: nil).isEmpty)

check("INQUIRY 匹配忽略空白大小写",
      DiscImage.inquiryMatches(displayName: "HL-DT-ST DVDRAM GT33N",
                               inquiry: "Vendor_info : 'HL-DT-ST'\nIdentifikation : 'DVDRAM GT33N'"))
check("INQUIRY 名字不同不匹配",
      !DiscImage.inquiryMatches(displayName: "HL-DT-ST DVDRAM GT33N",
                                inquiry: "Vendor_info : 'PIONEER'\nIdentifikation : 'BD-RW BDR-209'"))
check("INQUIRY 空显示名不匹配", !DiscImage.inquiryMatches(displayName: "", inquiry: "anything"))

check("cacheFileName 短名化",
      DiscImage.cacheFileName(bsdName: "/dev/disk4", ranges: [(0, 131072)]) == "disc-disk4-0-131072.img")


// ── DiscImage：驱动器自报末端钳制（2026-12-04 真机实测）──────────────────

let capLog = """
Read  speed: 11080 kB/s (CD  62x, DVD  8x, BD  2x).
Capacity: 320 Blocks = 640 kBytes = 0 MBytes = 0 prMB
Sectorsize: 2048 Bytes
Copy from SCSI (0,0,0) disk to file 'x.img.partial'
end:       320
"""

check("intField 解析 Capacity", DiscImage.intField("Capacity:", unit: "Blocks", in: capLog) == 320)
check("intField 解析 Sectorsize", DiscImage.intField("Sectorsize:", unit: "Bytes", in: capLog) == 2048)
check("intField 无匹配 → nil", DiscImage.intField("Capacity:", unit: "Blocks", in: "no match here") == nil)
check("capacityEndSector → 320", DiscImage.capacityEndSector(capLog) == 320)
check("capacityEndSector 无匹配 → nil", DiscImage.capacityEndSector("Read  speed: 11080 kB/s") == nil)
check("clamp：CDBOW 假值 65264 vs 驱动器 320 → 320",
      DiscImage.effectiveEndSector(cdbow: 65264, drive: 320) == 320)
check("clamp：已关闭盘 CDBOW 190112 < 整盘容量 → 保持 190112",
      DiscImage.effectiveEndSector(cdbow: 190112, drive: 2297888) == 190112)
check("clamp：探测失败 nil → CDBOW 值",
      DiscImage.effectiveEndSector(cdbow: 65264, drive: nil) == 65264)
// ── RouteB：自动引擎选择 ─────────────────────────────────────

check("工具缺失 → 不用路线 B",
      !RouteB.shouldAutoUse(kind: .appendable, mediaType: "DVD-R", toolsAvailable: false))
check("可追刻盘 → 自动用路线 B",
      RouteB.shouldAutoUse(kind: .appendable, mediaType: nil, toolsAvailable: true))
check("空白 DVD → 自动用路线 B（框架会把 DVD 封死）",
      RouteB.shouldAutoUse(kind: .blank, mediaType: "DVD-R", toolsAvailable: true))
check("空白 CD → 走框架（首写已验证）",
      !RouteB.shouldAutoUse(kind: .blank, mediaType: "CD-R", toolsAvailable: true))
check("已关闭盘 → 不写",
      !RouteB.shouldAutoUse(kind: .sealed, mediaType: "DVD-R", toolsAvailable: true))

print(failures == 0 ? "\n全部通过" : "\n\(failures) 个失败")
exit(failures == 0 ? 0 : 1)
