import LyricsCore
import LyricsSources
import SwiftUI

/// 手动找歌词。打开时已经填好正在播放的歌并开始搜索，多数时候只要点一下。
struct SearchWindowView: View {
    let controller: LyricsController
    /// “歌名 - 歌手”，与歌词文件的命名一致。
    @State private var text = ""
    @State private var results: [FoundLyrics] = []
    @State private var selection: String?
    @State private var phase = Phase.idle
    @State private var search: Task<Void, Never>?

    private enum Phase { case idle, searching, finished, failed }

    var body: some View {
        NavigationSplitView {
            list
                .searchable(text: $text, placement: .sidebar, prompt: "歌名 - 歌手")
                .onSubmit(of: .search) { start(Self.track(from: text)) }
                // 要写在最外层，写在 searchable 里面不起作用。
                .navigationSplitViewColumnWidth(min: 240, ideal: 280, max: 400)
        } detail: {
            preview
                .navigationTitle(selected?.title ?? String(localized: "搜索歌词"))
                .navigationSubtitle(controller.track.map { String(localized: "用于：\($0.title) · \($0.artist)") } ?? String(localized: "没有正在播放的歌曲"))
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("使用这份歌词", action: useSelection)
                            .disabled(selected == nil || controller.track == nil)
                    }
                }
        }
        .frame(minWidth: 620, minHeight: 380)
        .onAppear(perform: fill)
        .onChange(of: controller.track) { fill() }
        .onDisappear { search?.cancel() }
    }

    private var selected: FoundLyrics? { results.first { $0.id == selection } }

    private var list: some View {
        List(selection: $selection) {
            ForEach(results, id: \.id) { result in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(result.title).lineLimit(1)
                        Spacer()
                        if result.id == controller.found?.id { Image(systemName: "checkmark").accessibilityLabel("正在使用") }
                    }
                    // 侧栏窄，来源另起一行才不会被截断。
                    Text(detail(of: result)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                .draggable(LyricsDocument(
                    name: "\(result.title) - \(result.artist)", text: result.lyrics.lrcx(title: result.title, artist: result.artist)))
            }
            if phase == .searching {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity).selectionDisabled()
            }
        }
        .contextMenu(forSelectionType: String.self) { _ in } primaryAction: { _ in useSelection() }
        .overlay {
            if results.isEmpty, phase == .finished || phase == .failed {
                ContentUnavailableView(
                    phase == .failed ? "连接歌词服务失败" : "没有找到", systemImage: "magnifyingglass",
                    description: Text(phase == .failed ? "检查网络后再搜一次。" : "试试只填歌名，或换一种写法。"))
            }
        }
    }

    @ViewBuilder private var preview: some View {
        if let selected {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(selected.lyrics.lines.indices, id: \.self) { index in
                        let line = selected.lyrics.lines[index]
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(Self.time(line.start)).font(.caption.monospacedDigit()).foregroundStyle(.tertiary)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(line.text)
                                if let translation = line.translation { Text(translation).foregroundStyle(.secondary) }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
            }
        } else if phase == .searching || !results.isEmpty {
            ContentUnavailableView("选一份歌词预览", systemImage: "quote.bubble")
        }
    }

    private func detail(of result: FoundLyrics) -> String {
        [result.artist, result.duration.map(Self.time), result.lyrics.isWordSynced ? String(localized: "逐字") : String(localized: "逐行"),
         result.lyrics.lines.contains { $0.translation != nil } ? String(localized: "带译文") : nil, result.sourceName]
            .compactMap(\.self).joined(separator: " · ")
    }

    private static func time(_ seconds: TimeInterval) -> String {
        String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60)
    }

    private func fill() {
        guard let track = controller.track else { return }
        let filled = track.artist.isEmpty ? track.title : "\(track.title) - \(track.artist)"
        guard filled != text else { return }
        text = filled
        start(track)
    }

    /// 歌名里也可能有“ - ”，所以从最后一个分开。
    private static func track(from text: String) -> Track {
        guard let dash = text.range(of: " - ", options: .backwards) else { return Track(title: text, artist: "") }
        return Track(title: String(text[..<dash.lowerBound]), artist: String(text[dash.upperBound...]))
    }

    private func start(_ track: Track) {
        guard !track.title.isEmpty else { return }
        search?.cancel()
        results = []
        selection = nil
        phase = .searching
        let query = TrackQuery(track: track, duration: controller.query?.duration)
        search = Task {
            do {
                for try await found in controller.library.search(query) {
                    // 更好的可能晚到。用户自己没有选过，就一直选着最好的。
                    if selection == nil || selection == results.first?.id { selection = found.first?.id }
                    results = found
                }
                if !Task.isCancelled { phase = .finished }
            } catch {
                if !Task.isCancelled { phase = .failed }
            }
        }
    }

    private func useSelection() {
        if let selected { controller.choose(selected) }
    }
}
