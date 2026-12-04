// DiscProbe.swift — 设备/盘状态探测（读侧，实验① 的核心）

import Foundation
import DiscRecording

public enum DiscProbe {

    /// 当前所有刻录设备及其盘状态。
    public static func devices() -> [DeviceInfo] {
        allDRDevices().map { deviceInfo($0) }
    }

    /// 按 BSD 名取设备（如 "disk2"），缺省取第一个。
    public static func device(bsdName: String? = nil) -> DRDevice? {
        let candidates = allDRDevices()
        guard let name = bsdName else {
            return candidates.first
        }
        if let exact = candidates.first(where: { $0.bsdName() == name }) {
            return exact
        }
        // BSD 名不带 disk 前缀时补全
        if let prefixed = candidates.first(where: { $0.bsdName() == "disk\(name)" }) {
            return prefixed
        }
        return candidates.first
    }

    public static func deviceInfo(_ device: DRDevice) -> DeviceInfo {
        let present = device.mediaIsPresent()
        // 直接读原始 status 字典（真机实测：typed 方法 mediaIsBlank() 对 open multi-session 盘不可靠）
        let media = present ? mediaInfo(of: device) : [:]
        let blank = present && ((media[isBlankKey] as? NSNumber)?.boolValue ?? false)
        let appendable = present && ((media[isAppendableKey] as? NSNumber)?.boolValue ?? false)
        let sessionCount = present ? (media[sessionCountKey] as? NSNumber)?.intValue ?? 0 : 0
        let tracks = trackInfos(of: device)
        let hasAudio = tracks.contains { $0.sessionFormat == "audio" }

        let kind = DiscStatus.classify(
            hasDrive: true,
            mediaPresent: present,
            mediaBlank: blank,
            mediaAppendable: appendable,
            hasAudioSession: hasAudio,
            sessionCount: sessionCount
        )

        let freeSectors = (media[blocksFreeKey] as? NSNumber).map { Int64($0.int64Value) }
        let blockSize = tracks.first?.packetSize ?? 2048

        return DeviceInfo(
            bsdName: device.bsdName(),
            displayName: device.displayName() ?? device.bsdName() ?? "unknown",
            writesCD: device.writesCD(),
            writesDVD: device.writesDVD(),
            status: DiscStatus(
                kind: kind,
                mediaType: friendlyMediaType(media[mediaTypeKey] as? String),
                sessionCount: sessionCount,
                freeSectors: (kind == .blank || kind == .appendable) ? freeSectors : nil,
                blockSize: blockSize
            )
        )
    }

    /// 设备原始状态字典（调试用，实验① 观察真实键值）。
    public static func rawStatus(of device: DRDevice) -> [AnyHashable: Any] {
        device.status() ?? [:]
    }

    /// JSON 安全的状态字典（DRTrack → properties 字典，可序列化用于调试输出）。
    public static func jsonSafeStatus(of device: DRDevice) -> [AnyHashable: Any] {
        sanitize(device.status() ?? [:]) as? [AnyHashable: Any] ?? [:]
    }

    private static func sanitize(_ value: Any) -> Any {
        if let track = value as? DRTrack {
            return (track.properties() ?? [:]) as Any
        }
        if let dict = value as? [AnyHashable: Any] {
            return dict.mapValues { sanitize($0) }
        }
        if let array = value as? [Any] {
            return array.map { sanitize($0) }
        }
        return value
    }

    /// 从 status 字典取 media info 子字典。
    private static func mediaInfo(of device: DRDevice) -> [AnyHashable: Any] {
        (device.status() ?? [:])[mediaInfoKey] as? [AnyHashable: Any] ?? [:]
    }

    /// session format：新版 CDBOW 是 NSNumber（0=data, 1=audio），兼容旧版字符串。
    private static func sessionFormatName(_ value: Any?) -> String {
        if let s = value as? String { return s }
        switch (value as? NSNumber)?.intValue {
        case 0: return "data"
        case 1: return "audio"
        default: return "?"
        }
    }

    /// 把 CDBOW 常量名（如 "DRDeviceMediaTypeDVDRW"）映射成友好名称。
    private static func friendlyMediaType(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let name = raw.replacingOccurrences(of: "DRDeviceMediaType", with: "")
        switch name {
        case "CDROM": return "CD-ROM"
        case "CDR": return "CD-R"
        case "CDRW": return "CD-RW"
        case "DVDROM": return "DVD-ROM"
        case "DVDRAM": return "DVD-RAM"
        case "DVDR": return "DVD-R"
        case "DVDRW": return "DVD-RW"
        default: return raw
        }
    }


    /// 盘上所有 track 的内省（含 session 号、类型、起止）。
    public static func trackInfos(of device: DRDevice) -> [TrackInfo] {
        guard device.mediaIsPresent() else { return [] }
        let media = mediaInfo(of: device)
        // 新版 CDBOW：DRDeviceTrackRefsKey = DRTrack 对象数组（首选）；
        // DRDeviceTrackInfoKey = 以 track 描述为键的字典（兜底）。真机实测 2026-07-16。
        var entries: [Any]
        if let refs = media[trackRefsKey] as? [Any] {
            entries = refs
        } else if let infoDict = media[trackInfoKey] as? [AnyHashable: Any] {
            entries = Array(infoDict.values)
        } else {
            entries = []
        }
        return entries.compactMap { entry in
            // 新版 CDBOW：track 条目是 DRTrack 对象，属性从 properties 字典读
            let d: [AnyHashable: Any]
            if let track = entry as? DRTrack, let p = track.properties() {
                d = p
            } else if let dict = entry as? [AnyHashable: Any] {
                d = dict
            } else {
                return nil
            }
            let num = { (k: String) -> Int in
                (d[k] as? NSNumber)?.intValue ?? 0
            }
            return TrackInfo(
                sessionNumber: num(sessionNumberKey),
                trackNumber: num(trackNumberKey),
                trackType: (d[trackTypeKey] as? String) ?? "?",
                sessionFormat: sessionFormatName(d[sessionFormatKey]),
                startAddress: (d[trackStartAddressKey] as? NSNumber).map { String($0.int64Value) },
                lengthSectors: (d[trackLengthKey] as? NSNumber).map { Int64($0.uint32Value) },
                packetSize: (d[blockSizeKey] as? NSNumber).map { Int($0.intValue) } ?? 2048,
                isEmpty: (d[isEmptyTrackKey] as? NSNumber)?.boolValue ?? false
            )
        }
    }

    // MARK: - 键（新版 CDBOW 头文件均为 NSString* const，Swift 直接是 String）

    private static let trackInfoKey = DRDeviceTrackInfoKey
    private static let mediaInfoKey = DRDeviceMediaInfoKey
    private static let sessionNumberKey = DRSessionNumberKey
    private static let trackNumberKey = DRTrackNumberKey
    private static let trackTypeKey = DRTrackTypeKey
    private static let sessionFormatKey = DRSessionFormatKey
    private static let trackStartAddressKey = DRTrackStartAddressKey
    private static let trackLengthKey = DRTrackLengthKey
    private static let trackPacketSizeKey = DRTrackPacketSizeKey
    private static let trackRefsKey = DRDeviceTrackRefsKey
    private static let sessionCountKey = DRDeviceMediaSessionCountKey
    private static let blocksFreeKey = DRDeviceMediaBlocksFreeKey
    private static let isBlankKey = DRDeviceMediaIsBlankKey
    private static let isAppendableKey = DRDeviceMediaIsAppendableKey
    private static let mediaTypeKey = DRDeviceMediaTypeKey
    private static let blockSizeKey = DRBlockSizeKey
    /// `DRTrackIsEmptyKey`（`DRCoreDevice.h`）：写盘上预留未写的空 track，长度是「剩余容量」而非真实数据。
    private static let isEmptyTrackKey = DRTrackIsEmptyKey
}
