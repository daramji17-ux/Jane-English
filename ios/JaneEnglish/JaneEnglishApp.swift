import SwiftUI
import AVFoundation
import UIKit

struct Sentence: Codable, Identifiable {
    let idx: Int
    let text: String
    let ko: String
    var id: Int { idx }
}
struct Story: Codable, Identifiable {
    let id: String
    let title: String
    let koreanTitle: String
    let artIndex: Int
    let sentences: [Sentence]
}
struct StoryLibrary {
    static func load() throws -> [Story] {
        guard let url = Bundle.main.url(forResource: "Stories", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try JSONDecoder().decode([Story].self, from: Data(contentsOf: url))
    }
}
enum StudyMode: String, CaseIterable, Identifiable {
    case all = "전체", beginner = "초급", intermediate = "중급", advanced = "고급"
    var id: String { rawValue }
    func english(_ text: String) -> String? {
        switch self {
        case .all: return text
        case .beginner:
            let words = text.split(whereSeparator: { $0.isWhitespace })
            return words.count > 2 ? words.prefix(2).joined(separator: " ") + " …" : text
        case .intermediate, .advanced: return nil
        }
    }
    var showsKorean: Bool { self != .advanced }
    var subtitle: String {
        switch self {
        case .all: return "영어와 한글"
        case .beginner: return "첫 두 단어와 한글"
        case .intermediate: return "한글만 보기"
        case .advanced: return "듣기만"
        }
    }
}

@MainActor
final class SpeechPlayer: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published private(set) var activeID: Int?
    @Published private(set) var isPlaying = false
    private let synthesizer = AVSpeechSynthesizer()
    private var rowIDs: [ObjectIdentifier: Int] = [:]
    private var lastUtterance: ObjectIdentifier?
    override init() {
        super.init()
        synthesizer.delegate = self
    }
    static var englishVoices: [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix("en") }
            .sorted { lhs, rhs in
                if lhs.name == "Samantha" && rhs.name != "Samantha" { return true }
                if rhs.name == "Samantha" && lhs.name != "Samantha" { return false }
                if lhs.name != rhs.name { return lhs.name < rhs.name }
                return lhs.identifier < rhs.identifier
            }
    }
    static func voice(for identifier: String) -> AVSpeechSynthesisVoice? {
        if identifier != "samantha", let chosen = AVSpeechSynthesisVoice(identifier: identifier) {
            return chosen
        }
        return englishVoices.first(where: { $0.name == "Samantha" && $0.language == "en-US" })
            ?? AVSpeechSynthesisVoice(language: "en-US")
    }
    func play(_ sentences: [Sentence], repeats: Int, speed: Double, interval: Double, voiceID: String) {
        stop()
        guard !sentences.isEmpty else { return }
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
            try AVAudioSession.sharedInstance().setActive(true)
        } catch { /* Speech can still run with the current audio session. */ }
        let voice = Self.voice(for: voiceID)
        var utterances: [AVSpeechUtterance] = []
        for sentence in sentences {
            for _ in 0..<max(1, min(repeats, 10)) {
                let utterance = AVSpeechUtterance(string: sentence.text)
                utterance.voice = voice
                utterance.rate = min(AVSpeechUtteranceMaximumSpeechRate, max(AVSpeechUtteranceMinimumSpeechRate, AVSpeechUtteranceDefaultSpeechRate * Float(speed)))
                utterance.postUtteranceDelay = max(0, min(interval, 6))
                rowIDs[ObjectIdentifier(utterance)] = sentence.id
                utterances.append(utterance)
            }
        }
        guard let final = utterances.last else { return }
        lastUtterance = ObjectIdentifier(final)
        activeID = sentences.first?.id
        isPlaying = true
        for utterance in utterances { synthesizer.speak(utterance) }
    }
    func stop() {
        rowIDs.removeAll()
        lastUtterance = nil
        activeID = nil
        isPlaying = false
        synthesizer.stopSpeaking(at: .immediate)
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        let key = ObjectIdentifier(utterance)
        Task { @MainActor in
            guard let row = self.rowIDs[key] else { return }
            self.activeID = row
        }
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let key = ObjectIdentifier(utterance)
        Task { @MainActor in
            guard self.rowIDs.removeValue(forKey: key) != nil else { return }
            if self.lastUtterance == key {
                self.lastUtterance = nil
                self.isPlaying = false
                self.activeID = nil
                try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
            }
        }
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let key = ObjectIdentifier(utterance)
        Task { @MainActor in
            guard self.rowIDs[key] != nil else { return }
            self.stop()
        }
    }
}

enum Art {
    static let covers = tiles(named: "StoryCovers")
    static let illustrations = tiles(named: "StoryIllustrations")
    private static func tiles(named name: String) -> [UIImage?] {
        guard let url = Bundle.main.url(forResource: name, withExtension: "png"),
              let image = UIImage(contentsOfFile: url.path)?.cgImage else { return Array(repeating: nil, count: 12) }
        return (0..<12).map { index in
            let column = index % 4, row = index / 4
            let x0 = image.width * column / 4, x1 = image.width * (column + 1) / 4
            let y0 = image.height * row / 3, y1 = image.height * (row + 1) / 3
            guard let piece = image.cropping(to: CGRect(x: CGFloat(x0), y: CGFloat(y0), width: CGFloat(x1 - x0), height: CGFloat(y1 - y0))) else { return nil }
            return UIImage(cgImage: piece)
        }
    }
    static let symbols = ["hare.fill", "pawprint.fill", "leaf.fill", "sun.max.fill", "drop.fill", "moon.stars.fill", "tree.fill", "bird.fill", "leaf.fill", "dog.fill", "fork.knife", "pawprint.fill"]
}
struct StoryArt: View {
    let index: Int
    var interior = false
    var body: some View {
        GeometryReader { proxy in
            let tiles = interior ? Art.illustrations : Art.covers
            if tiles.indices.contains(index), let tile = tiles[index] {
                Image(uiImage: tile).resizable().scaledToFill()
                    .frame(width: proxy.size.width, height: proxy.size.height).clipped()
            } else {
                ZStack {
                    LinearGradient(colors: [.teal.opacity(0.7), .indigo.opacity(0.8)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: Art.symbols.indices.contains(index) ? Art.symbols[index] : "book.fill")
                        .font(.system(size: 54)).foregroundStyle(.white)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

@main
struct JaneEnglishApp: App {
    @AppStorage("appearance") private var appearance = "dark"
    var body: some Scene {
        WindowGroup {
            LibraryView()
                .preferredColorScheme(appearance == "system" ? nil : (appearance == "light" ? .light : .dark))
        }
    }
}

struct LibraryView: View {
    @State private var stories: [Story] = []
    @State private var loadError = false
    @State private var path: [String] = []
    @State private var showSettings = false
    private let columns = [GridItem(.adaptive(minimum: 160, maximum: 300), spacing: 16)]
    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Jane's English World").font(.system(.largeTitle, design: .rounded, weight: .bold))
                        Text("오늘은 어떤 이야기를 읽어 볼까?").font(.subheadline).foregroundStyle(.secondary)
                    }
                    if loadError {
                        ContentUnavailableView("동화를 불러올 수 없어요", systemImage: "book.closed")
                    } else {
                        LazyVGrid(columns: columns, spacing: 20) {
                            ForEach(stories) { story in
                                NavigationLink(value: story.id) { CoverCard(story: story) }
                                    .buttonStyle(.plain)
                            }
                        }
                    }
                }.padding(20)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) {
                Button { showSettings = true } label: { Image(systemName: "gearshape").font(.title3) }
                    .accessibilityLabel("설정")
            } }
            .sheet(isPresented: $showSettings) { NavigationStack { SettingsView() } }
            .navigationDestination(for: String.self) { id in
                if let story = stories.first(where: { $0.id == id }) { ReaderView(story: story) }
            }
            .task {
                do {
                    stories = try StoryLibrary.load()
                    #if DEBUG
                    if ProcessInfo.processInfo.arguments.contains("--preview-reader"),
                       stories.contains(where: { $0.id == "aesop_03" }) {
                        path = ["aesop_03"]
                    }
                    if ProcessInfo.processInfo.arguments.contains("--preview-settings") {
                        showSettings = true
                    }
                    #endif
                } catch { loadError = true }
            }
        }
    }
}
struct CoverCard: View {
    let story: Story
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            StoryArt(index: story.artIndex).aspectRatio(1.18, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 17))
            Text(story.title).font(.headline).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Text(story.koreanTitle).font(.caption).foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }
}
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("appearance") private var appearance = "dark"
    @AppStorage("fontSize") private var fontSize = 20.0
    @AppStorage("speechVoice") private var voiceID = "samantha"
    @AppStorage("speechSpeed") private var speed = 0.95
    @AppStorage("speechRepeat") private var repeatCount = 1
    @AppStorage("speechInterval") private var interval = 0.6
    @StateObject private var player = SpeechPlayer()
    var body: some View {
        Form {
            Section("화면") {
                Picker("테마", selection: $appearance) {
                    Text("다크 모드").tag("dark")
                    Text("라이트 모드").tag("light")
                    Text("시스템 설정").tag("system")
                }
                VStack(alignment: .leading, spacing: 10) {
                    HStack { Text("글자 크기"); Spacer(); Text("\(Int(fontSize)) pt").foregroundStyle(.secondary) }
                    Slider(value: $fontSize, in: 14...36, step: 1)
                    Text("Once upon a time…").font(.system(size: fontSize))
                    Text("옛날 옛적에…").font(.system(size: max(13, fontSize * 0.8))).foregroundStyle(.secondary)
                }
            }
            Section("음성") {
                Picker("목소리", selection: $voiceID) {
                    Text("Samantha (기본)").tag("samantha")
                    ForEach(SpeechPlayer.englishVoices.filter { $0.name != "Samantha" }, id: \.identifier) { voice in
                        Text("\(voice.name) · \(voice.language)").tag(voice.identifier)
                    }
                }
                Button("음성 미리 듣기") {
                    player.play([Sentence(idx: 1, text: "Hello, Jane! Let's read a story together.", ko: "")], repeats: 1, speed: speed, interval: 0, voiceID: voiceID)
                }
                HStack {
                    Text("속도"); Spacer(); Text(speed, format: .number.precision(.fractionLength(2))).foregroundStyle(.secondary)
                }
                Slider(value: $speed, in: 0.6...1.3, step: 0.05)
                Stepper("반복 \(repeatCount)회", value: $repeatCount, in: 1...10)
                HStack {
                    Text("문장 사이 간격"); Spacer(); Text("\(interval, specifier: "%.1f")초").foregroundStyle(.secondary)
                }
                Slider(value: $interval, in: 0...6, step: 0.1)
            }
            Section("개인정보 보호") {
                Text("Jane English는 계정, 광고, 추적 및 분석 기능을 사용하지 않습니다. 동화는 앱에 포함되어 있으며 음성은 Apple의 기기 내 음성 합성 기능을 이용합니다. 글자 크기와 음성 등의 설정은 기기에만 저장됩니다. 앱을 삭제하면 저장된 설정도 삭제됩니다.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text("Jane English · Martin Studio")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("설정")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("완료") { dismiss() } } }
        .onDisappear { player.stop() }
    }
}
struct ReaderView: View {
    let story: Story
    @State private var mode: StudyMode = .all
    @State private var settings = false
    @StateObject private var player = SpeechPlayer()
    @AppStorage("fontSize") private var fontSize = 20.0
    @AppStorage("speechVoice") private var voiceID = "samantha"
    @AppStorage("speechSpeed") private var speed = 0.95
    @AppStorage("speechRepeat") private var repeatCount = 1
    @AppStorage("speechInterval") private var interval = 0.6
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    StoryArt(index: story.artIndex, interior: true)
                        .aspectRatio(1.15, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 22))
                    VStack(alignment: .leading, spacing: 5) {
                        Text(story.title).font(.system(.title, design: .rounded, weight: .bold))
                        Text(story.koreanTitle).font(.subheadline).foregroundStyle(.secondary)
                    }
                    Picker("학습 모드", selection: $mode) {
                        ForEach(StudyMode.allCases) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented)
                    Text(mode.subtitle).font(.caption).foregroundStyle(.secondary)
                    ForEach(story.sentences) { sentence in
                        sentenceRow(sentence).id(sentence.id)
                    }
                }.padding(18)
            }
            .onChange(of: player.activeID) { _, id in
                if let id { withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(id, anchor: .center) } }
            }
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(story.koreanTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    Button("작게", systemImage: "textformat.size.smaller") { fontSize = max(14, fontSize - 2) }
                    Button("크게", systemImage: "textformat.size.larger") { fontSize = min(36, fontSize + 2) }
                    Button("기본 크기", systemImage: "arrow.counterclockwise") { fontSize = 20 }
                } label: { Image(systemName: "textformat.size") }
                .accessibilityLabel("글자 크기")
                Button { player.stop(); settings = true } label: { Image(systemName: "gearshape") }
                    .accessibilityLabel("설정")
            }
        }
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 12) {
                Button { play(story.sentences, repeatCount) } label: {
                    Label("전체 듣기", systemImage: "play.fill").frame(maxWidth: .infinity)
                }.buttonStyle(.borderedProminent).controlSize(.large).tint(.teal)
                Button { player.stop() } label: {
                    Label("정지", systemImage: "stop.fill")
                }.buttonStyle(.bordered).controlSize(.large).disabled(!player.isPlaying)
            }
            .padding(12)
            .background(.regularMaterial)
        }
        .sheet(isPresented: $settings) { NavigationStack { SettingsView() } }
        .onDisappear { player.stop() }
    }
    private func sentenceRow(_ sentence: Sentence) -> some View {
        let active = player.activeID == sentence.id
        return VStack(alignment: .leading, spacing: 12) {
            if let english = mode.english(sentence.text) {
                Text(english).font(.system(size: fontSize, weight: .medium)).fixedSize(horizontal: false, vertical: true)
            }
            if mode.showsKorean {
                Text(sentence.ko).font(.system(size: max(13, fontSize * 0.8))).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if mode == .advanced {
                Text("문장 \(sentence.idx)").font(.subheadline).foregroundStyle(.secondary)
            }
            HStack(spacing: 12) {
                Spacer()
                Button { play([sentence], 1) } label: { Label("듣기", systemImage: "play.circle.fill") }
                Button { play([sentence], 2) } label: { Label("2회 반복", systemImage: "repeat") }
            }.buttonStyle(.bordered).tint(.teal)
            .font(.subheadline)
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 15).fill(Color(uiColor: .secondarySystemGroupedBackground)))
        .overlay(RoundedRectangle(cornerRadius: 15).stroke(active ? Color.teal : .clear, lineWidth: 2))
    }
    private func play(_ sentences: [Sentence], _ repeats: Int) {
        player.play(sentences, repeats: repeats, speed: speed, interval: interval, voiceID: voiceID)
    }
}
