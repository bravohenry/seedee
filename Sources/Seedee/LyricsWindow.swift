import LyricsCore
import SwiftUI
import UniformTypeIdentifiers

/// 滚动的全文歌词。点一句就跳到那里，把歌词文件拖进来就换成它。
struct LyricsWindowView: View {
    let controller: LyricsController
    @Bindable var settings: SettingsStore
    let perform: (ShortcutAction) -> Void
    /// 用户自己滚动后先不跟着唱，过几秒再回来。
    @State private var isFollowing = true
    @State private var resume: Task<Void, Never>?
    @State private var isDropTarget = false
    @State private var isImportFailed = false

    var body: some View {
        Group {
            if let lyrics = controller.lyrics {
                list(lyrics)
            } else {
                ContentUnavailableView {
                    Label(controller.track?.title ?? String(localized: "没有正在播放的歌曲"), systemImage: "quote.bubble")
                } description: {
                    Text(controller.statusText ?? String(localized: "播放音乐后，歌词会出现在这里"))
                }
            }
        }
        .frame(minWidth: 280, minHeight: 240)
        .overlay { if isDropTarget { RoundedRectangle(cornerRadius: 8).strokeBorder(.tint, lineWidth: 2).padding(4) } }
        .dropDestination(for: URL.self) { urls, _ in
            let isImported = urls.first.flatMap { try? String(contentsOf: $0, encoding: .utf8) }.map(controller.importLyrics) ?? false
            isImportFailed = !isImported
            return isImported
        } isTargeted: { isDropTarget = $0 }
        .alert("读不出这个文件里的歌词", isPresented: $isImportFailed) {} message: {
            Text("支持 LRC、LRCX 和 TTML，而且要有歌曲正在播放。")
        }
        .navigationTitle(controller.track?.title ?? String(localized: "歌词"))
        .navigationSubtitle(controller.track?.artist ?? "")
        .toolbar {
            ToolbarItemGroup {
                Button("歌词不对，换一份", systemImage: "arrow.triangle.2.circlepath") { perform(.tryAnother) }
                    .disabled(controller.found == nil)
                Button("搜索歌词", systemImage: "magnifyingglass") { perform(.search) }
                    .disabled(controller.track == nil)
            }
            ToolbarItem {
                Toggle("窗口置顶", systemImage: "pin", isOn: $settings.value.isLyricsWindowPinned)
            }
        }
    }

    private func list(_ lyrics: Lyrics) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 14) {
                    ForEach(lyrics.lines.indices, id: \.self) { index in
                        line(lyrics.lines[index], isCurrent: index == controller.currentLine)
                            .id(index)
                            .onTapGesture {
                                controller.seek(toLine: index)
                                isFollowing = true
                            }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 120)
            }
            .onScrollPhaseChange { _, phase in
                guard phase == .interacting else { return }
                isFollowing = false
                resume?.cancel()
                resume = Task {
                    try? await Task.sleep(for: .seconds(4))
                    if !Task.isCancelled { isFollowing = true }
                }
            }
            .onChange(of: controller.currentLine) { follow(proxy) }
            .onChange(of: isFollowing) { follow(proxy) }
            .onChange(of: lyrics) { proxy.scrollTo(controller.currentLine ?? 0, anchor: .center) }
            .onAppear { proxy.scrollTo(controller.currentLine ?? 0, anchor: .center) }
        }
    }

    private func follow(_ proxy: ScrollViewProxy) {
        guard isFollowing, let line = controller.currentLine else { return }
        withAnimation(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .smooth(duration: 0.3)) {
            proxy.scrollTo(line, anchor: .center)
        }
    }

    private func line(_ line: LyricLine, isCurrent: Bool) -> some View {
        VStack(spacing: 3) {
            Text(line.text).font(.custom(settings.value.overlay.fontName, size: 16))
            if settings.value.overlay.prefersTranslation, let translation = line.translation {
                Text(translation).font(.callout)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .opacity(isCurrent ? 1 : 0.65)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
    }
}

/// 导出用的 LRCX 文件。
struct LyricsDocument: Transferable {
    var name: String
    var text: String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .plainText) { document in
            let file = URL.temporaryDirectory.appending(path: document.name.replacing("/", with: ":") + ".lrcx")
            try document.text.write(to: file, atomically: true, encoding: .utf8)
            return SentTransferredFile(file)
        }
    }
}
