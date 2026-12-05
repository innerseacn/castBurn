# 合并 eject 编排重复：单一路径、单一命名、UI 文案回 GUI

Type: task
Status: resolved

## 问题

票 #02 在 GUI 两处各写了一遍同一套异步编排，且引擎返回了面向用户的文案，层次错位。

## 背景

- 重复形状：`busy/ejecting` 标志 → `DispatchQueue.global` → do/catch → `DispatchQueue.main.async` 复位。
  - `Sources/castburn/CastBurnApp.swift:94-116`（`AppModel.ejectDisc`）
  - `Sources/castburn/DiscBrowserView.swift:67-87`（`DiscBrowserModel.eject`）
  - 同文件已有 4 处同类形状：`load`、`unmount`、`exportSelected`（`DiscBrowserView.swift`）。
- 重复表达式：`(error as? LocalizedError)?.errorDescription ?? "\(error)"` 出现在 `CastBurnApp.swift:112` 与 `DiscBrowserView.swift:82`。
- 命名不一致：同一概念在 AppModel 叫 `ejecting`，在 DiscBrowserModel 叫 `busy`；`let what = try DiscReader.eject(...)`（`CastBurnApp.swift:103`）名字不表意。
- 分层：`DiscReader.eject` 返回 `"已弹出"` / `"已解挂并弹出"`（`Sources/CastBurnEngine/DiscReader.swift:437`），GUI 再拼 `"光盘\(what)"`（`CastBurnApp.swift:107`）——引擎产 UI 文案。
- 次要：`@Published var ejecting` 声明在类中部（`CastBurnApp.swift:95`），未与其他 published 状态（16-28 行）放在一起。

## 要做的

1. 引擎 `eject` 返回值类型结果（如 `enum EjectOutcome { case ejected, unmountedAndEjected }` 或 `Bool wasMounted`），UI 文案只留在 GUI（`"光盘已弹出"` / `"光盘已解挂并弹出"` 继续走 `model.success` / `error`）。
2. 抽一个统一的「后台执行 + 主线程回写」辅助（AppModel / DiscBrowserModel 各一个不用强求共享，但形状只能有一份），并让 `load`/`unmount`/`exportSelected`/`eject` 都走它；错误文案格式化收敛成一个函数。
3. 命名统一：`ejecting` 与 `busy` 取同一语义名（按各自模型语境择一），`what` 换成表意名字。
4. 把 `ejecting` 挪到其他 `@Published` 声明区。
5. 验收：`swift build && swift run selftest` 全绿；GUI 两个入口的弹出成功/失败文案与票 #02 一致（`光盘已弹出` / `光盘已解挂并弹出` / `弹出失败: ...`）。

## Answer（2026-12-05）

- 引擎 `DiscReader.eject` 改返回 `EjectOutcome`（`ejected` / `unmountedAndEjected`），不再返回中文文案；GUI 由 `outcome` 拼 `光盘已弹出` / `光盘已解挂并弹出`，失败仍走 `lastError`。
- `DiscBrowserModel` 新增 `runBackground<Result>`，load / unmount / exportMerged / exportSelected / eject 全部走它；该文件 `DispatchQueue.global` 只剩 1 处。
- 错误文案格式化收敛到 GUI 级 `guiErrorText`（`LocalizedError` 引用只剩 1 处）；`what` → `outcome`；`ejecting` 归入 `@Published` 声明区。
- 验收：`swift build && swift run selftest`（94 项）全绿；GUI 浏览器重构后加载正常（截图 `experiments/work/ticket09-browser.png`）。真机弹出文案需盘在位，静态核对与票 #02 一致。
