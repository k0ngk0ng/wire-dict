import SwiftUI
import UniformTypeIdentifiers

extension Desk {
    func startSync() {
        guard syncClock == nil else { return }
        syncClock = Task { [weak self] in
            while !Task.isCancelled {
                await self?.syncNow(force: false)
                do { try await Task.sleep(nanoseconds: 60_000_000_000) } catch { return }
            }
        }
    }

    func syncNow(force: Bool = false) async {
        async let metadata: Void = cloud.exchange()
        async let dictionaries: Void = sources.refresh(force: force)
        _ = await (metadata, dictionaries)
    }

    #if os(macOS)
        func enableDrive() async {
            do {
                let folder = try await Task.detached {
                    let fm = FileManager.default
                    let root = fm.homeDirectoryForCurrentUser.appendingPathComponent(
                        "Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
                    guard fm.fileExists(atPath: root.path) else { throw Failure("请先在系统设置中开启 iCloud 云盘。") }
                    let url = root.appendingPathComponent("WireDict", isDirectory: true)
                    if !fm.fileExists(atPath: url.path) {
                        try fm.createDirectory(at: url, withIntermediateDirectories: false)
                    }
                    return url
                }.value
                try cloud.connect(folder)
                await cloud.exchange()
            } catch { cloud.error = error.localizedDescription }
        }
    #endif
}

struct SyncSettings: View {
    let desk: Desk
    @ObservedObject var cloud: CloudSync
    @ObservedObject var sources: SourceWatch
    @State private var choose = false
    @State private var chooseSource = false
    @State private var confirm = false

    init(_ desk: Desk) {
        self.desk = desk
        cloud = desk.cloud
        sources = desk.sources
    }

    var body: some View {
        Section {
            if cloud.enabled {
                LabeledContent("iCloud 云盘", value: "WireDict")
                HStack {
                    Button("立即同步") { Task { await desk.syncNow(force: true) } }.disabled(cloud.busy)
                    Spacer()
                    if cloud.busy {
                        ProgressView().controlSize(.small)
                    } else if let date = cloud.lastSync {
                        Text(date, style: .relative).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Button("停止同步", role: .destructive) { cloud.disconnect() }
            } else {
                Button {
                    confirm = true
                } label: {
                    Label("连接 iCloud 云盘", systemImage: "icloud")
                }
            }
            if let issue = cloud.error {
                Text(issue).font(.caption).foregroundStyle(.orange)
                Button("重新选择 WireDict 文件夹") { choose = true }
            }
        } header: {
            Text("跨设备同步")
        } footer: {
            Text("收藏、查词历史、分组、顺序和启停状态保存在 iCloud 云盘的 WireDict 文件夹。停止同步不会删除已有记录。")
        }
        .confirmationDialog("将已有和新增的查词历史、收藏与词典设置同步到 iCloud 云盘？", isPresented: $confirm, titleVisibility: .visible) {
            #if os(macOS)
                Button("启用同步") { Task { await desk.enableDrive() } }
            #endif
            Button("选择 iCloud 云盘中的 WireDict 文件夹") { choose = true }
            Button("取消", role: .cancel) {}
        }
        .fileImporter(isPresented: $choose, allowedContentTypes: [.folder]) { result in
            do {
                let url = try result.get()
                try cloud.connect(url)
                Task { await cloud.exchange() }
            } catch { cloud.error = error.localizedDescription }
        }
        Section {
            if sources.count > 0 {
                Toggle(
                    "自动检查词典更新",
                    isOn: Binding(
                        get: { sources.enabled },
                        set: { on in
                            sources.setEnabled(on)
                            if on { Task { await sources.refresh() } }
                        }))
                if sources.enabled {
                    if sources.busy {
                        HStack {
                            ProgressView().controlSize(.small)
                            Text(sources.progress).lineLimit(1)
                        }
                    } else {
                        Button("立即检查原件") { Task { await sources.refresh() } }
                    }
                }
            }
            #if os(macOS)
                if sources.count == 0 && !desk.books.isEmpty {
                    Button("使用已导入词典的原目录") {
                        do {
                            try sources.useImportedFolders()
                            Task { await sources.refresh() }
                        } catch { sources.error = error.localizedDescription }
                    }
                }
            #endif
            Button {
                chooseSource = true
            } label: {
                Label("关联 OneDrive 词典文件夹", systemImage: "folder.badge.plus")
            }.disabled(desk.books.isEmpty || desk.importing || sources.busy)
            if let issue = sources.error { Text(issue).font(.caption).foregroundStyle(.orange).lineLimit(5) }
            if let checked = sources.lastCheck {
                Text("上次检查 \(checked.formatted(date:.abbreviated,time:.shortened))").font(.caption).foregroundStyle(
                    .secondary)
            }
        } header: {
            Text("词典原件")
        } footer: {
            Text("按同名 MDX 匹配本机已有词典。原件只读，检测到变化后更新本地副本。词典和索引不写入同步目录。")
        }
        .fileImporter(isPresented: $chooseSource, allowedContentTypes: [.folder]) { result in
            do {
                try sources.link([try result.get()])
                Task { await sources.refresh() }
            } catch { sources.error = error.localizedDescription }
        }
    }
}
