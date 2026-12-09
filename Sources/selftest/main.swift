// castburn 自测：纯函数断言（无需光驱，无需 XCTest——本机 CLT 无测试框架）。
// 运行：swift run selftest   （全过退出码 0，任一失败退出码 1）

import CastBurnEngine
import Foundation

var checks = 0
var failures = 0

func check(_ name: String, _ cond: @autoclosure () -> Bool) {
    checks += 1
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
check("镜像参数含 -J -r -V（Joliet，中文文件名不乱码）", img.contains("-J") && img.contains("-r") && img.contains("-V") && !img.contains("-udf"))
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

// ── 刻录接缝：接口与进度值不属于任何适配器 ────────────────
// 假适配器 = 「第三条烧录路线」的最小实现。它能在 selftest 里编译并通过，就说明 GUI 依赖的
// 接口没有指向某个后端的名字（票 #16：进度曾叫 `BurnOperation.Progress`，cdrecord 适配器只能去构造 CDBOW 适配器的类型）。

final class FakeBurnRoute: BurnRunning {
    var progress = BurnProgress(state: .preparing, percent: -1)
    private(set) var polls = 0
    private(set) var aborted = false

    func poll() {
        polls += 1
        progress = BurnProgress(state: .burning, percent: -1)
    }
    func statusSummary() -> String { "fake route: \(polls)" }
    func abort() { aborted = true }
}

let fakeRoute = FakeBurnRoute()
let seam: any BurnRunning = fakeRoute

check("接缝：preparing 不是终态", seam.progress.state == .preparing && !seam.isFinished)
seam.poll()
check("接缝：只经协议就能观察进度", seam.progress.state == .burning && fakeRoute.polls == 1)
check("接缝：percent = -1 = 该后端不回报百分比", seam.progress.percent == -1)
check("接缝：诊断文本由适配器给", seam.statusSummary() == "fake route: 1")
seam.abort()
check("接缝：中止转达给适配器（真适配器自己决定拒绝）", fakeRoute.aborted)
fakeRoute.progress = BurnProgress(state: .verifying, percent: 40)
check("接缝：verifying 仍算在刻", !seam.isFinished)
fakeRoute.progress = BurnProgress(state: .failed("SCSI 掉了"), percent: -1)
check("接缝：failed 是终态（缺省 isFinished 由接缝给出）", seam.isFinished)
fakeRoute.progress = BurnProgress(state: .done, percent: 100)
check("接缝：done 是终态", seam.isFinished)

// ── UserText：错误 → 给用户看的一行（票 #17）─────────────────
// 之前同一行判断散在 GUI、路线 B 的 catch、probe 两处，GUI 另一处 catch 用的是 localizedDescription。
struct ProbeError: LocalizedError { let text: String?; var errorDescription: String? { text } }
check("UserText：引擎错误自带中文", UserText.text(for: EngineError.mediaSealed) == "盘已关闭，不能再写入")
check("UserText：带细节的引擎错误", UserText.text(for: EngineError.discReadFailed("not MMC")) == "读盘失败: not MMC")
check("UserText：自定义 LocalizedError 用它的文案", UserText.text(for: ProbeError(text: "自定义文案")) == "自定义文案")
check("UserText：LocalizedError 但没文案 → 退回打印", UserText.text(for: ProbeError(text: nil)).contains("ProbeError"))
check("UserText：非 LocalizedError 保留原始字典（Code= 可见）",
      UserText.text(for: NSError(domain: "com.castburn.test", code: 42)).contains("Code=42"))

// ── DriveWatch：一轮轮询后的两条纯规矩（票 #18）──────────────
// 「该跟哪台设备」原先写在 GUI 的 refreshDevices 里，断言碰不到；
// 而坑 19（烧录中光驱重枚举：disk4→disk5，DiscRecording 与 drutil 同时看不到设备）正是它的现场。
let watchGT = DeviceInfo(bsdName: "disk4", displayName: "HL-DT-ST DVDRAM GT33N", writesCD: true, writesDVD: true, status: DiscStatus(kind: .appendable))
let watchGT5 = DeviceInfo(bsdName: "disk5", displayName: "HL-DT-ST DVDRAM GT33N", writesCD: true, writesDVD: true, status: DiscStatus(kind: .blank))
let watchHP = DeviceInfo(bsdName: "disk6", displayName: "hp CDDVDW GP60NB50", writesCD: true, writesDVD: false, status: DiscStatus(kind: .sealed))
let watchNoBSD = DeviceInfo(bsdName: nil, displayName: "hp CDDVDW GP60NB50", writesCD: true, writesDVD: false, status: DiscStatus(kind: .noMedia))

check("reconcile：没有设备 → 无设备", DriveWatch.reconcile(devices: [], previous: nil).status.kind == .noDrive)
check("reconcile：没选中过时跟第一台", DriveWatch.reconcile(devices: [watchGT, watchHP], previous: nil).device?.bsdName == "disk4")
check("reconcile：上一轮那台还在就跟着它", DriveWatch.reconcile(devices: [watchGT, watchHP], previous: watchHP).device?.bsdName == "disk6")
check("reconcile：重枚举换了节点 → 按显示名跟到新节点（坑 19）",
      DriveWatch.reconcile(devices: [watchGT5, watchHP], previous: watchGT).device?.bsdName == "disk5")
check("reconcile：盘状态跟着选中的那台", DriveWatch.reconcile(devices: [watchGT5, watchHP], previous: watchGT).status.kind == .blank)
check("reconcile：上一轮的设备被拔掉 → 退到第一台", DriveWatch.reconcile(devices: [watchGT], previous: watchHP).device?.bsdName == "disk4")
check("reconcile：BSD 缺失也按显示名跟上（此时没有 bsd 可用）",
      DriveWatch.reconcile(devices: [watchGT, watchNoBSD], previous: watchHP).device?.bsdName == nil)

check("outcome：burning 还没结束 → nil", DriveWatch.outcome(BurnProgress(state: .burning, percent: -1), statusSummary: "") == nil)
check("outcome：verifying 还没结束 → nil", DriveWatch.outcome(BurnProgress(state: .verifying, percent: 40), statusSummary: "{}") == nil)
check("outcome：成功文案", DriveWatch.outcome(BurnProgress(state: .done, percent: 100), statusSummary: "{}") == .succeeded("刻录完成"))
check("outcome：失败带上原始状态（GUI 失败展示 bug 的修法）",
      DriveWatch.outcome(BurnProgress(state: .failed("SCSI 掉了"), percent: -1), statusSummary: "status: {percent=-1}")?
          .text.contains("刻录失败：SCSI 掉了\n── 原始状态 ──\nstatus: {percent=-1}") == true)
check("outcome：没有诊断就不摆「原始状态」那块",
      DriveWatch.outcome(BurnProgress(state: .failed("用户中断"), percent: -1), statusSummary: "") == .failed("刻录失败：用户中断"))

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

// 盘身份（票 #14）：同一个盘的 BSD 写法一处决定；「盘还是镜像」的判定顺序由断言钉住
let disk4 = DiscNode(rawName: "disk4")
check("DiscNode 短名", disk4?.shortName == "disk4")
check("DiscNode /dev 前缀", DiscNode(rawName: "/dev/disk4")?.shortName == "disk4")
check("DiscNode rdisk 归一", DiscNode(rawName: "/dev/rdisk4")?.shortName == "disk4")
check("DiscNode rdisk 裸名归一", DiscNode(rawName: "rdisk4")?.shortName == "disk4")
check("DiscNode 多位数", DiscNode(rawName: "/dev/disk12")?.shortName == "disk12")
check("DiscNode 分片不是盘节点", DiscNode(rawName: "/dev/disk4s0") == nil)
check("DiscNode 镜像路径不是盘节点", DiscNode(rawName: "/tmp/fixture-ms.iso") == nil)
check("DiscNode 空串不是盘节点", DiscNode(rawName: "") == nil)
check("DiscNode blockNode", disk4?.blockNode == "/dev/disk4")
check("DiscNode rawNode", disk4?.rawNode == "/dev/rdisk4")

// 判定顺序（坑 30/32）：/dev/rdisk4 是真实存在的节点，先按 fileExists 放行就会把设备
// 当镜像喂给 xorriso（sg-dummy 编译 → not MMC）。存在性注入进来，顺序不再靠注释。
let nodeExists: (String) -> Bool = { _ in true }
let nothingExists: (String) -> Bool = { _ in false }
check("classify 短名是盘", DiscSource.classify("disk4", fileExists: nothingExists) == .drive(node: disk4!))
check("classify /dev/disk4 是盘（节点存在也不当镜像）",
      DiscSource.classify("/dev/disk4", fileExists: nodeExists) == .drive(node: disk4!))
check("classify /dev/rdisk4 是盘（节点存在也不当镜像）",
      DiscSource.classify("/dev/rdisk4", fileExists: nodeExists) == .drive(node: disk4!))
check("classify stdio: 是镜像",
      DiscSource.classify("stdio:/tmp/x.iso", fileExists: nothingExists) == .image(path: "stdio:/tmp/x.iso"))
check("classify 已存在的路径是镜像",
      DiscSource.classify("/tmp/fixture-ms.iso", fileExists: nodeExists) == .image(path: "/tmp/fixture-ms.iso"))
check("classify 不存在的绝对路径按镜像",
      DiscSource.classify("/tmp/nope.iso", fileExists: nothingExists) == .image(path: "/tmp/nope.iso"))
check("classify 相对且不存在 → 认不出来", DiscSource.classify("work/fixture.iso", fileExists: nothingExists) == nil)
check("classify 空串 → 认不出来", DiscSource.classify("", fileExists: nothingExists) == nil)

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
check("mountPoint 给 rdisk4 也认（同一块盘，节点写法归一）",
      DiscReader.mountPoint(inMountLine: "/dev/disk4 on /Volumes/刻录 (cd9660)", disk: "/dev/rdisk4") == "/Volumes/刻录")
check("mountPoint 解析不出的名字不匹配",
      DiscReader.mountPoint(inMountLine: "/dev/disk4 on /Volumes/X (cd9660)", disk: "external") == nil)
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
      rangesText(DiscMirror.blockRanges(tracks: [track("0", 190112), emptyTrack("218800", 2079088)], capacityEnd: nil)) == ["0-190112"])
check("blockRanges 只有空 track → 空",
      DiscMirror.blockRanges(tracks: [emptyTrack("218800", 2079088)], capacityEnd: nil).isEmpty)
check("blockRanges = start..start+len",
      rangesText(DiscMirror.blockRanges(tracks: [track("32", 800)], capacityEnd: nil)) == ["32-832"])
check("blockRanges 首 track 用驱动器自报末端钳制（CDBOW open track 长度是假值）",
      rangesText(DiscMirror.blockRanges(tracks: [track("0", 65264), track("93952", 432)], capacityEnd: 320)) == ["0-320", "93952-94384"])
check("blockRanges 后续 track 不钳制（open 盘自报容量只覆盖首个 session）",
      rangesText(DiscMirror.blockRanges(tracks: [track("0", 320), track("93952", 432)], capacityEnd: 320)) == ["0-320", "93952-94384"])
check("blockRanges 按起点排序",
      rangesText(DiscMirror.blockRanges(tracks: [track("93952", 65264), track("32", 800)], capacityEnd: nil)) == ["32-832", "93952-159216"])
check("blockRanges 空 tracks → 空", DiscMirror.blockRanges(tracks: [], capacityEnd: nil).isEmpty)
check("blockRanges 信息不全 → 空", DiscMirror.blockRanges(tracks: [track(nil, nil)], capacityEnd: nil).isEmpty)

check("INQUIRY 匹配忽略空白大小写",
      DiscImage.inquiryMatches(displayName: "HL-DT-ST DVDRAM GT33N",
                               inquiry: "Vendor_info : 'HL-DT-ST'\nIdentifikation : 'DVDRAM GT33N'"))
check("INQUIRY 名字不同不匹配",
      !DiscImage.inquiryMatches(displayName: "HL-DT-ST DVDRAM GT33N",
                                inquiry: "Vendor_info : 'PIONEER'\nIdentifikation : 'BD-RW BDR-209'"))
check("INQUIRY 空显示名不匹配", !DiscImage.inquiryMatches(displayName: "", inquiry: "anything"))

check("cacheFileName 用盘短名（两种写法同一个缓存名）",
      DiscMirror.cacheFileName(node: DiscNode(rawName: "/dev/disk4")!, ranges: [(0, 131072)]) == "disc-disk4-0-131072.img"
        && DiscMirror.cacheFileName(node: DiscNode(rawName: "/dev/rdisk4")!, ranges: [(0, 131072)]) == "disc-disk4-0-131072.img")

// ── DiscMirror：字节获取接缝（假源钉住「盘→镜像」的顺序，无需光驱）─────────

/// 假源：把「读不出」「读到边界」这两种真盘行为造出来，钉住 `DiscMirror.make` 的顺序。
final class FakeSectors: SectorReader {
    var shortTo: [Int64: Int64] = [:]  // 某段起点 → 读到这个扇区就停（模拟驱动器钳制 / 未写区 EIO）
    var deadStarts: Set<Int64> = []   // 这些起点一个字节都读不出
    private(set) var calls: [(start: Int64, end: Int64)] = []

    func read(_ start: Int64, _ end: Int64,
              progress: ((Double) -> Void)?) throws -> (data: Data, actualEnd: Int64) {
        calls.append((start, end))
        if deadStarts.contains(start) { return (Data(), start) }
        let actualEnd = shortTo[start] ?? end
        guard actualEnd > start else { return (Data(), start) }
        let n = Int(actualEnd - start)
        // 每扇区首字节放一个非零值，便于断言这段落在了哪个扇区上（和真适配器一样按扇区给字节）
        var bytes = [UInt8](repeating: 0, count: n * 2048)
        for i in 0..<n { bytes[i * 2048] = UInt8((start + Int64(i)) % 251) + 1 }
        let data = Data(bytes)
        progress?(1)
        return (data, actualEnd)
    }
}

let mirrorRoot = FileManager.default.temporaryDirectory
    .appendingPathComponent("castburn-mirror-selftest", isDirectory: true)
try? FileManager.default.removeItem(at: mirrorRoot)

func mirrorConfig(_ tag: String, margin: Int64 = 0) -> DiscMirror.Config {
    DiscMirror.Config(cacheDir: mirrorRoot.appendingPathComponent(tag, isDirectory: true), margin: margin)
}

func mirrorByte(_ path: String, _ sector: Int64) -> Int? {
    guard let fh = FileHandle(forReadingAtPath: path) else { return nil }
    defer { fh.closeFile() }
    fh.seek(toFileOffset: UInt64(sector) * 2048)
    let d = fh.readData(ofLength: 1)
    return d.isEmpty ? nil : Int(d[0])
}

func mirrorSize(_ path: String) -> Int64 {
    guard let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? Int else { return -1 }
    return Int64(size)
}

/// 跑一次并取错误文案：文案规则用引擎的 `UserText`（与 GUI/probe 同一处，票 #17）。
func engineErrorText(_ body: () throws -> Void) -> String {
    do { try body(); return "" }
    catch { return UserText.text(for: error) }
}

let mirrorNode = DiscNode(rawName: "/dev/disk4")!
let pat: (Int64) -> Int = { Int($0 % 251) + 1 }

let mk1 = FakeSectors()
var mk1Progress = -1.0
let img1 = try? DiscMirror.make(node: mirrorNode,
                                tracks: [track("0", 320), track("93952", 432)],
                                capacityEnd: nil, reader: mk1, config: mirrorConfig("seq"),
                                progress: { mk1Progress = $0 })
let p1 = img1?.imagePath ?? ""
check("make 按 track 顺序向接缝要字节",
      mk1.calls.map { "\($0.start)-\($0.end)" } == ["0-320", "93952-94384"])   // 与 blockRanges 给的区间一致
check("make 镜像总长按计划末端（保留后续 session 的可寻址布局）", mirrorSize(p1) == 94384 * 2048)
check("make 首段落在自己的扇区上", mirrorByte(p1, 0) == pat(0))
check("make 后段落在自己的扇区上（不是紧接首段之后）",
      mirrorByte(p1, 93952) == pat(93952) && mirrorByte(p1, 94383) == pat(94383))
check("make 间隙零填充", mirrorByte(p1, 500) == 0 && mirrorByte(p1, 93900) == 0)
check("make 进度收尾到 1", mk1Progress == 1)

// 首 track 的 CDBOW 长度是假值（65264），真字节只到 320：短读不能致命，也不能错位续写
let mk2 = FakeSectors()
mk2.shortTo = [0: 320]   // 首 track 的 CDBOW 长度是假值（65264），真字节只到 320
let img2 = try? DiscMirror.make(node: mirrorNode,
                                tracks: [track("0", 65264), track("93952", 432)],
                                capacityEnd: nil, reader: mk2, config: mirrorConfig("short"))
let p2 = img2?.imagePath ?? ""
check("make 短读不致命：后续 track 照样要字节", mk2.calls.count == 2)
check("make 短读后仍按 max(end) 布局",
      mirrorSize(p2) == 94384 * 2048 && mirrorByte(p2, 93952) == pat(93952))
check("make 短读处零填充（不是错位续写）", mirrorByte(p2, 400) == 0)

let cfgCache = mirrorConfig("cache")
let img3a = try? DiscMirror.make(node: mirrorNode, tracks: [track("0", 320), track("93952", 432)],
                                 capacityEnd: nil, reader: FakeSectors(), config: cfgCache)
let mk3b = FakeSectors()
let img3b = try? DiscMirror.make(node: mirrorNode, tracks: [track("0", 320), track("93952", 432)],
                                 capacityEnd: nil, reader: mk3b, config: cfgCache)
check("make 同 track 布局第二次直接吃缓存",
      img3a?.fromCache == false && img3b?.fromCache == true && mk3b.calls.isEmpty)
let mk3c = FakeSectors()
let img3c = try? DiscMirror.make(node: mirrorNode, tracks: [track("0", 640), track("93952", 432)],
                                 capacityEnd: nil, reader: mk3c, config: cfgCache)
check("make track 变了就换缓存名重读", img3c?.fromCache == false && mk3c.calls.count == 2)

let mk4 = FakeSectors()
mk4.deadStarts = [93952]
check("make 某段一个字节都读不出 → 报错，不出半张镜像",
      engineErrorText { _ = try DiscMirror.make(node: mirrorNode,
                                                tracks: [track("0", 320), track("93952", 432)],
                                                capacityEnd: nil, reader: mk4, config: mirrorConfig("dead")) }
        .contains("读不出扇区 93952 起的数据"))
check("make 没有有效 track → 报错且不碰字节",
      engineErrorText { _ = try DiscMirror.make(node: mirrorNode,
                                                tracks: [emptyTrack("218800", 2079088)],
                                                capacityEnd: nil, reader: FakeSectors(), config: mirrorConfig("empty")) }
        .contains("没有有效 track"))
check("make 空间闸门按 Config.margin 生效",
      engineErrorText { _ = try DiscMirror.make(node: mirrorNode,
                                                tracks: [track("0", 320), track("93952", 432)],
                                                capacityEnd: nil, reader: FakeSectors(),
                                                config: mirrorConfig("space", margin: Int64.max / 4)) }
        .contains("磁盘空间不足"))

try? FileManager.default.removeItem(at: mirrorRoot)   // 收尾：不给用户留临时镜像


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

// ── MergedDiscView：合并视图（票 #04 变体 B「最新覆盖的扁平合并」）──

func dentry(_ path: String, _ dir: Bool = false, _ size: Int64 = 10) -> DiscEntry {
    DiscEntry(path: path, isDirectory: dir, sizeBytes: size)
}

let msSessions = [DiscSession(index: 1, startSector: 0, sizeSectors: 320),
                  DiscSession(index: 2, startSector: 93952, sizeSectors: 18)]
let msTree: [Int: [DiscEntry]] = [
    1: [dentry("/", true), dentry("/a.txt"), dentry("/sub", true), dentry("/sub/b.txt")],
    2: [dentry("/", true), dentry("/a.txt", false, 99), dentry("/new", true), dentry("/new/d.txt"), dentry("/c.txt")],
]
let msView = MergedDiscView(sessions: msSessions, entriesBySession: msTree)

check("合并视图：一个路径只一行（所有 session 的路径并集）",
      msView.children(of: "/").map(\.path) == ["/new", "/sub", "/a.txt", "/c.txt"])
check("合并视图：文件夹在前 + 名字自然序",
      msView.children(of: "/").map(\.name) == ["new", "sub", "a.txt", "c.txt"])
check("合并视图：胜出版 = session 号最大者",
      msView.children(of: "/").first { $0.path == "/a.txt" }?.latestSession == 2)
check("合并视图：胜出版带的是那个 session 的数据（size 99 而非 10）",
      msView.children(of: "/").first { $0.path == "/a.txt" }?.latest.sizeBytes == 99)
check("合并视图：只在旧 session 出现的路径仍显示",
      msView.children(of: "/").first { $0.path == "/sub" }?.latestSession == 1)
check("合并视图：被覆盖的版本折叠进 olderVersions",
      msView.children(of: "/").first { $0.path == "/a.txt" }?.olderVersions.map(\.session) == [1])
check("合并视图：versions(of:) 按 session 升序",
      msView.versions(of: "/a.txt").map(\.session) == [1, 2])
check("合并视图：子目录可下钻（树来自更早的 session）",
      msView.children(of: "/sub").map(\.path) == ["/sub/b.txt"])
check("合并视图：后续 session 才有的目录可下钻",
      msView.children(of: "/new").map(\.path) == ["/new/d.txt"])
check("合并视图：盘上没有的路径 → 无版本、无子项",
      msView.versions(of: "/gone.txt").isEmpty && msView.children(of: "/gone.txt").isEmpty)
check("合并视图：session 起始扇区可查（导出计划要带）",
      msView.startLba(for: 2) == 93952 && msView.startLba(for: 3) == nil)
check("合并视图：读取失败的 session 不参与合并，其余照常",
      MergedDiscView(sessions: msSessions, entriesBySession: [1: msTree[1]!])
        .children(of: "/").first { $0.path == "/a.txt" }?.latestSession == 1)
check("合并视图：空视图不炸",
      MergedDiscView().children(of: "/").isEmpty && MergedDiscView().startLba(for: 1) == nil)

check("entryOrder：目录在前（合并视图与按 session 查看共用）",
      MergedDiscView.entryOrder(dentry("/d", true), dentry("/z")) &&
      !MergedDiscView.entryOrder(dentry("/z"), dentry("/d", true)))
check("entryOrder：名字自然序（b2 在 b10 前）",
      MergedDiscView.entryOrder(dentry("/b2.txt"), dentry("/b10.txt")))

let planLatest = msView.exportPlan(selecting: ["/a.txt", "/sub"], includeOldVersions: false)
check("导出计划：按 session 分 job，各从其胜出的 session 取",
      planLatest.map(\.session) == [1, 2])
check("导出计划：job 自带 session 起始扇区（GUI 不再查表）",
      planLatest.map(\.startLba) == [0, 93952])
check("导出计划：/sub 胜出于 S1、/a.txt 胜出于 S2 → 两个 job 各一项",
      planLatest.first(where: { $0.session == 1 })?.paths == ["/sub"] &&
      planLatest.first(where: { $0.session == 2 })?.paths == ["/a.txt"])
check("导出计划：最新版本按原路径导出（无子目录）",
      planLatest.allSatisfy { $0.subdir == "" })
let planOld = msView.exportPlan(selecting: ["/a.txt", "/sub"], includeOldVersions: true)
check("导出计划：含旧版本时多出 旧版本/session-N 的 job",
      planOld.count == 3 && planOld.last?.subdir == "旧版本/session-1" && planOld.last?.paths == ["/a.txt"])
check("导出计划：旧版本 job 排在最新 job 之后",
      planOld.prefix(2).allSatisfy { $0.subdir == "" })
check("旧版本子目录名由引擎命名",
      DiscExportPlan.oldVersionsSubdir(session: 3) == "旧版本/session-3")
check("导出计划：选中但盘上已查不到的路径直接跳过",
      msView.exportPlan(selecting: ["/a.txt", "/gone.txt"], includeOldVersions: false)
        .reduce(0) { $0 + $1.paths.count } == 1)
check("session 模式导出计划：单个 job、无子目录、路径已排序",
      DiscExportPlan.session(session: 2, startLba: 93952, selection: ["/c.txt", "/a.txt"])
      == [DiscExportJob(session: 2, startLba: 93952, subdir: "", paths: ["/a.txt", "/c.txt"])])
check("session 模式导出计划：空选择 → 无 job",
      DiscExportPlan.session(session: 2, startLba: 93952, selection: []).isEmpty)

// 类型冲突：同一路径在旧 session 是目录、更新的 session 里是文件 → 胜出版决定类型
let conflictView = MergedDiscView(sessions: msSessions, entriesBySession: [
    1: [dentry("/", true), dentry("/notes", true), dentry("/notes/a.txt")],
    2: [dentry("/", true), dentry("/notes")],
])
check("类型冲突：胜出版是文件 → 该行按文件显示",
      conflictView.children(of: "/").first { $0.path == "/notes" }?.isDirectory == false)
check("类型冲突：胜出版是文件 → 旧 session 的子项不再出现",
      conflictView.children(of: "/notes").isEmpty)
check("类型冲突：旧 session 的目录版本仍在版本列表里（「按 session 查看」照旧可见）",
      conflictView.versions(of: "/notes").map(\.session) == [1, 2] &&
      conflictView.versions(of: "/notes")[0].entry.isDirectory)
check("类型冲突：胜出版是目录 → 子项照常（对照）",
      MergedDiscView(sessions: msSessions, entriesBySession: [
          1: [dentry("/", true), dentry("/notes", true)],
          2: [dentry("/", true), dentry("/notes", true), dentry("/notes/b.txt")],
      ]).children(of: "/notes").map(\.path) == ["/notes/b.txt"])

// 嵌套选择去重：选了目录就不必再单独提它下面的选中项
check("导出计划：选中目录后其下的选中项不再重复计入",
      msView.exportPlan(selecting: ["/sub", "/sub/b.txt"], includeOldVersions: false)
      == [DiscExportJob(session: 1, startLba: 0, subdir: "", paths: ["/sub"])])
check("导出计划：父子分属不同 session 时不互删（各从其胜出的 session 取）",
      msView.exportPlan(selecting: ["/new", "/sub/b.txt"], includeOldVersions: false)
      == [DiscExportJob(session: 1, startLba: 0, subdir: "", paths: ["/sub/b.txt"]),
          DiscExportJob(session: 2, startLba: 93952, subdir: "", paths: ["/new"])])
check("session 模式导出计划：同样去嵌套",
      DiscExportPlan.session(session: 1, startLba: 0, selection: ["/sub", "/sub/b.txt"])
      == [DiscExportJob(session: 1, startLba: 0, subdir: "", paths: ["/sub"])])
check("导出计划：旁支同名不误删（/a 与 /ab 不是父子）",
      DiscExportPlan.session(session: 1, startLba: 0, selection: ["/a", "/a/x", "/ab"])
      == [DiscExportJob(session: 1, startLba: 0, subdir: "", paths: ["/a", "/ab"])])
check("导出计划：多层嵌套只留最上层",
      DiscExportPlan.session(session: 1, startLba: 0, selection: ["/a", "/a/b", "/a/b/c"])
      == [DiscExportJob(session: 1, startLba: 0, subdir: "", paths: ["/a"])])

// ── BurnLog：刻录日志 ───────────────────────────────────────

check("BurnLog.latest 挑最新 burn-*.log",
      BurnLog.latest(["burn-20261209-080000.log", "burn-20261209-081500.log", "notes.txt"]) == "burn-20261209-081500.log")
check("BurnLog.latest 忽略非日志文件",
      BurnLog.latest(["old.iso", "burn-20261209-080000"]) == nil)
check("BurnLog.latest 空清单 → nil", BurnLog.latest([]) == nil)

let logDir = FileManager.default.temporaryDirectory
    .appendingPathComponent("castburn-selftest-logs-\(UUID().uuidString)")
let testLog = BurnLog(directory: logDir)
testLog.log("hello")
testLog.log("tail\n")
testLog.close()
let logContent = testLog.fileURL.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
check("BurnLog 写入文件且内容齐全", logContent.contains("hello") && logContent.contains("tail"))
check("BurnLog 文件名 burn-*.log",
      testLog.fileURL.map { $0.lastPathComponent.hasPrefix("burn-") && $0.lastPathComponent.hasSuffix(".log") } ?? false)
check("BurnLog 日志行带 HH:mm:ss.SSS 前缀",
      logContent.split(separator: "\n").first.map { $0.count >= 12 && $0[2] == ":" && $0[5] == ":" } ?? false)
try? FileManager.default.removeItem(at: logDir)

print(failures == 0 ? "\n全部通过 — checks: \(checks)" : "\n\(failures) 个失败 / checks: \(checks)")
exit(failures == 0 ? 0 : 1)
