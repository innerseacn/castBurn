<div align="center">
  <img src="icon.jpeg" width="128" height="128" alt="castBurn icon" />
  <h1>castBurn</h1>
  <p><strong>往光盘里<em>追加</em>文件，而不是重写整张盘。</strong><br/>
  macOS 原生数据光盘刻录工具：向已刻录但未关闭的 CD/DVD 继续写入。只能追加，不能删除已刻文件。</p>
  <p>
    <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0-blue.svg" alt="License: GPL-3.0" /></a>
    <img src="https://img.shields.io/badge/platform-macOS%2014%2B-lightgrey" alt="Platform: macOS 14+" />
    <img src="https://img.shields.io/badge/Swift-6.x-F05138?logo=swift&logoColor=white" alt="Swift" />
    <img src="https://img.shields.io/badge/dependencies-none-green" alt="Zero Swift dependencies" />
    <img src="https://img.shields.io/badge/selftest-94%20checks-brightgreen" alt="94 selftest checks" />
    <img src="https://img.shields.io/badge/status-alpha-orange" alt="Status: alpha" />
  </p>
</div>

---

## 为什么做这个

Mac 上的刻录软件（用户实测：Burn.app）**都不支持向已刻录的数据盘追加文件** —— 追刻在桌面端只有 Windows「U 盘模式」有。
castBurn 把追刻做成一个动词：**拖入文件 → 拷贝到光盘**，首次拷贝自动完成首 session 初始化，用户不需要懂 session/UDF。

技术底座是 Apple 自带的 [DiscRecording.framework](https://developer.apple.com/documentation/discrecording)（本仓旧称 **CDBOW**），
后备引擎是 Homebrew `cdrtools`（`mkisofs` + `cdrecord`）—— 因为框架对 DVD 只有 DAO 一种写策略，写完就封盘。

## 特性

- **追刻（multi-session UDF）** —— 向 `appendable` 的盘追加文件/文件夹，不重写已有内容。
- **双引擎，自动选择** —— 框架（DiscRecording）与路线 B（`cdrecord -multi`）；GUI 里可手动指定。
- **自带读盘浏览器** —— 绕过 macOS「多 session 只挂第一个 session」的限制：session 切换、面包屑、多选导出、读取进度。
- **盘状态一目了然** —— 无光驱 / 无盘 / 空白盘 / 可追刻（含剩余容量）/ 已关闭 / 不支持。
- **诊断 CLI** —— `castburn-probe`：设备与盘布局 dump、写能力键、读盘树、导出、`dev=` 地址派生。
- **94 项纯函数自测，不需要光驱** —— 命令行组装、状态分类、盘树解析全是可测纯函数。
- **SwiftPM 零第三方依赖** —— GUI 只依赖 SwiftUI + 自家引擎模块；框架调用集中在引擎层。
- **无需 Xcode** —— 命令行工具链即可构建，打包脚本产出可双击的 `dist/castBurn.app`。

## 目录

- [环境要求](#环境要求)
- [快速开始](#快速开始)
- [GUI 用法](#gui-用法)
- [诊断 CLI](#诊断-cli)
- [工作原理](#工作原理)
- [当前状态](#当前状态)
- [已知限制](#已知限制)
- [测试](#测试)
- [仓库结构](#仓库结构)
- [贡献](#贡献)
- [许可证](#许可证)

## 环境要求

| | 要求 |
|---|---|
| 系统 | macOS 14+ |
| 工具链 | Xcode Command Line Tools（Swift 6.x，`swift-tools-version: 5.10`）；**不需要完整 Xcode** |
| 追刻（路线 B） | `brew install cdrtools`（实测 3.02a09：`mkisofs` + `cdrecord`） |
| 读盘浏览器 | `brew install xorriso`（实测 1.5.8） |
| 硬件 | 内置或外置光盘刻录机 + CD-R/-RW、DVD±R/±RW |

> 蓝光不在 v1 范围内。

## 快速开始

```bash
swift build                        # 构建全部目标
swift run selftest                 # 94 项纯函数断言（无需光驱，退出码 0/1）
swift run castburn                 # 运行 GUI（SwiftUI WindowGroup，终端进程）
swift run castburn-probe devices   # 列出刻录设备与盘状态
./scripts/package-app.sh           # 打包 dist/castBurn.app（release + ad-hoc 签名，可双击）
```

## GUI 用法

主界面只有一件事：**盘状态 + 待刻录列表 + 「拷贝到光盘」**。

1. 插盘。顶栏显示设备与盘状态（含剩余容量）。
2. 拖入文件/文件夹（或「选择文件…」）。列表左右分栏：左边顶层条目，右边该条目的目录内容与文件信息。
3. 点「拷贝到光盘」。进度按阶段展示（准备 / 刻录 / 校验 / 完成），成功后显示绿色「刻录完成」。
4. 「浏览光盘内容…」打开读盘浏览器，「弹出光盘」安全弹出（挂载中会先解挂）。

**引擎选择**（顶栏「引擎」）：

| 选项 | 行为 |
|---|---|
| 自动（缺省） | 可追刻的盘 / 空白 DVD → `cdrecord`（框架会把 DVD 写完封盘）；空白 CD → DiscRecording 框架 |
| CDBOW（框架） | 强制走 Apple DiscRecording |
| cdrecord（路线 B） | 强制走 `mkisofs` + `cdrecord -multi` |

## 诊断 CLI

```bash
swift run castburn-probe devices                 # 设备与盘状态
swift run castburn-probe caps [diskN]            # 写能力键（CanWrite*/Strategy/Profile）
swift run castburn-probe disc [diskN]            # session/track 布局
swift run castburn-probe burn <路径>...          # 写一个 UDF session（--bsd diskN / --no-verify）
swift run castburn-probe disc-tree               # 列 session + 最新 session 的目录树
swift run castburn-probe disc-tree --session 2   # 指定 session
swift run castburn-probe disc-tree --extract /sub /tmp   # 导出盘内路径（保留目录结构）
swift run castburn-probe disc-tree --indev x.iso # 直接读镜像文件（不需要驱动器）
swift run castburn-probe devaddr                 # 设备 → cdrecord/readcd 的 dev= 地址 + INQUIRY
swift run castburn-probe tray <close|eject>      # 软件开关托盘（让光驱刷新盘结构缓存）
```

## 工作原理

### 目标划分

| 目标 | 职责 |
|---|---|
| `Sources/CastBurnEngine/` | 引擎：盘探测与状态分类（`DiscStatus`）、框架烧录（`Burner`）、路线 B（`RouteB`）、读盘（`DiscReader`）、镜像与块读取（`DiscImage`）、框架键值辅助（`CDBOW`） |
| `Sources/castburn/` | SwiftUI GUI（主界面 + 读盘浏览器）；**不 import DiscRecording**，只用引擎的值类型 API |
| `Sources/castburn-probe/` | 诊断 CLI |
| `Sources/selftest/` | 自测可执行目标（本机 CLT 无 XCTest / swift-testing，故不用 SPM test target） |

约 3.8k 行 Swift。

### 写：为什么需要两个引擎

Apple 框架对 DVD 只提供 DAO 写策略（`DRBurnStrategyKey` 只有 `CDTAO`/`CDSAO`/`DVDDAO`/`BDDAO`，
`DRDevice.h` 的 DVD 写能力键只有 `DRDeviceCanWriteDVDDAOKey`，没有任何 incremental / packet 模式）
→ **空白 DVD 经框架写完必然封盘**，之后无法追刻。所以：

- 空白 CD → 框架（CDTAO，实测首写 + 校验 + Mac 读回一致）；
- 空白 DVD / 已可追刻的盘 → 路线 B：`mkisofs -J -r` 出镜像（Joliet：中文文件名 macOS/Windows 不乱码） → `cdrecord -multi` 首写 →
  追刻加 `-force`（绕开 cdrecord 读已写盘 rzone 归零的已知 bug）→ 每段写完 `cdrecord -fix`（不关盘，盘仍 `appendable`）。

### 读：为什么绕开挂载

macOS 对 write-once 盘的多 session **固定挂第一个 session**（UDF 与纯 ISO9660 都一样），
后续 session 在系统里既不可见也不可达（`mount_cd9660 -o session=` 不被支持）。
本工具的读盘浏览器不依赖挂载：

1. 按 track 分段直读 `/dev/rdiskN`（挂载态即可，免 SCSI 独占；首 track 用驱动器自报末端钳制，避免读到预留区卡死）；
2. 零填充拼装成稀疏镜像（缓存于 `~/Library/Caches/dev.castburn/`，按盘 + 已用长度命名）；
3. 交给 `xorriso` 读镜像：`-toc` 列 session、`-load lba <startSector>` 加载任意 session、`-osirrox on -extract` 导出。

> Homebrew 的 xorriso 在 macOS 是 sg-dummy 编译（libburn 没有 Darwin MMC 后端），**读不了真驱动器**；
> `/dev/diskN` 普通用户也不可读。这就是必须先拿到块级镜像的原因。

## 当前状态

| 能力 | 状态 | 依据 |
|---|---|---|
| 空白 CD-R 首写 + 校验 + Mac 读回 | ✅ 真机通过 | 框架（CDBOW）路径 |
| 空白 DVD-R 首写 | ✅ 真机通过 | 路线 B |
| DVD-R 连续追刻（写端） | ✅ 真机通过（实测到 4 个 session） | `cdrecord -multi` / `-force` / `-fix` |
| 追刻内容在 Mac 上可读 | ✅ 真机通过（本工具读盘浏览器，2 session 盘） | 分段直读 + `-load lba`；导出件 `unzip -t` 全通过 |
| 系统 Finder 挂载后续 session | ❌ 系统行为，非本工具可解 | macOS 对 write-once 多 session 只挂第一个 |
| 框架在 DVD 上追刻 | ❌ 结构性判死 | 头文件只有 DAO 策略、无 incremental 能力键 |
| Windows 可读验收 | ⏳ 待 Windows 测试机 | 规格硬性验收项 |
| Windows 可继续追刻 | ⏳ 预期行为，待补测 | — |
| 蓝光 / 删除已刻文件 / 关闭盘 / ISO 镜像刻录 / 音频轨 | 🚫 不在 v1 范围 | 见 `docs/specs/castburn-v1.md` |

## 已知限制

- **只能追加，不能删除。**已刻文件在物理上不可撤回，界面上也不提供删除。
- **烧录开始后不能中断。**`abort()` 是刻意的空实现：半途杀掉 `cdrecord` 会让光驱留下一条永不返回的 SCSI 命令，
  设备卡死（只能换 USB 口重插或重启）且盘报废。写入起不来会解挂重试，写起来就让它跑完。
- **部分驱动器不回报百分比。**实测 HL-DT-ST GT33N 在 burning 阶段报 `percent = -1`，GUI 已钳制到 0，只能看阶段。
- **CDBOW 对「已刻但未关闭」的盘同时报 `mediaIsBlank=true` 与 `mediaIsAppendable=true`**，
  引擎按 `appendable && sessionCount > 0` 优先分类（`DiscStatus.classify`，有自测覆盖）。
- **CDBOW 报的 open track 长度可能是假值**（曾报 133.7MB 而实际 640KB），读盘前会用驱动器自报容量取 min 钳制。
- **进度/状态异常时 GUI 会展示框架原始状态字典**，便于诊断而非隐藏问题。
- **每次刻录都会写一份日志**：`~/Library/Logs/castBurn/burn-<日期>-<时刻>.log`（带毫秒时间戳，记录启动参数、逐状态变化、失败时的原始状态字典）。CLI 失败时直接打印日志路径；GUI 可在「帮助 → 打开刻录日志」查看最新一份。
- 读真盘会在 `~/Library/Caches/dev.castburn/` 下留镜像缓存（追刻后按新长度重建），可手动删除。

## 测试

```bash
swift build && swift run selftest   # 唯一验证链：编译 + 189 项纯函数断言，无需光驱
```

无测试框架（CLT 不带 XCTest / swift-testing），断言写在 `Sources/selftest/main.swift`：
命令行组装、引擎自动选择规则、盘状态分类、盘树与 `-toc` 解析、引号反转义、设备名与挂载点判定、
已用末端钳制、块区间划分、session 清单合并。

不需要光驱的辅助设施：

```bash
./experiments/make-ms-fixture.sh    # 造一个 3-session 测试镜像 experiments/work/fixture-ms.iso
./experiments/run-gui-bundle.sh CASTBURN_INDEV=<镜像|设备> CASTBURN_OPEN_BROWSER=1
                                    # 把 GUI 包成 .app 启动（GUI 自动化/截图必需），可直接对着 fixture 调 UI
```

**改盘状态分类逻辑必须同步改 selftest 断言。**真机实验（刻盘）前先 `swift build && swift run selftest` 全绿。

## 仓库结构

```
Sources/
  CastBurnEngine/   引擎（盘探测、状态分类、框架烧录、路线 B、读盘、镜像/块读取）
  castburn/         SwiftUI GUI
  castburn-probe/   诊断 CLI
  selftest/         自测可执行目标
docs/
  specs/            产品规格（castburn-v1.md）
  research/         调研笔记（multi-session UDF 可行性）
  adr/              架构决策记录
  agents/           工程约定（issue tracker / triage labels / domain docs）
experiments/        真机实验脚本与测试夹具（work/ 已忽略）
scripts/            打包脚本
GLOSSARY.md         术语表（中文口语词 ↔ 技术词）
```

## 贡献

1. 先读 [`docs/specs/castburn-v1.md`](docs/specs/castburn-v1.md)（范围与验收）和 [`GLOSSARY.md`](GLOSSARY.md)（术语）。
2. 纯函数 + selftest：新逻辑尽量做成可测纯函数，并在 `Sources/selftest/main.swift` 加断言。
3. GUI 状态放在 `ObservableObject`（`@Published` + `@StateObject`）—— 命令行工具链环境下 SwiftUI 宏属性（`@State`/`@FocusState`）会编译失败。
4. 真机验证需要外置光驱与空白盘；实验产物放 `experiments/work/`（不要放 `/tmp`，会被系统清空）。
5. 讨论中的 issue 以本地 markdown 跟踪在 `.scratch/<feature>/`（公开仓库不包含该目录）。

## 许可证

GNU GPL v3 —— 见 [LICENSE](LICENSE)。

注意：本程序依赖 Apple 专有的 DiscRecording.framework 与 macOS 专有 API，只能在 macOS 上运行与分发；
GPL 授予的是本仓库源码的权利，不授予任何 Apple 框架或 macOS 的权利。
