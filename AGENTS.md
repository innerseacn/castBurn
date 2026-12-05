# AGENTS.md

## Agent skills

### Issue tracker

Issues live as local markdown files under `.scratch/<feature>/`. See `docs/agents/issue-tracker.md`.

### Triage labels

Default five-role vocabulary; label strings equal the role names. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: one `GLOSSARY.md` + `docs/adr/` at the repo root. See `docs/agents/domain.md`.

## 常用命令

```bash
swift build && swift run selftest   # 唯一验证链：编译 + 94 项纯函数断言（无需光驱，退出码 0/1）
swift run castburn                  # GUI（终端进程，SwiftUI WindowGroup）
swift run castburn-probe devices    # 列出刻录设备与盘状态
swift run castburn-probe caps       # 设备写能力键（CanWrite*/Strategy/Profile），判断框架/光驱支持什么
swift run castburn-probe disc       # dump 盘上 session/track 布局
swift run castburn-probe burn <路径>... [--bsd diskN] [--no-verify]
swift run castburn-probe disc-tree [--indev <镜像|diskN>] [--session N] [--extract <盘内路径> <本地目录>]...
                                    # 读盘：列 session/目录树/导出（xorriso 读镜像；不 import 框架）
                                    # 设备目标先经 readcd dump 成临时镜像（见踩坑 30）
swift run castburn-probe devaddr    # 诊断：设备 → dev=IODVDServices/N 地址派生 + cdrecord -inq
./experiments/rtb-multisession.sh   # 路线 B：cdrecord 首写+追刻（已按实测更新：-force/-fix/解挂竞态；--dummy 不省盘，省盘用 --image-only）
./experiments/make-ms-fixture.sh    # 造 3-session 测试镜像 experiments/work/fixture-ms.iso（无需光驱）
./experiments/run-gui-bundle.sh [KEY=VAL ...]  # dev harness：把 GUI 包成 .app 启动（GUI 自动化/截图必需，见踩坑 29）
./scripts/package-app.sh            # 打包发布用 dist/castBurn.app（swift build -c release + 手工组装 + ad-hoc 签名）
```

- 本机 CLT（Apple Swift 6.3.3）**没有** XCTest / swift-testing：无 Xcode.app，CLT 无对应 swiftmodule，`xcrun --find xctest` 失败 → 不建 `Tests/`、不建 testTarget，断言写进 `Sources/selftest/main.swift`。规格 `docs/specs/castburn-v1.md` 目录树里画的 `Tests/CastBurnEngineTests/` 不存在，以 selftest 为准。
- 没有 lint / typecheck / CI / 格式化配置（仓库根只有 `Package.swift`、`README.md`、`GLOSSARY.md`、`AGENTS.md`、`docs/`、`Sources/`、`plans/`），别去找。
- 真机实验（刻盘）前必须 `swift build` + `swift run selftest` 全绿。

## 架构易错点

- 4 个目标：`Sources/CastBurnEngine/`（引擎）、`Sources/castburn/`（SwiftUI GUI）、`Sources/castburn-probe/`（诊断 CLI）、`Sources/selftest/`（自测）。
- **CDBOW 是本仓对 Apple DiscRecording.framework 的代称，不是第三方依赖**（`Package.swift` 零依赖）；`github.com/ka3de2/CDBOW` 已 404，无源码可拉。
- 「只有 `CDBOW.swift` 碰框架」是错的：`Burner.swift`、`DiscProbe.swift`、`castburn-probe/main.swift` 都直接 `import DiscRecording`；**只有 GUI（`Sources/castburn`）不 import**，它只用引擎的值类型 API（`DiscStatus` / `DeviceInfo` / `BurnOperation`）。
- 盘状态分类全在纯函数 `DiscStatus.classify`（`Sources/CastBurnEngine/DiscStatus.swift`）；改分类逻辑必须同步改 selftest 断言。
- **框架对 DVD 只有 DAO 一种写策略**：`DRBurn.h` / `DRCoreBurn.h` 全部策略常量只有 `CDTAO`/`CDSAO`/`DVDDAO`/`BDDAO`，`DRDevice.h` 的写能力键里 DVD 也只有 `DRDeviceCanWriteDVDDAOKey`（CD 才有 TAO/SAO）——没有任何 incremental / packet 模式可选。**DVD 写完就关盘是框架结构性的，不是某个参数没设对**；CD 走 CDTAO 才有保持 open 的可能。
- **schily 工具（cdrecord/readcd）在 macOS 必须显式 `dev=IODVDServices/N`**：无 bus scan，缺 dev= 会去试 `IOBDServices/15` 必失败（2026-10-17 实测）。地址派生在 `DiscImage.address`（cdrecord -inq 按显示名匹配，单光驱取唯一项，进程内缓存）。读真盘的传输层见 `DiscImage.swift` 顶部注释（xorriso sg-dummy + /dev 权限 → readcd dump 成镜像）。

## 项目状态（截至 2026-10-17）

> 规格：`docs/specs/castburn-v1.md`；调研：`docs/research/multi-session-udf-macos.md`。本节是进度账本，动任何工作前先读这里。

### 已完成

- 工程搭建：SPM 项目（Apple Swift 6.3.3 + CLT），4 个目标编译全绿。
- 真机验证（外置光驱 HL-DT-ST DVDRAM GT33N + CMC MAG DVD-R）：
  - 实验① 读盘布局 ✅（open multi-session 盘）
  - 实验② 空白盘首写 ✅（写入 + verify + Mac 端读回：挂载 `/Volumes/CASTBURN`，`cmp` 逐字节一致）
- GUI 三处 bug 已修（burning 阶段 `percent = -1` 钳制、onDrop 时序、失败展示原始状态字典，详见 README「已知行为」）。
- **路线 B（cdrecord）已接入 GUI**（2026-10-01）：引擎统一接口 `BurnRunning`（`Burner.swift`），两个后端 `BurnOperation`（CDBOW）/ `RouteBOperation`（`Sources/CastBurnEngine/RouteB.swift`）；GUI 加引擎选择器「自动 / CDBOW / cdrecord」，自动规则 = 可追刻盘或空白 DVD → cdrecord（框架会把 DVD 封死）、空白 CD → CDBOW。子进程用 `-waiti` + 自动解挂抢窗口，追刻后自动 `-fix`，**`abort()` 是空实现——任何情况下都不中断进程**。selftest 从 12 项增至 27 项（命令行组装 + 自动选择规则）。
- **读盘浏览器（绕过 macOS 只挂首 session）已实现**（2026-10-16）：引擎 `Sources/CastBurnEngine/DiscReader.swift`（xorriso `-indev/-load session N/-find lsdl+show_time mus/-toc`，纯函数解析 + shell 风格引号反转义）、probe `disc-tree` 子命令、GUI `Sources/castburn/DiscBrowserView.swift`（主窗内切换：session 选择器缺省最新 / 面包屑 / 多选导出；有挂载卷时提示解挂并提供按钮）。测试基建：`experiments/make-ms-fixture.sh` 用 xorriso `-dev grow + -map` 造 3-session 镜像（每 session 一棵完整树）；`experiments/run-gui-bundle.sh` 把 GUI 包成 .app 启动（见踩坑 29）。selftest 27 → 52 项。
- **读真盘的传输层补齐**（2026-10-17）：brew xorriso 是 sg-dummy 编译、根本读不了设备（坑 30），`/dev/diskN` 普通用户也不可读 → 设备盘改为 `DiscImage.swift`：`cdrecord -inq` 派生 `dev=IODVDServices/N` 地址（坑 31）→ `readcd` dump 已用区到 `~/Library/Caches/dev.castburn/`（按盘+长度缓存）→ 复用 xorriso 镜像管线；失败自动解挂重试一次；GUI/probe 加 dump 进度。同一地址派生补上了 `RouteB` 的 `dev=`（此前 cdrecord 真机调用会因缺 dev= 直接失败）。probe 新增 `devaddr` 诊断。selftest 52 → 62 项。
- **真机读盘打通（2026-10-19）**：用户刻录盘（DVD-R，xorriso 2026-10-16 写，1 个数据 session / 3 个 xlsx / 371MB）实测通过——`castburn-probe disc-tree` 列 session 1 树、GUI 浏览器列出 3 项（大小/时间正确）、导出选中项到 `~/Documents` 后 `unzip -t` 全 OK。此前连报四次错，逐层根因：① `/dev/disk4` 被 `FileManager.fileExists` 误判成 fixture 镜像直接喂给 xorriso（`not MMC`，坑 32 前半）；② 光盘挂载节点是整盘 `/dev/disk4`（无 `s0`），`mountedVolumes` 只认 `diskN s*` → 「挂着」当「没挂」，解挂/重试全失效，且挂载时 `cdrecord -inq` 拿不到 exclusive 导致地址探测失败（坑 32 后半）；③ CDBOW 报的「预留未写」空 track 长度 = 剩余容量（2,079,088s），`usedEndSector` 取 max 后要求 readcd 读整盘 4.71GB → 读 389MB 后失败（坑 33）。selftest 62 → 78 项（deviceShortName 8 + mountPoint 6 + 空 track 2）。
- **追刻盘读端打通（2026-12-04）**：cdrecord 追刻盘（S1 320s + rzone + S2 @93952）此前读不出 S2，逐层根因（坑 35）：① readcd 整段 dump 被驱动器自报容量钳死（open 盘只报首 session 320s，S2 区间直接 0 字节）+ rzone 预留区 EIO 卡死整段读；② `-toc` 的 PVD 链在 rzone 大间隙断链只检出 S1；③ 事后兜底把 320s 的部分镜像当完整 → GUI 只见 S1（用户症状）。修法：`DiscImage.blockRanges` 按 track 分段（首 track 用 `effectiveEndSector` 钳制、后续 track 用 CDBOW 值）→ `blockRead` 直读 `/dev/rdiskN`（挂载态即可，免 SCSI 独占；每块 60s 超时防 EIO 卡死；ENOENT 重试防重枚举窗口）→ `assembleImage` 零填充拼装（APFS 稀疏）；session 清单 = `-toc` + CDBOW track 补漏（`mergeSessions`），加载/导出统一 `-load lba <startSector>`（与 `-load session N` 等效，fixture 实测）。真机验证：`disc-tree` 列 2 session、S2 导出 `unzip -t` 全 OK、GUI 浏览器显示 session 2 + 文件（截图）。另：GUI 刻录成功无提示 → `tick()` .done 加绿色「刻录完成」banner。selftest 86 → 90 项（blockRanges 8 + mergeSessions 2，替换 usedEndSector 6 项）。

### 未完成（按优先级）

1. **追刻（核心差异化能力）＝写端已通，读端已解（本机），跨平台待验**：写端——框架封盘问题改由路线 B 解决（`cdrecord -multi` 保持 open，已接进 GUI）。读端——**macOS 只挂首 session 这个事实不变**（E-C/E-D 实测，UDF 与 ISO9660 皆然），但**本工具自己读盘不依赖挂载**：xorriso 走 `-load session N` 直读后续 session（对镜像已实测；真盘 = readcd dump 成镜像后走同一路径，见「已完成」传输层）；GUI 读盘浏览器 + probe `disc-tree` 都已接上（2026-10-16，设备路径 2026-10-17 补齐；**2026-10-19 已在真机刻录盘上端到端验证通过**，见 E-E）。剩余两条路径：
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
| E-E | 真盘读：`castburn-probe disc-tree` / GUI 浏览器读真机刻录盘 | readcd dump → xorriso 全链真机可用性（坑 30/32/33）；挂载中能否直读；导出比对 | 0 张（用已有刻录盘） | ✅ 2026-10-19：dump 190112s/371MB → 列 session 1 三文件 → GUI 列表 + 导出 `~/Documents`，`unzip -t` 全 OK；多 session 追刻盘 2026-12-04 验通（坑 35：readcd 钳死 + rzone 断链 → 分段直读 + `-load lba`） |
| E-F | `castburn-probe devaddr`（无盘可做）/ GUI 路线 B 真烧一次 | dev= 地址派生 + INQUIRY 匹配正确性（坑 31；RouteB 此前缺 dev=） | 0 张（diagnostic）/ 1 张盘（真烧） | devaddr ✅ 2026-10-19（真机返回 `IODVDServices/0`，读盘全链已用它）；GUI 真烧待做 |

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
    - 用户在用机器时不要盲发发送合成点击（可能点进用户窗口）。

**读真盘的传输层（2026-10-17 实测）：**

30. **Homebrew 的 xorriso 在 macOS 是 sg-dummy 编译，根本读不了真驱动器**：`xorriso -devices` 报 `libburn : WARNING : No MMC transport adapter is present. Running on sg-dummy.c.` + `No drives found`；任何 `/dev/diskN` 目标都会被 `not MMC and -drive_class 'caution' '/dev'` 拒绝——不管盘在不在、崩不崩，这是结构性缺席（libburn 没有 Darwin MMC 后端，只有 Linux/FreeBSD/libcdio 三种）。而 `/dev/diskN` 又是 `root:operator 640`，普通用户 `dd` 都读不了 → **真盘读盘必须先 dump 成镜像**。
    避免：读真盘走 `DiscReader.prepareReadTarget`（readcd dump 到 `~/Library/Caches/dev.castburn/disc-diskN-<已用扇区上界>.img` 再让 xorriso 读镜像，不 import 框架的 fixture 路径同款）；给 xorriso 传设备路径的直觉在 macOS 上是错的，别浪费排查时间。
    - **2026-10-19 补丁**：`prepareReadTarget` 原先用 `FileManager.fileExists(raw)` 判镜像，而 `/dev/disk4`、`/dev/rdisk4` 是真实存在的节点 → 设备路径被当文件放行、直接交给 xorriso，GUI 报截图里那条 `Drive address '/dev/disk4' rejected because: not MMC`。现在设备名判定（`DiscReader.deviceShortName`，纯函数、selftest 8 项）**先于**存在性检查；另外空白盘在读盘入口就拦下（`info.status.kind == .blank`），不再走 readcd 拿 `Sense Code: 0x64 (illegal mode for this track)` 的一堆噪音。
31. **cdrecord / readcd 在 macOS 必须显式 `dev=IODVDServices/N`**：无 bus scan（`cdrecord -scanbus` 直接报 "Bus scan not supported on this OS"），缺 `dev=` 默认 `IOBDServices/15` 必失败（2026-10-17 实测：`devaddr` 见光驱后 `cdrecord -inq` 无 dev= 仍 "No matching device IOBDServices/15 found"）。影响两处：`RouteB` 的 `burnArgs/fixArgs` 现在都拼 `dev=`（此前漏了，真机传 GUI 第一次烧录会炸）；读盘的 readcd 同理。地址派生 = `DiscImage.address`（`cdrecord -inq` 逐个试 `IODVDServices/N`，按显示名拆词匹配 INQUIRY 文本；单光驱取唯一可用项）。
32. **挂载态与设备节点名是读盘的两大隐形前提（2026-10-19 实测，连报四次错的中间两层）**：
    - **光驱盘挂的是整盘节点 `/dev/disk4`，不是分片 `/dev/disk4s0`**（`/sbin/mount` 实测：`/dev/disk4 on /Volumes/刻录 (cd9660, ...)`）。旧 `DiscReader.mountedVolumes` 只匹配 `hasPrefix("/dev/disk4s")`，于是把「已挂载」判成「未挂载」→ 读盘前的解挂重试与地址探测重试全部失效。
      正确做法：`DiscReader.mountPoint(inMountLine:disk:)` 同时认 `node == "/dev/diskN"` 与 `^/dev/diskN s[0-9]+$`（纯函数，selftest 6 项含 disk44 前缀陷阱）。
    - **盘挂着时 `cdrecord -inq` 拿不到 exclusive**（报 `Unable to get exclusive access to device`；同坑 15 的 diskarbitrationd 竞态）→ `DiscImage.address` 全试失败 → `读盘失败: 找不到可用的 SCSI 设备地址`。`prepareReadTarget` 现在先探测地址、失败且检测到挂载就先 `diskutil unmountDisk` 再探一次（不要先解挂再探：macOS <1s 自动重挂）。
    - 手动排查同样会被这层挡住：解挂后直接 `readcd` 基本必失败（自动重挂），脚本要按「起进程 → unmountDisk → 立刻读」的顺序卡窗口（坑 15 的 waiti 模式）。
33. **CDBOW 报的「预留未写」空 track，长度是剩余可写容量，不是数据长度**（2026-10-19 实测）：写过的 DVD-R 上 `status()` 有两个 track——`S1T1 incomplete start=0 len=190112`（真实数据）与 `S2T2 invisible start=218800 len=2079088`（= 剩余可写块数）。`DiscImage.usedEndSector` 若取 `max(start+len)` 会算出 2297888s = 4.71GB（整盘容量），readcd 读到盘尾报 `读取不完整：得到 389.3 MB，应为 4.71 GB`。
    避免：`TrackInfo.isEmpty` 从 `DRTrackIsEmptyKey`（`DRCoreDevice.h`）读入，`usedEndSector` 必须 `guard !t.isEmpty`。判据补充：`trackType == "invisible"` + len≈剩余容量，也是空 track 的标志。
34. **CDBOW 对 incomplete track 的 length 也可能是假值**（2026-12-04 实测，坑 33 的姊妹坑）：cdrecord -multi 写出的 open DVD-R（session 1 实际 320 扇区 / 640KB，3 个文档），CDBOW 报 `S1T1 DRTrackTypeIncomplete start=0 len=65264`（133.7MB）；驱动器自报 `readcd Capacity: 320 Blocks` 才是真值（坑 8 的坏盘也报过同款 65264，疑似该驱动 open track 的固定假值）。按假值 dump：readcd 钳到自报容量后**退出码 0** → `size == needed` 误报「读取不完整：得到 655 KB，应为 133.7 MB」。
    避免：`prepareReadTarget` 在 dump 前用 1 扇区 readcd 探测驱动器自报末端（失败且盘挂着 → 解挂重试一次），与 CDBOW 值取 min（`DiscImage.effectiveEndSector` 纯函数）；dump 前探测失败时 `dump` 内有事后兜底——从 readcd.log 解析 `Capacity:`/`Sectorsize:`（`DiscImage.capacityEndSector`），size 恰等于驱动器自报末端即接受为完整镜像（缓存文件名按钳制后的末端命名）。已关闭盘驱动器报整盘容量（恒 ≥ 数据末端），取 min 无副作用。selftest 78 → 86 项（intField/capacityEndSector/effectiveEndSector）。
35. **readcd 整段 dump 方案对追刻盘是死的（2026-12-04 实测，坑 34 的后续）**：cdrecord -multi 追刻盘（S1 320s + rzone 预留 + S2 @93952），`readcd sectors=0-94384` 只读出 320s 就停（驱动器自报 `Capacity: 320` 钳死整个读区间，后续 session 直接 0 字节；`sectors=93952-94384` 单读也 0 字节退出码 1）；rzone 预留区直读 EIO 还会卡内核 SCSI 重试 3+ 分钟（`/dev/rdiskN` 读未写区行为不定：有时立即 EIO 有时挂死）。且 `-toc` 只认 PVD 链，rzone 大间隙断链 → 镜像里只检出 S1。
    避免：读真盘改**按 track 分段直读 `/dev/rdiskN`**（`DiscImage.blockRanges` 首 track 钳制 + 后续 track CDBOW 值；`blockRead` 每块 60s 超时、ENOENT 重试——cdrecord/readcd 的 SCSI 访问会触发媒体重枚举，节点短暂消失）→ 零填充拼装稀疏镜像（`assembleImage`）；session 清单 = `-toc` + CDBOW track 起点补漏（`mergeSessions`）；加载/导出统一 `-load lba <startSector>`（与 `-load session N` 等效）。`/dev/rdiskN` 挂载态即可直读已写区（免解挂免 SCSI 独占），`/dev/diskN` 挂载态 EBUSY。selftest 86 → 90 项。
36. **macOS 26 上 `NSItemProvider.loadItem(forTypeIdentifier: "public.file-url")` 返回 `Data` 而非 `URL`（2026-12-05 实测）**：GUI 拖放文件静默丢失——drop 被接受（onDrop 返回 true、无报错），但 `item as? URL` 恒 nil（item 是 URL 字符串的 `Data`，hex dump 可读 `file:///...`），`pendingFiles` 不变。且 `loadFileRepresentation` 也不能用——返回临时副本（文件名字面 "file URL"、随后被清理，烧录时文件消失）。进程内复现 `experiments/work/drop-load-test.swift`（三 API 对照）。
    避免：取拖入文件原始路径用 `loadDataRepresentation(forTypeIdentifier: "public.file-url")` + `String(data:encoding:.utf8)` + `URL(string:)`（macOS 11+，app 目标 macOS 14）；别用 `loadItem` 再 `as? URL`（macOS 26 恒 nil），也别用 `loadFileRepresentation`（临时副本）。
