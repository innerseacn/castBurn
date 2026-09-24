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

print(failures == 0 ? "\n全部通过" : "\n\(failures) 个失败")
exit(failures == 0 ? 0 : 1)
