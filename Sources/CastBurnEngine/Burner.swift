// Burner.swift — UDF 写入编排（写侧，实验②③ 的核心）
//
// 管线：文件树(DRFolder/DRFile) → DRTrack(trackForRootFolder:) → DRBurn(writeLayout:)
// UDF 约定：纯 UDF（不设 ISO9660 mask），UDF 1.02，卷集标识固定 "CASTBURN01"，
// 写后保持盘打开（setAppendable(true)）以便后续追刻。
//
// 跨平台兼容的关键（v0 假设，待实验③ 验证）：
//   CDBOW 引擎在追加 UDF session 时自动执行 UDF "incremental write"
//   （新写 PVD/anchor 并把 volume descriptor 序号顺延）。若 Windows 无法识别
//   追刻后的盘，回退方案是应用层显式簿记：
//     kDRUDFVolumeSequenceNumber / kDRUDFMaxVolumeSequenceNumber /
//     kDRUDFPrimaryVolumeDescriptorNumber（DRContentProperties.h:413-431）
//   需先从已刻盘读出当前值（见 TODO，可能要用 drutil dumpudf 或解析 PVD 块）。

import Foundation
import DiscRecording

public struct BurnOptions: Sendable {
    /// 写后校验（强烈建议 true；v1 验收含可读回）
    public var verify: Bool
    /// 使用设备支持的最高刻录速度
    public var maxSpeed: Bool
    /// 写入后挂载卷
    public var mountAfter: Bool

    public init(verify: Bool = true, maxSpeed: Bool = true, mountAfter: Bool = true) {
        self.verify = verify
        self.maxSpeed = maxSpeed
        self.mountAfter = mountAfter
    }
}

// 刻录接缝 `BurnRunning` 与进度值 `BurnProgress` 见 BurnRunning.swift（本文件只是 CDBOW 适配器）。

/// 刻录操作句柄。调用方通过 poll() 轮询进度（v0 简化；后续可换通知驱动）。
public final class BurnOperation: BurnRunning {


    public private(set) var progress = BurnProgress(state: .idle, percent: 0)
    private let burn: DRBurn
    private let fileLog: BurnLog
    /// 上一次已记日志的状态（poll 频繁，只在状态变化时记一行）
    private var lastStateKey: String?

    init(burn: DRBurn, log: BurnLog) {
        self.burn = burn
        self.fileLog = log
    }

    /// 本次烧录的日志文件路径（nil = 日志未启用）
    public var logFileURL: URL? { fileLog.fileURL }


    /// 轮询一次 burn 状态，刷新 progress。
    public func poll() {
        let status = burn.status() as? [AnyHashable: Any] ?? [:]
        let state = (status[cdbowKey(kDRStatusStateKey)] as? String) ?? ""
        let pct = (status[cdbowKey(kDRStatusPercentCompleteKey)] as? NSNumber).map { Double($0.doubleValue) } ?? 0

        let newState: BurnProgress.State
        switch state {
        case cdbowKey(kDRStatusStateNone):
            newState = .idle
        case cdbowKey(kDRStatusStatePreparing):
            newState = .preparing
        case cdbowKey(kDRStatusStateSessionOpen), cdbowKey(kDRStatusStateTrackOpen),
             cdbowKey(kDRStatusStateTrackWrite), cdbowKey(kDRStatusStateTrackClose),
             cdbowKey(kDRStatusStateSessionClose), cdbowKey(kDRStatusStateFinishing):
            newState = .burning
        case cdbowKey(kDRStatusStateVerifying):
            newState = .verifying
        case cdbowKey(kDRStatusStateDone):
            newState = .done
        default:
            var err: String? = nil
            if let es = status[cdbowKey(kDRErrorStatusKey)] as? [AnyHashable: Any] {
                if let s = es[cdbowKey(kDRErrorStatusErrorStringKey)] as? String {
                    err = s
                } else if let code = es[cdbowKey(kDRErrorStatusErrorKey)] as? NSNumber {
                    err = "CDBOW 错误码 \(code.intValue)"
                }
            }
            newState = .failed(err ?? state)
        }
        progress = BurnProgress(state: newState, percent: pct)
        let key = String(describing: newState)
        if key != lastStateKey {
            lastStateKey = key
            fileLog.log("state: \(key) \(Int(pct))%")
        }
        if progress.isFinished {
            fileLog.log("final raw status:\n" + rawStatusText() + "\n")
            fileLog.log("result: \(key)\n")
            fileLog.close()
        }
    }

    /// 原始 burn 状态字典（调试用）。
    public func rawStatus() -> [AnyHashable: Any] {
        burn.status() as? [AnyHashable: Any] ?? [:]
    }
    /// 原始状态字典的格式化摘要（刻录失败时用于诊断）。
    public func statusSummary() -> String {
        let raw = rawStatusText()
        if let p = fileLog.fileURL {
            return raw + "\n完整日志: \(p.path)"
        }
        return raw
    }

    /// 原始状态字典的格式化文本（诊断内容本体）。
    private func rawStatusText() -> String {
        rawStatus()
            .sorted { String(describing: $0.key) < String(describing: $1.key) }
            .map { key, value in "  \(key): \(value)" }
            .joined(separator: "\n")
    }

    public func abort() {
        burn.abort()
    }
}

public enum Burner {

    /// 把一组文件/文件夹写成（追刻）一个 UDF session。
    ///
    /// 返回值就绪后已 `writeLayout`（异步烧录）；用 `operation.poll()` 观察进度。
    @discardableResult
    public static func start(device: DRDevice,
                             files: [URL],
                             options: BurnOptions = BurnOptions()) throws -> BurnOperation {
        let log = BurnLog()
        log.log("burn start (CDBOW)")
        log.log("device=\(device.displayName() ?? device.bsdName() ?? "-")")
        log.log("files: \(files.map { $0.path }.joined(separator: " "))")
        log.log("options: verify=\(options.verify) maxSpeed=\(options.maxSpeed) mountAfter=\(options.mountAfter) appendable=true")
        let root = try makeRootFolder(from: files)
        guard let track = DRTrack(forRootFolder: root) else {
            throw EngineError.cannotCreateTrack
        }
        guard let burn = DRBurn(for: device) else {
            throw EngineError.deviceGone
        }

        burn.setVerifyDisc(options.verify)
        burn.setCompletionAction(options.mountAfter ? DRBurnCompletionActionMount : DRBurnCompletionActionEject)
        if options.maxSpeed {
            burn.setRequestedBurnSpeed(DRDeviceBurnSpeedMax)
        }
        // 关键：保持盘打开，允许下一次追刻（CD-R multi-session / UDF incremental write）
        burn.setAppendable(true)

        let op = BurnOperation(burn: burn, log: log)
        burn.writeLayout(track)
        return op
    }

    // MARK: - 文件树构建

    /// 虚拟根 + 实际文件/文件夹子节点；设置 UDF 卷级属性。
    private static func makeRootFolder(from urls: [URL]) throws -> DRFolder {
        guard let root = DRFolder.virtualFolder(withName: "CASTBURN") else {
            throw EngineError.cannotCreateTrack
        }
        let fm = FileManager.default
        for url in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else {
                throw EngineError.cannotCreateFileObject(url.path)
            }
            let child: DRFSObject
            if isDir.boolValue {
                guard let folder = DRFolder(path: url.path) else {
                    throw EngineError.cannotCreateFileObject(url.path)
                }
                child = folder
            } else {
                guard let file = DRFile(path: url.path) else {
                    throw EngineError.cannotCreateFileObject(url.path)
                }
                child = file
            }
            root.addChild(child)
        }

        // 卷级 UDF 属性（DRContentProperties.h）：
        //  - 写版本 UDF 1.02（Windows LFS 同款基础版本）
        //  - Volume Set ID 固定 12 字节内 ASCII（UDF 规范上限 32 字节）
        root.setProperty(kDRUDFVersion102,
                         forKey: cdbowKey(kDRUDFWriteVersion),
                         inFilesystem: DRUDF)
        root.setProperty("CASTBURN01" as NSString,
                         forKey: cdbowKey(kDRUDFVolumeSetIdentifier),
                         inFilesystem: DRUDF)
        return root
    }
}
