// RunOffMain.swift — 一次性后台工作 + 回主线程报告（AppModel 与 DiscBrowserModel 共用）
//
// 「起后台 → 无论成败都关掉 busy、失败变成给用户的一行」这套纪律原先在两个模型里各写一遍：
// DiscBrowserModel 的 `runBackground`，和 AppModel.ejectDisc 里手写的 `DispatchQueue.global` + 两份收尾。
// 改一处就会漏另一处（票 #17）。错误转文案由引擎的 `UserText` 负责，这里只管挪线程和报告。

import Foundation
import CastBurnEngine

/// 跑一次性工作：`onBusy` 报告是否在跑；失败时 `onError` 收到转好的一行（开始时收到 nil = 清掉上一次的错误）；
/// `onFinish` 是成功与失败都要做的收尾（清进度、清状态行）。所有回调都在主线程。
func runOffMain<Result>(
    onBusy: @escaping (Bool) -> Void,
    onError: @escaping (String?) -> Void,
    onFinish: @escaping () -> Void = {},
    work: @escaping () throws -> Result,
    onSuccess: @escaping (Result) -> Void
) {
    onBusy(true)
    onError(nil)
    DispatchQueue.global(qos: .userInitiated).async {
        let outcome: Result
        do {
            outcome = try work()
        } catch {
            let text = UserText.text(for: error)
            DispatchQueue.main.async {
                onBusy(false)
                onFinish()
                onError(text)
            }
            return
        }
        DispatchQueue.main.async {
            onBusy(false)
            onFinish()
            onSuccess(outcome)
        }
    }
}
