// castburn-probe — CLI 原型：三验收实验（实验①②③）+ 盘布局 dump
//
//   castburn-probe devices            列出所有刻录设备及盘状态
//   castburn-probe disc [bsd]         dump 盘上 session/track 布局（实验①）
//   castburn-probe burn <路径>... [--bsd <diskN>] [--no-verify]
//                                     把文件写成 UDF session（实验②首写 / ③追刻）

import CastBurnEngine
import Foundation
import DiscRecording

func usage() {
    print("""
    castburn-probe
      devices                 列出所有刻录设备及盘状态
      caps [bsd]              打印设备写能力键（CanWrite*/Strategy/Profile）
      disc [bsd]              dump 盘上 session/track 布局（实验①：读 multi-session 布局）
      disc-tree [--indev <路径|diskN>] [--session N] [--extract <盘内路径> <本地目录>]...
                              读盘：列 session、列任意 session 的目录树（xorriso），可导出选中项
                              缺省 --indev = 第一个光驱；缺省 session = 最新
                              设备目标先分段直读拼成缓存镜像（brew xorriso 不认驱动器）
      devaddr                诊断：列出设备 → 派生的 cdrecord/readcd 的 dev= 地址 + INQUIRY
      tray <close|eject> [bsd] 软件开关托盘（等价重新插盘，让光驱刷新盘结构缓存）
      burn <路径>...           写入 UDF session（实验②空白盘首写 / 实验③追刻）
        --bsd <diskN>         指定设备（缺省第一个设备）
        --no-verify           跳过写后校验
    """)
}

let args = Array(CommandLine.arguments.dropFirst())
guard let cmd = args.first else {
    usage()
    exit(2)
}

/// 递归打印 CDBOW 字典（键可能是非字符串类型，JSON 序列化会崩）。
func dumpCDBOW(_ value: Any, _ indent: String = "") {
    if let track = value as? DRTrack {
        print("\(indent)DRTrack → \(track.properties() ?? [:])")
        return
    }
    if let dict = value as? [AnyHashable: Any] {
        print("\(indent){")
        for (k, v) in dict {
            print("\(indent)  key=[\(type(of: k))] \"\(k)\"")
            dumpCDBOW(v, indent + "    ")
        }
        print("\(indent)}")
        return
    }
    if let arr = value as? [Any] {
        print("\(indent)[\(arr.count) 项]")
        for item in arr { dumpCDBOW(item, indent + "  ") }
        return
    }
    print("\(indent)\(value)  (\(type(of: value)))")
}

func flagValue(_ name: String, in rest: [String]) -> String? {
    guard let i = rest.firstIndex(of: name) else { return nil }
    return rest.indices.contains(i + 1) ? rest[i + 1] : nil
}

/// 构建与 Burner.start 相同的虚拟根 + track，但只 dump 属性不烧录。
func buildLayoutOnly(files: [URL]) throws -> DRTrack? {
    let root = DRFolder.virtualFolder(withName: "CASTBURN")
    guard let root else { return nil }
    let fm = FileManager.default
    for url in files {
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return nil }
        let child: DRFSObject = isDir.boolValue
            ? DRFolder(path: url.path) ?? DRFile(path: url.path)
            : DRFile(path: url.path) ?? DRFolder(path: url.path)
        root.addChild(child)
    }
    root.setProperty(kDRUDFVersion102, forKey: cdbowKey(kDRUDFWriteVersion), inFilesystem: DRUDF)
    root.setProperty("CASTBURN01" as NSString, forKey: cdbowKey(kDRUDFVolumeSetIdentifier), inFilesystem: DRUDF)
    return DRTrack(forRootFolder: root)
}


switch cmd {
case "devices":
    let devices = DiscProbe.devices()
    if devices.isEmpty {
        print("（未检测到刻录设备）")
    }
    for d in devices {
        print("· \(d)")
    }

case "caps":
    let rest = Array(args.dropFirst())
    let bsd = rest.first(where: { !$0.hasPrefix("--") })
    guard let device = DiscProbe.device(bsdName: bsd) else {
        print("错误：未找到设备 \(bsd ?? "(第一个设备)")")
        exit(1)
    }
    let info = device.info() ?? [:]
    print("设备: \(device.displayName() ?? "unknown")")
    print("writesCD=\(device.writesCD()) writesDVD=\(device.writesDVD())")
    let desc = { (v: Any?) -> String in
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return "\(n)" }
        if let b = v as? Bool { return "\(b)" }
        return "\(v as Any)"
    }
    if let caps = info[DRDeviceWriteCapabilitiesKey] as? [AnyHashable: Any] {
        print("写能力字典 (info[\(DRDeviceWriteCapabilitiesKey)]):")
        for k in caps.keys.compactMap({ $0 as? String }).sorted() {
            print("  \(k) = \(desc(caps[k]))")
        }
    } else {
        print("（info 里没有 \(DRDeviceWriteCapabilitiesKey) 子字典）")
    }
    let top = info.keys.compactMap { $0 as? String }.sorted()
    for k in top where k.contains("Strategy") || k.contains("Interconnect") || k.contains("Vendor") || k.contains("Product") {
        print("  info[\(k)] = \(desc(info[k]))")
    }
    let media = DiscProbe.deviceInfo(device).status
    print("盘状态: \(media)")

case "tray":
    let rest = Array(args.dropFirst())
    let action = rest.first ?? "close"
    let bsd = rest.dropFirst().first(where: { !$0.hasPrefix("--") })
    guard let device = DiscProbe.device(bsdName: bsd) else {
        print("错误：未找到设备 \(bsd ?? "(第一个设备)")")
        exit(1)
    }
    let ok: Bool
    switch action {
    case "eject": ok = device.openTray()
    case "close": ok = device.closeTray()
    default: print("错误：tray 只接受 close|eject"); exit(2)
    }
    print(ok ? "✅ tray \(action) 成功" : "❌ tray \(action) 失败")
    if !ok { exit(1) }

case "disc":
    let raw = args.contains("--raw")
    let bsd = args.dropFirst().first(where: { !$0.hasPrefix("--") })
    guard let device = DiscProbe.device(bsdName: bsd) else {
        print("错误：未找到设备 \(bsd ?? "(第一个设备)")")
        exit(1)
    }
    let info = DiscProbe.deviceInfo(device)
    print("设备: \(info.displayName)  状态: \(info.status)")
    let tracks = DiscProbe.trackInfos(of: device)
    if tracks.isEmpty {
        print("（无 track 信息——盘未就绪或纯空白盘）")
    } else {
        print("session/track 布局（实验① 观测点）:")
        for t in tracks {
            print("  \(t)")
        }
        let sessions = Set(tracks.map(\.sessionNumber)).sorted()
        print("共 \(sessions.count) 个 session: \(sessions)")
    }
    if raw {
        func dump(_ value: Any, _ indent: String) {
            if let track = value as? DRTrack {
                let p = track.properties() ?? [:]
                print("\(indent)DRTrack → \(p)")
                return
            }
            if let dict = value as? [AnyHashable: Any] {
                print("\(indent){")
                for (k, v) in dict {
                    print("\(indent)  key=[\(type(of: k))] \"\(k)\"")
                    dump(v, indent + "    ")
                }
                print("\(indent)}")
                return
            }
            if let arr = value as? [Any] {
                print("\(indent)[\(arr.count) 项]")
                for item in arr { dump(item, indent + "  ") }
                return
            }
            print("\(indent)\(value)  (\(type(of: value)))")
        }
        print("--- 原始 status() ---")
        dump(DiscProbe.rawStatus(of: device), "  ")
    }
case "layout":
    let rest = Array(args.dropFirst())
    let urls = rest.filter { !$0.hasPrefix("--") }.map { URL(fileURLWithPath: $0) }
    guard let track = try buildLayoutOnly(files: urls) else {
        print("错误：无法构建 track")
        exit(1)
    }
    print("构建的 track 属性（将写入的 packet size 等）:")
    dumpCDBOW(track.properties() ?? [:])

case "disc-tree":
    var rest = Array(args.dropFirst())
    let indev = flagValue("--indev", in: rest)
    let sessionArg = flagValue("--session", in: rest).flatMap(Int.init)
    // --extract <盘内路径> <本地目标目录>，可重复
    var extracts: [(String, String)] = []
    while let i = rest.firstIndex(of: "--extract") {
        guard rest.count > i + 2 else {
            print("错误：--extract 需要两个参数：<盘内路径> <本地目标目录>")
            exit(2)
        }
        extracts.append((rest[i + 1], rest[i + 2]))
        rest.removeSubrange(i...(i + 2))
    }
    do {
        var lastPercent = -1
        let target = try DiscReader.prepareReadTarget(indev) { p in
            let percent = Int(p * 100)
            if percent != lastPercent {
                lastPercent = percent
                FileHandle.standardError.write("\r正在读取光盘数据（首次需生成临时镜像）… \(percent)%".data(using: .utf8)!)
            }
        }
        if lastPercent >= 0 { FileHandle.standardError.write("\n".data(using: .utf8)!) }
        print("目标: \(target.path)")
        let sessions = target.sessions
        guard !sessions.isEmpty else {
            print("错误：盘上没有可读的 session（空白盘？）")
            exit(1)
        }
        print("共 \(sessions.count) 个 session:")
        for s in sessions {
            print("  \(s)\(s.index == DiscReader.defaultSessionIndex(in: sessions) ? "  ← 缺省" : "")")
        }
        guard let session = sessionArg ?? DiscReader.defaultSessionIndex(in: sessions),
              let sel = sessions.first(where: { $0.index == session }) else {
            print("错误：无法确定要读的 session")
            exit(1)
        }
        let entries = try DiscReader.entries(target: target.path, startLba: sel.startSector)
        print("session \(session) 目录树（\(entries.count) 项）:")
        for e in entries {
            let kind = e.isDirectory ? "d" : "-"
            let size = e.isDirectory ? "" : ByteCountFormatter.string(fromByteCount: e.sizeBytes, countStyle: .file)
            print("  \(kind)  \(size.padding(toLength: 10, withPad: " ", startingAt: 0))  \(e.mtimeUTC ?? "?")  \(e.path)")
        }
        for (item, dest) in extracts {
            print("导出 \(item) → \(dest) …")
            try DiscReader.extract(target: target.path, startLba: sel.startSector, items: [item], to: dest)
            print("  ✅ 完成")
        }
    } catch {
        print("错误：\(UserText.text(for: error))")
        exit(1)
    }


case "devaddr":
    let devices = DiscProbe.devices()
    guard !devices.isEmpty else {
        print("未检测到刻录设备")
        exit(1)
    }
    for d in devices {
        print("设备: \(d.displayName)  节点: /dev/\(d.bsdName ?? "?")")
        do {
            let address = try DiscImage.address(forDisplayName: d.displayName, bsdName: d.bsdName)
            print("  scg 地址: dev=\(address)")
            if let cdrecord = RouteB.tool("cdrecord") {
                let r = try DiscImage.runCaptured(cdrecord, ["dev=\(address)", "-inq"])
                print("  cdrecord -inq 退出码 \(r.status):")
                for line in r.output.split(separator: "\n").prefix(8) {
                    print("    \(line)")
                }
            } else {
                print("  （未找到 cdrecord，跳过 INQUIRY）")
            }
        } catch {
            print("  派生失败：\(UserText.text(for: error))")
        }
    }

case "burn":
    let rest = Array(args.dropFirst())
    var paths = [String]()
    var i = 0
    while i < rest.count {
        let a = rest[i]
        switch a {
        case "--bsd": i += 2; continue
        case "--no-verify": i += 1; continue
        default:
            if a.hasPrefix("--") { i += 1; continue }
            paths.append(a); i += 1
        }
    }
    let bsd = flagValue("--bsd", in: rest)
    let verify = !rest.contains("--no-verify")

    guard !paths.isEmpty else {
        print("错误：请提供至少一个要写入的文件或文件夹路径")
        exit(2)
    }
    var urls = [URL]()
    for p in paths {
        guard FileManager.default.fileExists(atPath: p) else {
            print("错误：路径不存在 \(p)")
            exit(1)
        }
        urls.append(URL(fileURLWithPath: p))
    }
    guard let device = DiscProbe.device(bsdName: bsd) else {
        print("错误：未找到设备 \(bsd ?? "(第一个设备)")")
        exit(1)
    }
    let before = DiscProbe.deviceInfo(device)
    print("写入前: \(before.status)")

    let mode: String
    switch before.status.kind {
    case .blank: mode = "实验②（空白盘首写）"
    case .appendable: mode = "实验③（追刻第 \(before.status.sessionCount + 1) session）"
    case .sealed:
        print("错误：盘已关闭，不能写入")
        exit(1)
    default:
        print("错误：当前盘状态不可写（\(before.status.kind)）")
        exit(1)
    }
    print("模式: \(mode)，\(urls.count) 个路径，校验=\(verify ? "开" : "关")")

    do {
        let op = try Burner.start(
            device: device,
            files: urls,
            options: BurnOptions(verify: verify)
        )
        while !op.isFinished {
            Thread.sleep(forTimeInterval: 0.5)
            op.poll()
            let stateText: String
            switch op.progress.state {
            case .idle: stateText = "等待"
            case .preparing: stateText = "准备中"
            case .burning: stateText = "刻录中"
            case .verifying: stateText = "校验中"
            case .done: stateText = "完成"
            case .failed: stateText = "失败"
            }
            print("\r  \(stateText) \(String(format: "%.1f", op.progress.percent))% ", terminator: "")
            fflush(stdout)
        }
        print()
        if case .failed(let err) = op.progress.state {
            print("刻录失败: \(err)")
            print("--- burn 原始状态 ---")
            dumpCDBOW(op.rawStatus())
            print("日志: \(op.logFileURL?.path ?? "(日志未启用)")")
            exit(1)
        }
        print("刻录完成。")
        print("日志: \(op.logFileURL?.path ?? "(日志未启用)")")
        let after = DiscProbe.deviceInfo(device)
        print("写入后: \(after.status)")
        print("下一步验证：")
        print("  1. Mac 上挂载并浏览卷内容")
        print("  2. 若为追刻：把盘插到 Windows 验证可读（v1 验收项）")
    } catch {
        print("错误：\(UserText.text(for: error))")
        if let url = BurnLog.latestURL() { print("日志: \(url.path)") }
        exit(1)
    }

default:
    usage()
    exit(2)
}
