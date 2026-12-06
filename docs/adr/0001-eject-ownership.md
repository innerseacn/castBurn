# ADR-0001: 盘操作（eject / unmount）归属 DiscReader

Status: Accepted (2026-12-05)

## Context

`DiscReader` 原本负责读盘（列 session、目录树、导出）。票 #02 把 `eject` 作为公共 API 加进来后，评审指出这是 Divergent Change：盘操作与读盘枚举混在一个模块。把盘操作搬走要么新建 `DiscUtility` 并让两边都依赖它，要么保留在 `DiscReader`。

`eject` 的实现依赖 `mountedVolumes` / `unmountDisk`（挂载检测与解挂），而这两个函数同时服务于读盘前的解挂流程（AGENTS.md 坑 32）。三者共用设备节点归一化（票 #08 的 `diskNode` 纯函数，2026-12-06 票 #14 起是 `DiscSource.swift` 的 `DiscNode` 值 + `DiscReader.driveNode`）。

## Decision

保留 `eject` / `unmountDisk` / `mountedVolumes` 在 `DiscReader`，不抽 `DiscUtility`。

理由：
- 三者共用同一套挂载检测与节点归一化，拆开会制造跨模块依赖或复制逻辑；
- 当前只有一个消费方（GUI 的 `AppModel` / `DiscBrowserModel`），分层纯粹性的收益小于新增模块的复杂度；
- 票 #09 已把 UI 文案从引擎移回 GUI（`eject` 只返回 `EjectOutcome`），分层错位的主要问题已经解决。

## Consequences

- `DiscReader` 继续兼任读盘与盘操作；新增盘操作时先回看本 ADR，不要随手散落。
- 若未来出现第二个独立的盘操作消费方，或 `DiscReader` 职责继续膨胀，再重新评估拆分——届时用新 ADR 取代本条。
