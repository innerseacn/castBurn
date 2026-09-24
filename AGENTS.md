# AGENTS.md

## Agent skills

### Issue tracker

Issues live as local markdown files under `.scratch/<feature>/`. See `docs/agents/issue-tracker.md`.

### Triage labels

Default five-role vocabulary; label strings equal the role names. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: one `CONTEXT.md` + `docs/adr/` at the repo root. See `docs/agents/domain.md`.

## 项目状态（截至 2026-09-24，新盘实验后）

> 规格：`docs/specs/castburn-v1.md`；调研：`docs/research/multi-session-udf-macos.md`。本节是进度账本，动任何工作前先读这里。

### 已完成

- 工程搭建：SPM 项目（Apple Swift 6.3.3 + CLT），4 个目标编译全绿：
  - `Sources/CastBurnEngine/`（引擎模块；DiscRecording/CDBOW 唯一触点在 `CDBOW.swift`，UI/CLI 不直接 import 框架）
  - `Sources/castburn/`（SwiftUI GUI）、`Sources/castburn-probe/`（诊断 CLI）、`Sources/selftest/`（自测，12 项断言全过）
- 真机验证（外置光驱 HL-DT-ST DVDRAM GT33N + CMC MAG DVD-R）：
  - 实验① 读盘布局 ✅（open multi-session 盘）
  - 实验② 空白盘首写 ✅（写入 + verify + Mac 端读回：挂载 `/Volumes/CASTBURN`，`cmp` 逐字节一致）
- GUI 三处 bug 已修：burning 阶段 `percent = -1` 钳制、onDrop 时序、失败时展示 CDBOW 原始状态字典（详见 README「已知行为」）

### 未完成（按优先级）

1. **追刻（核心差异化能力）被卡**：DiscRecording 系统框架在 DVD 首写后密封光盘——`setAppendable(true)`（DRBurn.h 官方语义）对 DVD-R 未生效，写后 Space Free=0、盘已关闭；Apple 自家 `drutil` 追刻同类盘也失败。路线三选一，用户尚未拍板：
   - A：有网后获取 CDBOW 源码（github.com/ka3de2/CDBOW）排查/修补框架密封行为
   - B：换后备引擎 `cdrtools`（`brew install cdrtools` 的 cdrecord；尚未安装）
   - C：降级单 session 产品（每次空白光盘一次写全部文件）
2. Windows 端可读验收（规格硬性项；需 Windows 测试机）
3. Windows 端可继续追刻验证（规格预期项，机器到位后补测）
4. 打包：.xcodeproj / .app bundle（规格：打包阶段再做）
5. 可选：再花一张空白盘复验密封行为（确认 100% 可复现）

### 完成工作需要的前置条件

| 工作 | 前置 |
|---|---|
| 路线 A 排查密封 | 网络（当前 GitHub 直连 + ally 代理隧道均不通）+ CDBOW 源码 |
| 路线 B 换 cdrtools | 网络（brew 下载）+ 空白 DVD-R |
| Windows 验收 | Windows 测试机 + 本工具写入的盘 |
| 任何真机实验 | 外置光驱 + 用户插盘（用前必须先提示用户） |

### 踩坑与避免（本 session 实测，2026-09-24）

**CDBOW API——旧文档过时，写解析前先真机 dump：**
1. 新版 CDBOW 头文件键全是 `NSString* const`（Swift 直接 String）；旧文档说是 `CFStringRef`。不要写 CFString 转换 helper。
2. `status()` 的 track 信息：`DRDeviceTrackRefsKey` = DRTrack 对象数组（首选），`DRDeviceTrackInfoKey` = 字典（兜底）；旧文档说是字典。
3. session format 新版是 `NSNumber`（0=data, 1=audio），旧版是 String。
4. track 的 packet size 键是 `DRBlockSizeKey`；旧文档的 `trackPacketSizeKey` 不存在。
5. status 字典存在非字符串键（DRTrack 对象作 key）→ `NSJSONSerialization` 直接崩（objc_exception）；用 `dumpCDBOW` 递归打印（probe 已内置）。
   避免：对任何 CDBOW 字典，先跑 `castburn-probe` 的 raw dump 看真实键/类型再写解析，别信文档。

**盘状态：**
6. CDBOW 对「已刻但未关闭」的盘同时报 `mediaIsBlank=true` + `mediaIsAppendable=true` → `DiscStatus.classify` 必须先判 `appendable && sessionCount>0` 再判 blank（有 selftest 覆盖），不要调换顺序。
7. GT33N 在 burning 阶段报 `percent = -1`（不回报百分比）→ GUI 钳到 0，只展示阶段。
8. 9/18「法律法规.zip」旧盘是坏盘：session 1 `trackSize=65264` 但内核 `lastRecordedAddress=1119`（实际只刻了 1119 扇区）→ 其上追刻报 `Invalid packet size`（SCSI sense 05/0x64 0x01），drutil 对照同样失败。是盘的问题，不是代码问题。
   避免：验收盘用「新空白盘 + 本工具首写」保证 session 1 干净；别用来源不明的 open 盘。

**框架行为（当前核心卡点）：**
9. 新空白 DVD-R 首写 + verify 通过，但写后盘被密封（Space Free=0、closed、800 blocks used）。即 DiscRecording 框架本身密封 DVD——追刻的唯一阻塞，解法见「未完成 1」。

**构建与测试：**
10. 本机 CLT（Apple Swift 6.3.3）没有 XCTest/swift-testing 模块（`import Testing`/`import XCTest` 均 no such module）→ 自测用 `selftest` 可执行目标（纯断言 + 退出码 0/1），不用 SPM testTarget。
11. replace/insert 编辑多次弄丢收尾 `}`（`poll()`、`rawStatus()`），还有一次占位行混入文件 → 每批编辑后检查 diff；真机实验前必须 `swift build` + `swift run selftest` 全绿。

**drutil（诊断工具用法）：**
12. `drutil -drive /dev/diskN` 报 "Could not find a valid device"；必须用 `-drive external`。
13. `drutil burn` 只接受镜像（dmg/iso/cue+bin/toc），普通文件拒收；普通文件先 `hdiutil makehybrid -o x.iso .` 做镜像。
14. drutil 追刻 DVD multi-session 也失败（"The disc drive didn't respond properly and can't recover or retry."）——可作对照实验，证明是框架层问题而非用法问题。

**环境：**
15. 当前无外网：GitHub 直连、ally 代理隧道、brew 下载均不可达。任何需要网络的活（拉 CDBOW 源码、装 cdrtools、线上调研）一律挂起并提示用户，不要反复重试。
16. 真机实验需要用户物理插盘/插光驱，用前必须先提示，不要假设盘在位。
