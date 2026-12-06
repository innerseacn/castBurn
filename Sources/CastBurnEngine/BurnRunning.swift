// BurnRunning.swift — 刻录接缝：接口 + 它自己的词汇
//
// 适配器（实现本协议的模块）：CDBOW 后端 `BurnOperation`（Burner.swift）、cdrecord 后端 `RouteBOperation`（RouteB.swift）。
// 「加第三条烧录路线时 UI 无需改动」这条规矩成立的前提，是接口和它的值类型都不属于任何适配器——
// 所以进度类型叫 `BurnProgress`，不叫 `BurnOperation.Progress`（见票 #16）。

/// 一次烧录的可见进度。`percent` 为 -1 表示该后端不回报百分比（GT33N 的 burning 阶段、cdrecord 的管道输出，GUI 钳到 0，见坑 7）。
public struct BurnProgress: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case idle
        case preparing
        case burning
        case verifying
        case done
        case failed(String)
    }

    public var state: State
    public var percent: Double

    public init(state: State, percent: Double) {
        self.state = state
        self.percent = percent
    }

    /// 终态 = `done` / `failed`。两个适配器原先各写了一遍同样的 switch。
    public var isFinished: Bool {
        switch state {
        case .done, .failed:
            return true
        default:
            return false
        }
    }
}

/// 刻录操作统一接口：CDBOW 后端（`BurnOperation`）与路线 B 后端（`RouteBOperation`）都实现它，
/// GUI（Sources/castburn）只依赖本协议，因此加第三条烧录路线时 UI 层无需改动。
public protocol BurnRunning: AnyObject {
    var progress: BurnProgress { get }
    var isFinished: Bool { get }
    /// 轮询一次后端状态并刷新 `progress`（cdrecord 后端由后台线程自己更新，这里是空实现）。
    func poll()
    /// 失败时给调用方的诊断文本（CDBOW = 原始状态字典；cdrecord = 日志尾巴）。
    func statusSummary() -> String
    /// 中止。**刻录进行中必须拒绝中断**（半途杀进程会卡死光驱、可能报废盘，见 AGENTS 坑 24/26）。
    func abort()
}

public extension BurnRunning {
    /// 缺省实现：进度到终态即结束。适配器只在需要额外条件时才自己实现。
    var isFinished: Bool { progress.isFinished }
}
