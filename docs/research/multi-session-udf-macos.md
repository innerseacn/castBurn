# 调研报告：macOS 上 multi-session UDF 追刻的可行性

日期：2026-07（本机 macOS 26.6.2, Apple Silicon, CLT SDK）
方法：纯本地证据（SDK 头文件、`man`、`brew info`）。**本机无外网**，所有 Web 来源无法核实，凡涉及网络知识均显式标注。

## Verdict

**可行，首选路径是 Apple 原生 DiscRecording 框架（CDBOW）**：SDK 头文件明确声明 multi-session burn 与完整 UDF 写入键集，核心烧录/设备头文件零 deprecation。不需要依赖第三方刻录引擎。最大风险不是 API 存在性，而是**本机无光驱**——一切结论必须在真实 CD-R/DVD±R 介质上烧录验证后才能定案。

## 逐项发现

### 1. DiscRecording.framework (CDBOW) — ✅ 原生支持 UDF + multi-session

头文件位置：`/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk/System/Library/Frameworks/DiscRecording.framework/Versions/A/Headers/`

- **multi-session burn 显式声明**：
  - `DRCoreBurn.h:87`：*"For a multisession burn, the layout must be a valid CFArray object containing…"*
  - `DRBurn.h:101,708`：*"For a multi-session burn, layout must be a valid NSArray containing…"*，并列 single-session multi-track / single-track 两种模式
- **UDF 写入键集完整**（`DRContentProperties.h:230-464`）：`kDRUDF`（文件名/属性）、`kDRUDFWriteVersion`（1.02 / 1.50 两档）、`kDRUDFPrimaryVolumeDescriptorNumber`、`kDRUDFVolumeSequenceNumber`、`kDRUDFMaxVolumeSequenceNumber`（跨 session 的 volume descriptor 序号管理——追刻兼容性的关键）、`kDRUDFInterchangeLevel`、`kDRUDFVolumeSetIdentifier`、`kDRUDFApplicationIdentifierSuffix` 等
- **session 内省**：`DRSession.h` 独立头文件存在，`DRSession` 在 `DRCoreTrack.h` / `DRTrack.h` / `DRCoreDevice.h` / `DRDevice.h` 中被引用——读取已有盘的 session 布局是 API 能力
- **deprecation 状态**：`DRCoreBurn.h` / `DRBurn.h` / `DRCoreDevice.h` / `DRDevice.h` 零 `OSX_DEPRECATED` 标记；仅 4 个 10.2 年代的旧构造器废弃（10.14 起），均有现代 URL-based 替代（如 `DRFileCreateRealWithURL`）。API 表面是现役的。

### 2. drutil — 够用不着

`man drutil`：动词含 `burn`（唯一写入动词）、`dumpudf` / `dumpiso` / `trackinfo` / `discinfo`（读取侧）。CLI 层不暴露 multi-session / UDF 选项——但 drutil 只是同一框架的薄封装，框架本身才是 API 面。

### 3. Homebrew 刻录工具链 — 状态混合

| 包 | 状态 |
|---|---|
| `cdrtools` | ✅ 存在，3.02a09，bottled，"CD/DVD/Blu-ray premastering and recording software"（cdrecord/growisofs） |
| `xorriso` | ✅ 存在，1.5.8，bottled（ISO9660+RR **镜像**工具，不做物理刻录） |
| `cdrkit` | ❌ 无此 formula |
| `libburn` / `cdrecord` / `cdrecord-clv2` | ❌ 无 |

→ 若 CDBOW 实证失败，`cdrtools` 是现成后备（cdrecord 对 CD 的 multi-session 追刻有长期支持记录；DVD±R 的 UDF 追刻需实测）。**未安装，只查了 availability。**

### 4. 现有 GUI 刻录软件 — 未核实（无外网）

- Burn.app（本机已安装，用户实测）：**不支持向已刻录数据盘追加**（用户一手反馈，m00054）
- InfraRecorder / Roxio Toast 的能力：无外网，无法核实。待有网环境补。

### 5. Windows "Live File System" 布局 — 基于既有知识，未在本机核实

- Windows 初始化光盘选"U盘模式"写的是 **multi-session UDF**（纯 UDF，非 ISO9660 混合）；每次写入开新 session；CD-R 上只能追加不能删除，CD-RW 上可删除。
- 推论：第三方工具写出**标准 multi-session UDF**（volume descriptor 序号正确延续）的盘，Windows 应能识别并继续追刻。此推论需在 Windows 机器上实测确认。

## Key risks

1. **本机无光驱**（`diskutil list` 确认只有 APFS SSD）——所有"可行"结论停留在 API 声明层面。开发需要用户接入一台外接 USB 光驱，且需要消耗空白 CD-R/DVD±R 做破坏性测试。
2. **CDBOW 文档陈旧**：API 存在 ≠ 行为被文档化。UDF multi-session 在 **DVD±R** 上的实际行为（CD 上历史证据充分，DVD 上少）必须靠烧录实验回答。
3. **volume descriptor 簿记是应用的责任**：跨 session 的 `kDRUDFVolumeSequenceNumber` / `kDRUDFMaxVolumeSequenceNumber` 必须从已刻 session 正确读出并延续——这正是"Mac 刻的盘 Windows 能继续写"的技术核心，也是最容易出兼容 bug 的地方。
4. **无外网**：Windows LFS 细节、竞品能力、CDBOW 社区坑点报告均待补证。

## 推荐技术路径

1. **原型先行（先于 GUI）**：一个最小的 Swift CLI 原型，回答三个实验问题：
   - ① 读一块已有 multi-session UDF 盘的 session 布局（`DRSession` 内省）
   - ② 往空白 CD-R / DVD±R 写第一个 UDF session（纯 UDF，`kDRUDFWriteVersion` = 1.02 起步）
   - ③ 往同一盘写第二个 session（volume descriptor 序号延续）
   三个都绿，架构定案；任何一个红，回退评估 `cdrtools`。
2. **引擎层**：CDBOW 用 Swift 薄封装（Objective-C interop，CF 类型桥接）。UI 不直接碰 DiscRecording。
3. **GUI 后行**：原型绿了再开 SwiftUI 界面（盘状态 + 拖拽拷贝 + 追刻进度），对应 GLOSSARY.md 的"拷贝文件"单一动词。
4. **验收门槛**：v1 验收 = Mac 上可写可追刻 + Windows 可读；"Windows 可继续追刻"作预期行为、有 Windows 机器时补测。

## 待办（需外网/真机）

- [ ] Windows 机器实测：Mac 写的盘能否被 Windows 识别并追刻
- [ ] 有网时核实：Burn/InfraRecorder/Toast 的 multi-session 能力、CDBOW 已知坑点
- [ ] 外接光驱到位后跑原型三实验
