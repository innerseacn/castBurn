# 操作行门控回归：浏览按钮被盘在位判断吞掉，开发钩子失效

Type: task
Status: resolved

## 问题

票 #02 落地时把操作行改成「盘在位才显示」的 `if`，并把原有「浏览光盘内容…」按钮一起套了进去，导致 `CASTBURN_INDEV` 开发钩子（无盘时用 fixture 调 UI／截图，见 AGENTS.md 踩坑 29）失效。

## 背景

- 位置：`Sources/castburn/CastBurnApp.swift:216-227`。
- 旧行为：`if canBrowse { Button("浏览光盘内容…") }`；`canBrowse`（`CastBurnApp.swift:178-181`）在 `kind == .appendable || .sealed` **或** 设置了 `CASTBURN_INDEV` 时为真。
- 新行为：外层 `if model.discStatus.kind != .noDrive && ... != .noMedia` 包住整个 HStack；无实体盘时 `kind == .noDrive` → 浏览按钮被藏，`CASTBURN_INDEV` + `CASTBURN_OPEN_BROWSER` 之外的手动入口没了。
- 同源问题：`CASTBURN_INDEV` 下 `selectedBsd == nil`，浏览器顶栏「弹出光盘」仍可见，但 `DiscBrowserModel.eject` 在 `guard let bsd else { return }` 静默返回，按钮点了没反应也没提示（`Sources/castburn/DiscBrowserView.swift:67-87`）。

## 要做的

1. 浏览按钮恢复按 `canBrowse` 独立门控；「弹出光盘」只按盘在位（非 `noDrive`/`noMedia`）门控。文字按钮放在同一 HStack 即可。
2. 无 `bsdName` 时（fixture / 开发钩子）隐藏或禁用弹出按钮，并给出 `help` 说明；不要留可见的死按钮。
3. `AppModel.ejectDisc` 的 `guard let bsd = selectedBsd`（`CastBurnApp.swift:99`）与显示条件对齐——显示与可执行必须同源，避免「状态 kind 说有盘、bsd 为空」的分叉。
4. 验收：`CASTBURN_INDEV=<fixture> CASTBURN_OPEN_BROWSER=1 ./experiments/run-gui-bundle.sh` 下浏览按钮可见、弹出按钮不可静默空转；有真盘时两按钮行为不变。

## 已知残余风险（本票不强制）

- `DiscReader.eject` 先查 `mountedVolumes` 再 eject，两步之间若发生自动重挂（坑 15/32）未处理；eject 通常仍成功。若要处理，失败时重试一次即可。

## Answer（2026-12-05）

- 浏览按钮恢复按 `canBrowse` 独立门控，去掉「盘在位」外层 `if`；`CASTBURN_INDEV` 无盘时仍可见。
- 弹出按钮只在盘在位且 `selectedBsd != nil` 时显示（`ContentView.hasEjectableDisc`），与 `AppModel.ejectDisc` 的 guard 同源。
- 浏览器内无 `bsdName`（fixture / 开发钩子）时弹出按钮禁用并带 help，不再点了静默返回。
- 验收：INDEV 主界面截图 `experiments/work/ticket07-main.png`（浏览按钮可见、弹出隐藏）、浏览器截图 `ticket07-browser2.png`（弹出禁用）；`swift build` + `swift run selftest` 全绿。
