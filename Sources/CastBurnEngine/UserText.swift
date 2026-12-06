// UserText.swift — 「错误 → 给用户看的一行」这条规矩只此一处
//
// 之前同一行判断散在四个地方（GUI 的 `guiErrorText`、路线 B 的 catch、probe 的两处 catch），
// 而 GUI 另一处 catch 用的又是 `localizedDescription`——同一个错误在两个面板上措辞不同。
// 判断本身很薄，但它决定用户看到什么，散着就会漂（票 #17）。

import Foundation

public enum UserText {
    /// 引擎错误（`EngineError`）自带中文 `errorDescription`，优先用它；
    /// 其余错误退回可打印形式（`"\(error)"`，保留 `Error Domain=… Code=…`，
    /// 失败排查要看原始字典，见 README「已知行为」与坑 5）。
    public static func text(for error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? "\(error)"
    }
}
