# castBurn v1 规格

日期：2026-07-01。来源：grill 访谈（三轮，全问闭环）+ 调研 `docs/research/multi-session-udf-macos.md`。

## 目标

macOS 原生 GUI 数据光盘刻录工具。核心差异化能力：**multi-session UDF 追刻**（向已刻录但未关闭的 UDF 数据盘追加文件）。

## 背景

- 动机：Mac 上刻录软件（Burn.app 用户实测）均不支持向已刻数据盘追加；追刻只能在 Windows"U盘模式"下做。
- 技术路线：调研结论 CDBOW（DiscRecording.framework）为主引擎，Homebrew `cdrtools`（cdrecord）为后备。详见调研报告。

## 范围

**In v1：**
- CD-R/-RW、DVD±R/±RW（不含蓝光）
- UDF 1.02 数据盘，multi-session
- 追刻（追加文件/文件夹）；首次拷贝自动完成首 session 初始化（用户无感知）
- 盘状态展示：未插入光驱 / 无盘 / 空白盘 / 可追刻（含剩余容量）/ 已关闭 / 不支持
- 明确提示：本工具不支持删除已刻文件

**Out of v1：** 蓝光、删除/关闭盘、ISO 镜像刻录、音频轨、加密、Windows 侧功能、软件分发签名。

## 验收

- Mac 上可写首 session、可追刻、Mac 上可读回
- **Windows 可读**（硬性验收）
- "Windows 可继续追刻"：预期行为，不进验收清单（无 Windows 测试机；用户有机器时补测）

## 交互模型

- 单一动词：**拷贝文件**（拖入文件/文件夹）
- 界面主视图 = 盘状态 + 拷贝操作 + 进度
- 追刻约束提示：只能追加，不能删除；盘关闭后不再接受

## 技术决策

| 决策 | 选择 | 理由 |
|---|---|---|
| 引擎 | CDBOW（DiscRecording.framework） | SDK 头文件声明 multi-session burn + 完整 UDF 键集（kDRUDF*），零 deprecation；无需第三方依赖 |
| 后备引擎 | Homebrew `cdrtools` | 存在且 bottled（3.02a09）；cdrecord 对 CD multi-session 有长期支持 |
| 构建 | Swift 6.3.3 + SPM（CLT） | 本机无完整 Xcode；GUI 开发用 SPM executable 跑 SwiftUI；打包阶段再包 .xcodeproj |
| 架构 | `CastBurnEngine`（引擎模块）+ `castburn`（SwiftUI GUI）+ `castburn-probe`（CLI 原型） | 原型先行验证三实验；UI 不直接碰 CDBOW |
| 文件系统 | ISO9660 + Joliet + RockRidge（2026-12-09 修订） | 实测 CDBOW 与 `mkisofs -udf` 都非纯 UDF；`-udf` 写 UTF-8 字节但 PVD 声明 Latin-1，macOS 挂载中文文件名乱码（`-J` Joliet 两路线均正确）；Joliet 为 macOS/Windows 原生支持 |

## 验收实验（需外置光驱 + 空白 CD-R/DVD±R）

1. ① 读已有 multi-session UDF 盘的 session 布局（DRSession 内省）
2. ② 向空白盘写首 UDF session（kDRUDFWriteVersion = 1.02）
3. ③ 同一盘追刻第二 session（volume descriptor 序号延续）

全绿 → 架构定案。任一红 → 回退评估 `cdrtools`。
**当前无外置光驱**：代码可全量编写，实验需用户接上光驱后执行（`castburn-probe`）。

## 关键风险

1. CDBOW 文档陈旧：API 存在 ≠ 行为被文档化；DVD±R 上 UDF multi-session 行为必须实验回答。
2. volume descriptor 簿记是应用责任：`kDRUDFVolumeSequenceNumber` / `kDRUDFMaxVolumeSequenceNumber` 须从已刻 session 正确读出并延续——跨平台兼容的核心与最易出 bug 处。
3. 无外网：CDBOW 社区坑点、竞品能力未核实，待有网补证。

## 目录结构

```
Sources/
  CastBurnEngine/   # CDBOW 薄封装：设备监控、session 内省、UDF burn 编排
  castburn/         # SwiftUI GUI 应用
  castburn-probe/   # CLI：三实验 + 盘布局 dump
Tests/
  CastBurnEngineTests/
docs/
  research/multi-session-udf-macos.md
  specs/castburn-v1.md   # 本文件
```
