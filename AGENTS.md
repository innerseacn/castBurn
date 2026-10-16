# AGENTS.md

## Agent skills

### Issue tracker

Issues live as local markdown files under `.scratch/<feature>/`. See `docs/agents/issue-tracker.md`.

### Triage labels

Default five-role vocabulary; label strings equal the role names. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: one `CONTEXT.md` + `docs/adr/` at the repo root. See `docs/agents/domain.md`.

## 常用命令

```bash
swift build && swift run selftest   # 唯一验证链：编译 + 52 项纯函数断言（无需光驱，退出码 0/1）
swift run castburn                  # GUI（终端进程，SwiftUI WindowGroup）
swift run castburn-probe devices    # 列出刻录设备与盘状态
swift run castburn-probe caps       # 设备写能力键（CanWrite*/Strategy/Profile），判断框架/光驱支持什么
swift run castburn-probe disc       # dump 盘上 session/track 布局
swift run castburn-probe burn <路径>... [--bsd diskN] [--no-verify]
swift run castburn-probe disc-tree [--indev <镜像|diskN>] [--session N] [--extract <盘内路径> <本地目录>]...
                                    # 读盘：列 session/目录树/导出（xorriso；不 import 框架）
./experiments/rtb-multisession.sh   # 路线 B：cdrecord 首写+追刻（已按实测更新：-force/-fix/解挂竞态；--dummy 不省盘，省盘用 --image-only）
./experiments/make-ms-fixture.sh    # 造 3-session 测试镜像 experiments/work/fixture-ms.iso（无需光驱）
./experiments/run-gui-bundle.sh [KEY=VAL ...]  # dev harness：把 GUI 包成 .app 启动（GUI 自动化/截图必需，见踩坑 29）
./scripts/package-app.sh            # 打包发布用 dist/castBurn.app（swift build -c release + 手工组装 + ad-hoc 签名）
```

- 本机 CLT（Apple Swift 6.3.3）**没有** XCTest / swift-testing：无 Xcode.app，CLT 无对应 swiftmodule，`xcrun --find xctest` 失败 → 不建 `Tests/`、不建 testTarget，断言写进 `Sources/selftest/main.swift`。规格 `docs/specs/castburn-v1.md` 目录树里画的 `Tests/CastBurnEngineTests/` 不存在，以 selftest 为准。
- 没有 lint / typecheck / CI / 格式化配置（仓库根只有 `Package.swift`、`README.md`、`CONTEXT.md`、`AGENTS.md`、`docs/`、`Sources/`、`plans/`），别去找。
- 真机实验（刻盘）前必须 `swift build` + `swift run selftest` 全绿。

## 架构易错点

- 4 个目标：`Sources/CastBurnEngine/`（引擎）、`Sources/castburn/`（SwiftUI GUI）、`Sources/castburn-probe/`（诊断 CLI）、`Sources/selftest/`（自测）。
- **CDBOW 是本仓对 Apple DiscRecording.framework 的代称，不是第三方依赖**（`Package.swift` 零依赖）；`github.com/ka3de2/CDBOW` 已 404，无源码可拉。
- 「只有 `CDBOW.swift` 碰框架」是错的：`Burner.swift`、`DiscProbe.swift`、`castburn-probe/main.swift` 都直接 `import DiscRecording`；**只有 GUI（`Sources/castburn`）不 import**，它只用引擎的值类型 API（`DiscStatus` / `DeviceInfo` / `BurnOperation`）。
- 盘状态分类全在纯函数 `DiscStatus.classify`（`Sources/CastBurnEngine/DiscStatus.swift`）；改分类逻辑必须同步改 selftest 断言。
- **框架对 DVD 只有 DAO 一种写策略**：`DRBurn.h` / `DRCoreBurn.h` 全部策略常量只有 `CDTAO`/`CDSAO`/`DVDDAO`/`BDDAO`，`DRDevice.h` 的写能力键里 DVD 也只有 `DRDeviceCanWriteDVDDAOKey`（CD 才有 TAO/SAO）——没有任何 incremental / packet 模式可选。**DVD 写完就关盘是框架结构性的，不是某个参数没设对**；CD 走 CDTAO 才有保持 open 的可能。

## 项目状态（截至 2026-09-30）

> 规格：`docs/specs/castburn-v1.md`；调研：`docs/research/multi-session-udf-macos.md`。本节是进度账本，动任何工作前先读这里。

### 已完成

- 工程搭建：SPM 项目（Apple Swift 6.3.3 + CLT），4 个目标编译全绿。
- 真机验证（外置光驱 HL-DT-ST DVDRAM GT33N + CMC MAG DVD-R）：
  - 实验① 读盘布局 ✅（open multi-session 盘）
  - 实验② 空白盘首写 ✅（写入 + verify + Mac 端读回：挂载 `/Volumes/CASTBURN`，`cmp` 逐字节一致）
- GUI 三处 bug 已修（burning 阶段 `percent = -1` 钳制、onDrop 时序、失败展示原始状态字典，详见 README「已知行为」）。
- **路线 B（cdrecord）已接入 GUI**（2026-10-01）：引擎统一接口 `BurnRunning`（`Burner.swift`），两个后端 `BurnOperation`（CDBOW）/ `RouteBOperation`（`Sources/CastBurnEngine/RouteB.swift`）；GUI 加引擎选择器「自动 / CDBOW / cdrecord」，自动规则 = 可追刻盘或空白 DVD → cdrecord（框架会把 DVD 封死）、空白 CD → CDBOW。子进程用 `-waiti` + 自动解挂抢窗口，追刻后自动 `-fix`，**`abort()` 是空实现——任何情况下都不中断进程**。selftest 从 12 项增至 27 项（命令行组装 + 自动选择规则）。
- **读盘浏览器（绕过 macOS 只挂首 session）已实现**（2026-10-16）：引擎 `Sources/CastBurnEngine/DiscReader.swift`（xorriso `-indev/-load session N/-find lsdl+show_time mus/-toc`，纯函数解析 + shell 风格引号反转义）、probe `disc-tree` 子命令、GUI `Sources/castburn/DiscBrowserView.swift`（主窗内切换：session 选择器缺省最新 / 面包屑 / 多选导出；有挂载卷时提示解挂并提供按钮）。测试基建：`experiments/make-ms-fixture.sh` 用 xorriso `-dev grow + -map` 造 3-session 镜像（每 session 一棵完整树）；`experiments/run-gui-bundle.sh` 把 GUI 包成 .app 启动（见踩坑 29）。selftest 27 → 52 项。

### 未完成（按优先级）

1. **追刻（核心差异化能力）＝写端已通，读端已解（本机），跨平台待验**：写端——框架封盘问题改由路线 B 解决（`cdrecord -multi` 保持 open，已接进 GUI）。读端——**macOS 只挂首 session 这个事实不变**（E-C/E-D 实测，UDF 与 ISO9660 皆然），但**本工具自己读盘不依赖挂载**：xorriso 走 `-load session N` 直读后续 session（已实测），GUI 读盘浏览器 + probe `disc-tree` 都已接上（2026-10-16）。剩余两条路径：
   - A：排查框架密封行为（原 `github.com/ka3de2/CDBOW` 已 404；CDBOW=DiscRecording 代称、Apple 闭源，**没有源码可拉** → 只能靠 SDK 头文件 + `castburn-probe` 真机 dump + drutil 对照实验）
   - A 对 DVD 基本已判死：头文件确证 DVD 只有 DAO 策略、无 incremental 能力键（见「架构易错点」）；唯一残留机会是 CD-R（CDTAO 能否保持 open）。
   - B：换后备引擎 `cdrtools`——**写端已实测打通**：`cdrecord -multi` 首写后盘保持 `appendable`（4.51GB 可写），第 2 段加 `-force` + 写后 `-fix` 可连续追刻（实测到 4 个 session）。工具链 `cdrtools 3.02a09` + `dvd+rw-tools 7.1`（growisofs）+ `xorriso 1.5.8` 已装，脚本 `experiments/rtb-multisession.sh` 已按实测用法更新。
   - C：降级单 session 产品（每次空白光盘一次写全部文件）
   - **B 的未解风险（2026-09-30 已由实测升级为硬阻塞）**：write-once（DVD-R/CD-R）追刻的标准簿记是 UDF **VAT**，而 `mkisofs`、`xorriso` 都没找到 VAT 相关选项，`growisofs` man 自己写明「multi-session write-once DVD 可能只播第一个 session」。**实测确认：盘上 S1–S3 都写成功了，macOS 却只挂出 session 1 的文件**（`/Volumes/CASTBURN` = a.txt+sub/b.txt，设备大小 870.4KB = s1.iso）。即「写得进、读不出」——这是路线 B 当前最大阻塞，不是烧录问题。**E-D 已排除 ISO9660 退路**：纯 ISO9660 自包含合并树同样只挂第一个 session（见 E-D 结果）→ 不是 UDF/VAT 单独的问题，是 macOS 对 write-once DVD-R 多 session 的整体行为，且 `mount_cd9660` 不支持 `session=` 选项，后续 session 在 macOS 上既不可见也不可达。剩下两条待验证路径：CD-R（读端惯例不同，需 E-A/E-C on CD-R）与 Windows 可读（规格硬性项，需 Windows 机器）。
2. Windows 端可读验收（规格硬性项；需 Windows 测试机）
3. Windows 端可继续追刻验证（规格预期项，机器到位后补测）
4. 打包：~~.app bundle~~ 已做（2026-10-16：`./scripts/package-app.sh` → dist/castBurn.app，release + 手工 Info.plist + ad-hoc 签名，已验证双击启动；.xcodeproj 不做——本机无 Xcode，SPM 手工组装够用）
5. ~~可选：再花一张空白盘复验密封行为~~ —— 头文件 + E-C 已判死框架 DVD 路线，不必再花盘复核

### 完成工作需要的前置条件

| 工作 | 前置 |
|---|---|
| 路线 A 排查密封 | ~~外置光驱 + 空白 DVD-R~~ 已判死，无需盘（CD-R 上的 CDTAO 残留机会见 E-A） |
| 路线 B 换 cdrtools | 网络（brew 下载）+ 空白 DVD-R |
| Windows 验收 | Windows 测试机 + 本工具写入的盘 |
| 任何真机实验 | 外置光驱 + 用户插盘（用前必须先提示用户） |

### 下一次真机实验清单（按省盘排序，等用户插光驱/盘）

| # | 实验 | 想知道什么 | 消耗 | 状态 |
|---|---|---|---|---|
| E-0 | `castburn-probe caps`、`./experiments/rtb-multisession.sh auto <dir> --dummy` | 光驱可达性；框架/光驱各自报的 CanWrite* 能力键 | 0 张 | ✅ 2026-09-30 |
| E-A | 空白 **CD-R**：`castburn-probe burn` | 框架在 CD-R 上能否保持盘 open（路线 A 唯一残留机会） | 1 张 CD-R | 待盘（**现为关键路径**：还兼测 CD-R 多 session 读端行为） |
| E-B | 空白 **DVD-R**：复跑首写 | 复核踩坑 9（框架密封 100% 可复现） | 1 张 DVD-R | 被 E-C 覆盖（首写改用 cdrecord，框架密封已由头文件判死，不再花盘复核） |
| E-C | 空白 **DVD-R**：`./experiments/rtb-multisession.sh auto <dir1> <dir2>` | 路线 B 能否在 DVD-R 上保持 open 并追刻成功 | 1 张 DVD-R | ✅ 写端通过 / ❌ 读端被 VAT 卡住（见下方 E-C 结果） |
| E-D | ISO9660-only 自包含合并树追刻 | 读端是否改挂最后一个 session（决定退路可行性） | 1 张 DVD-R | ✅ 2026-09-30：**不改挂**（见下方 E-D 结果） |
| E-E | 用读盘浏览器读 E-C/E-D 实验盘（`disc-tree` + GUI） | xorriso 经 USB 光驱读真盘的 session/目录/导出是否可用；GUI 解挂提示是否顺 | 0 张（旧实验盘） | 待做（2026-10-16 实现后；fixture 上已验证） |

**E-0 结果（2026-09-30，光驱 hp CDDVDW GP60NB50 / USB external / 无盘）**：
- `castburn-probe caps` 打出 `info[DRDeviceWriteCapabilitiesKey]`：CD 侧有 `CDTAO`/`CDSAO`/`CDRaw`=1，**DVD 侧只有 `DVDDAO`=1**（无 incremental/packet 能力键）→ 头文件推断被真机能力字典坐实。
- `cdrecord dev=IODVDServices/0` **无需 root** 即可 INQUIRY + 读 profile 列表 + 选驱动（那串 "Insufficient privileges" 是 scg 常规警告，可忽略）；仅因无盘停在 `Cannot load media` → 路线 B 传输层已通。
- `mkisofs -udf -r` 出镜像正常；脚本无盘时 `set -e` 返回 255（会响亮失败，不会假成功）。

**E-C 结果（2026-09-30，同一张 DVD-R，写到 4 个 session 用掉 134MB / 剩 4.49GB）**：
- **写端 ✅**：`cdrecord -multi` 首写后 `Writability: appendable`（框架做不到）；追刻要 `-force`（坑 17）且写完必须 `-fix`（坑 18）；实测 S1–S3 连续追刻成功、`probe disc` 看到 4 个 session。
- **读端 ❌**：三个 session 都写成功，`/Volumes/CASTBURN` 却只有 session 1 的 `a.txt`+`sub/b.txt`，`diskutil info` 的 Disk Size = 870.4KB（= s1.iso），内核节点只映射被选中的那一个 session → 裸读看不到后续 session（要 SCSI 级工具）。
- **结论**：路线 B 是「写得进、读不出」，最大阻塞在读端 UDF VAT，不在烧录。**2026-10-16 更新**：读端已由本工具自己的读盘浏览器解决（xorriso `-load session N` 直读，见「已完成」），macOS 挂载行为本身仍不变。

**E-D 结果（2026-09-30，新空白 DVD-R，纯 ISO9660 两 session）**：
- 写端复现 ✅：首写 `cdrecord -multi` → `appendable`；session 2 自包含合并树（a.txt+sub/b.txt+c.txt）用 `-waiti`（坑 15）一次写成，`-fix` 后盘仍 appendable（`第 3 个 session 待写 / 剩 4.5GB`）。
- 数据在盘 ✅：解挂后裸读 `/dev/disk4`，session 2 起点 93952 扇区处有合法 `CD001` PVD，`C.TXT`/`A.TXT`/`B.TXT` 全部搜得到 → 内容完整可读。
- 读端 ❌：全新 `diskutil mount` 后 `/Volumes/CASTBURN` 仍只有 session 1 的 a.txt+sub/b.txt（`File System Personality: ISO Rockridge`）；`mount_cd9660 -o session=2` 报 `option not supported`。
- **结论**：macOS 对 write-once DVD-R 多 session **固定挂第一个 session**，UDF 与 ISO9660 都一样 → 路线 B 在本机「能写不能读」，ISO9660 合并树退路也已判死。下一个关键问题是 **CD-R 的多 session 读端是否挂最后一个 session**（读端惯例历史上不同），需 1 张 CD-R。

### 踩坑与避免（实测，2026-09-24 起）

**CDBOW API——旧文档过时，写解析前先真机 dump：**

1. 键常量**两套并存**，别一概而论：`DR*.h` 是 `extern NSString* const`（Swift 直接当 String 用），`DRCore*.h` 的 `kDR*` 是 `extern const CFStringRef`（必须走仓内已有的 `cdbowKey()`，Burner/DiscProbe/probe 共 20+ 处在用）。**不要新写第二个转换 helper，也不要删掉 `cdbowKey`。**
2. `status()` 的 track 信息：`DRDeviceTrackRefsKey` = DRTrack 对象数组（首选），`DRDeviceTrackInfoKey` = 字典（兜底）。
3. session format 是 `NSNumber`（0=data, 1=audio），旧版才是 String。
4. track 的 packet size 键是 `DRBlockSizeKey`；旧文档的 `trackPacketSizeKey` 不存在。
5. status 字典存在非字符串键（DRTrack 对象作 key）→ `NSJSONSerialization` 直接崩（objc_exception）；用 `dumpCDBOW` 递归打印（probe 已内置）。
   避免：对任何 CDBOW 字典，先跑 `castburn-probe` 的 raw dump 看真实键/类型再写解析，别信文档。

**盘状态：**

6. CDBOW 对「已刻但未关闭」的盘同时报 `mediaIsBlank=true` + `mediaIsAppendable=true` → `DiscStatus.classify` 必须先判 `appendable && sessionCount>0` 再判 blank（有 selftest 覆盖），不要调换顺序。
7. GT33N 在 burning 阶段报 `percent = -1`（不回报百分比）→ GUI 钳到 0，只展示阶段。
8. 9/18「法律法规.zip」旧盘是坏盘：session 1 `trackSize=65264` 但内核 `lastRecordedAddress=1119` → 其上追刻报 `Invalid packet size`（SCSI sense 05/0x64 0x01），drutil 对照同样失败。是盘的问题，不是代码问题。
   避免：验收盘用「新空白盘 + 本工具首写」保证 session 1 干净；别用来源不明的 open 盘。

**框架行为（当前核心卡点）：**

9. 新空白 DVD-R 首写 + verify 通过，但写后盘被密封（Space Free=0、closed、800 blocks used）。即 DiscRecording 框架本身密封 DVD——追刻的唯一阻塞，解法见「未完成 1」。
10. **头文件已给出的结构事实（未真机复核）**：`DRBurnStrategyKey` 只能取 `CDTAO`/`CDSAO`/`DVDDAO`/`BDDAO`（`DRCoreBurn.h:491`、`DRBurn.h:374`），代码从未设置该键；`DRDevice.h` 的写能力键里 DVD 只有 `DRDeviceCanWriteDVDDAOKey`，**没有 incremental/packet 模式**。→ 框架对 DVD 走 DAO 且写完关盘，属于结构限制；待 E-B 复核一次，CD 侧的 CDTAO 是否保持 open 待 E-A 实测。

**构建与测试：**

11. CLT 无测试框架，见「常用命令」；历史上多次编辑弄丢收尾 `}`、混入占位行 → 每批编辑后 `git diff` 检查。

**drutil（诊断工具用法）：**

12. `drutil -drive /dev/diskN` 报 "Could not find a valid device"；必须用 `-drive external`。
13. `drutil burn` 只接受镜像（dmg/iso/cue+bin/toc），普通文件拒收；普通文件先 `hdiutil makehybrid -o x.iso .` 做镜像。
14. drutil 追刻 DVD multi-session 也失败（"The disc drive didn't respond properly and can't recover or retry."）——可作对照实验，证明是框架层问题而非用法问题。

**路线 B（cdrecord 实测，2026-09-30，hp GP60NB50 + DVD-R）：**

15. macOS 在解挂后 **<1s 自动重挂** 已挂载的卷 → cdrecord 拿不到 exclusive，报 `Warning, 'diskarbitrationd' is running and does not allow us to send SCSI commands` / `Unable to get exclusive access`。
    **可行解（实测稳定，2026-09-30）**：用 `cdrecord -waiti`——它先阻塞等 stdin、**之后**才打开 SCSI，于是可以「起进程 → `diskutil unmountDisk` → 立刻喂 stdin」把顺序卡死，一次过（见 `experiments/work/append.py`）。单纯「解挂后立刻 cdrecord」因 cdrecord 启动要 1–3s，经常踩空。
16. `-dummy` **不省盘**：本机 `DRDeviceCanTestWriteDVDKey=1` 但 dummy 写实测真的落盘（Space Used 从 65264→65696）。
    避免：别拿 `--dummy` 当安全网；省盘只能用 `--image-only`。
17. 第 2 段起必须加 **`-force`**：cdrecord `drv_dvd.c` 读已写盘的 rzone size 归零，报 `Data does not fit on current disk`（`WARNING: Phys disk size 425 differs from rzone size 0`）。这是 cdrecord 已知 bug（官方邮件列表同款报错），不是盘或光驱的问题；`-force` 后写入正常完成。
18. **每段写完必须 `cdrecord -force -fix`**：否则 session 结构不落盘——实测 S2 未 fix 时写 S3，reload 后只剩 S1；S2 fix 之后 S3 才存活。`-fix` 不关盘（`Writability` 仍是 `appendable`）。
19. 烧录过程中光驱会**重新枚举**（`/dev/disk4`→`/dev/disk5`，节点变只读 `br--r-----`）→ DiscRecording 与 `drutil` 同时看不到设备（`probe devices` 报「未检测到刻录设备」、`system_profiler SPDiscBurningDataType` 返回空），cdrecord 也拿不到 exclusive。
    避免：这是硬件/系统层状态，软件解不了——让用户拔插 USB 或弹盘重装，恢复后再继续；别反复重试烧录。
20. 裸读 `/dev/diskN` 的可读范围**随挂载状态变**：UDF 挂载时节点只映射被选中的那一个 session（Disk Size=870.4KB，越界 read 返回 EOF）；解挂后 ISO9660 盘的节点映射整盘（4.7GB），`python open('/dev/disk4').seek(93952*2048)` 就能直接验证后续 session 的 PVD/文件名有没有写进去——**这是零成本验证「数据是否真在盘上」的首选办法**（前提是设备没被卡死，Resource busy 表示还挂着）。
21. `growisofs`（dvd+rw-tools 7.1）给 schily `mkisofs` 传的是 `-M -`，schily 版不认 → `Unable to open previous session image '-'`；且它算出的写入位置可疑（seek 到 sector 432 而非 msinfo 的 100544）。同机装 cdrtools 的 `mkisofs` 与 dvd+rw-tools 期望的 genisoimage 行为不一致 → 这条路未跑通，别再从头试。

**环境：**

22. 网络状态会变：2026-09-30 实测 `https://github.com` 返回 200（此前会话记录的「无外网」已过时）。联网任务先探一次，通就直接干；不通就挂起并提示用户，**不要反复重试**。
23. 真机实验需要用户物理插盘/插光驱，用前必须先提示，不要假设盘在位。
27. **实验产物别放 `/tmp`**：2026-09-30 实测 `/tmp` 被系统/清理工具整目录清空（我的 mkisofs 镜像和之前所有日志全没了），跑了一半的实验因此要从头重建。放 `experiments/work/`（已加 `experiments/.gitignore` 忽略 `work/`）。

**光驱卡死与恢复（2026-09-30 实测，写这条时的机器状态务必先复用这里的结论）：**

24. **中途杀掉 cdrecord 的写入**（反复起停、超时 kill）会让光驱留下一条永不返回的 SCSI 命令 → `IODVDMedia` / `IODVDServices` 变成 `!registered, !matched, inactive, busy` 且 busy 计时持续增长；后果是 `probe devices` / `drutil` / `system_profiler SPDiscBurningDataType` 全部看不到光驱，cdrecord 永远拿不到 exclusive，`diskutil`/`mount` 也会长时间挂住。
25. 恢复手段按有效性排序（实测）：**① 换一个 USB 口重插**（唯一有效的软件侧办法：新建一套 IOKit 对象，旧死对象被引用赖着不走但不影响新口）；② 弹盘重装媒体（只换媒体节点，救不了设备级卡死）；③ `sudo pkill -9 diskarbitrationd`（实测重启了也没用——卡在内核层，不是守护进程）；④ `sudo launchctl kickstart -k system/com.apple.diskarbitrationd` 被 SIP 拒（`150 Operation not permitted`）；⑤ 重启电脑（最干净的兜底）。
26. **卡死的代价**：那次被中断的写入最终让盘变成 `Sessions: 1 / Space Free: 0 / Writability: 空`（已关闭），S2–S3 的 session 结构不再被报告 → **实验盘报废**。
    避免：真机实验**绝不中途杀 cdrecord**；写入起不来就先解挂重试，写到一半就让它跑完；失败也不要用 kill 循环硬试，宁可放弃这张盘。

**CLT / GUI（2026-10-16 实测）：**

28. **本机 CLT 环境没有 SwiftUI 宏插件（`SwiftUIMacros`）：`@State` / `@FocusState` 等宏属性一编译就报 `external macro implementation type 'SwiftUIMacros.*' could not be found`**（干净构建也复现；同仓 `@StateObject` 正常——它不是宏）。仓库历史代码只用 `@StateObject` 不是巧合。
    避免：GUI 状态一律放 `ObservableObject`（`@Published` + `@StateObject`），别用 `@State` 家族；遇到这个报错先怀疑宏属性，别怀疑编译器缓存。
29. GUI 自动化/截图需要把裸二进制包成 .app：SPM 直接跑出来的进程是 `ApplicationType=BackgroundOnly`、无 bundle id，`orca computer` 看不到窗口。用 `experiments/run-gui-bundle.sh [KEY=VAL ...]` 启动（LSEnvironment 传环境变量，`open` 本身不传）。
    - 开发钩子：`CASTBURN_INDEV=<镜像|设备路径>` 让主界面放行「浏览光盘内容…」（不看真实盘状态，路径必须绝对——GUI 的 cwd 是 `/`）；`CASTBURN_OPEN_BROWSER=1` 启动直接进浏览器（无输入截图用）。
    - `orca computer` 的窗口定位对跨 Space / 非标准窗口不稳定（`window_not_found` 时 `get-app-state --restore-window` 能看到、click 仍可能找不到）；合成 CGEvent 点击在未授予辅助功能权限的进程里会静默丢弃——**别硬试，改用「env 钩子 + `screencapture -l <窗口id>` 截图」验证渲染**（窗口 id 用自写 CGWindowList 工具取，全屏截图可能落到别的 Space）。
    - 用户在用机器时不要盲发合成点击（可能点进用户窗口）。
