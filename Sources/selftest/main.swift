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
