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

let burnFirst = RouteB.burnArgs(image: "/x.iso", append: false)
check("首写含 -waiti -multi -data",
      burnFirst.contains("-waiti") && burnFirst.contains("-multi") && burnFirst.contains("-data"))
check("首写不带 -force", !burnFirst.contains("-force"))
check("追刻加 -force", RouteB.burnArgs(image: "/x.iso", append: true).contains("-force"))

check("首写无需 -fix", RouteB.fixArgs(append: false) == nil)
check("追刻须 -waiti -force -fix", RouteB.fixArgs(append: true) == ["-waiti", "-force", "-fix"])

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
let treeArgs = DiscReader.treeArgs(target: "/dev/disk4", session: 2)
check("treeArgs 含 -load session 2", treeArgs.prefix(5) == ["-indev", "/dev/disk4", "-load", "session", "2"])
check("treeArgs 同跑 lsdl 与 show_time mus",
      treeArgs.contains("lsdl") && treeArgs.contains("show_time") && treeArgs.contains("mus"))

let exArgs = DiscReader.extractArgs(target: "/dev/disk4", session: 2, items: ["/a.txt", "/sub"], dest: "/tmp/d")
check("extractArgs 允许覆盖", exArgs.prefix(2) == ["-osirrox", "on:o_excl_off"])
check("extractArgs 保结构（dest+盘内路径）",
      exArgs.suffix(6) == ["-extract", "/a.txt", "/tmp/d/a.txt", "-extract", "/sub", "/tmp/d/sub"])

check("服务在线判定（xorrisoPath 与 available 一致）",
      (DiscReader.xorrisoPath != nil) == DiscReader.available)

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
