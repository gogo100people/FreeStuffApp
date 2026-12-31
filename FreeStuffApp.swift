//  FreeStuffApp.swift
//  Free games across stores, for iPadOS 17+. Single file, no dependencies.
//  Data: https://www.gamerpower.com (their terms require the visible link back,
//  so keep the footer in the sidebar).

import Foundation

// MARK: - Model

enum Kind: String, CaseIterable, Identifiable {
    case game = "Games"
    case loot = "Loot & DLC"
    case beta = "Betas"
    var id: String { rawValue }
}

struct Giveaway: Decodable, Identifiable, Hashable {
    let id: Int
    let title: String
    let worth: String?
    let thumbnail: String?
    let image: String?
    let description: String?
    let instructions: String?
    let openGiveawayUrl: String?
    let gamerpowerUrl: String?
    let publishedDate: String?
    let endDate: String?
    let type: String?
    let platforms: String?
    let users: Int?
    let status: String?

    /// "Foo (Epic Games) Giveaway" -> "Foo"
    var name: String {
        let short = title
            .replacingOccurrences(of: #"\s*\([^)]*\)[^()]*Giveaway\s*$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s*Giveaway\s*$"#, with: "", options: .regularExpression)
        return short.isEmpty ? title : short
    }

    var kind: Kind {
        let t = (type ?? "").lowercased()
        if t == "game" { return .game }
        if t.contains("beta") || t.contains("access") { return .beta }
        return .loot
    }

    var platformList: [String] {
        (platforms ?? "")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// Platforms without the redundant "PC" when a real store is listed.
    var storeLabel: String {
        let stores = platformList.filter { $0 != "PC" }
        return (stores.isEmpty ? platformList : stores).joined(separator: ", ")
    }

    /// Original price, or nil when the API says "N/A".
    var price: String? {
        guard let worth, worth.contains(where: \.isNumber) else { return nil }
        return worth
    }

    var priceValue: Double {
        Double((worth ?? "").filter { $0.isNumber || $0 == "." }) ?? 0
    }

    var published: Date { Self.parse(publishedDate) ?? .distantPast }
    var ends: Date? { Self.parse(endDate) }

    var claimURL: URL? { (openGiveawayUrl ?? gamerpowerUrl).flatMap { URL(string: $0) } }
    var imageURL: URL? { (image ?? thumbnail).flatMap { URL(string: $0) } }

    func isLive(at now: Date = Date()) -> Bool {
        if let status, status.lowercased() != "active" { return false }
        if let ends { return ends > now }
        return true
    }

    func endsText(now: Date = Date()) -> String {
        guard let ends else { return "No end date" }
        let hours = Int(ends.timeIntervalSince(now) / 3600)
        if hours < 1 { return "Ends within the hour" }
        if hours < 48 { return "Ends in \(hours)h" }
        return "Ends in \(hours / 24) days"
    }

    func endsSoon(now: Date = Date()) -> Bool {
        guard let ends else { return false }
        return ends.timeIntervalSince(now) < 48 * 3600
    }

    // The API doesn't state its time zone; UTC is assumed.
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    private static func parse(_ s: String?) -> Date? {
        s.flatMap { formatter.date(from: $0) }
    }
}

enum Shop: String, CaseIterable, Identifiable, Hashable {
    case all = "Everything"
    case steam = "Steam"
    case epic = "Epic Games"
    case gog = "GOG"
    case itch = "itch.io"
    case drmFree = "DRM-free"
    case playstation = "PlayStation"
    case xbox = "Xbox"
    case nintendo = "Nintendo Switch"
    case ios = "iOS"
    case android = "Android"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .all: return "gift.fill"
        case .steam, .epic, .gog: return "desktopcomputer"
        case .itch: return "paintbrush.fill"
        case .drmFree: return "lock.open.fill"
        case .playstation, .xbox, .nintendo: return "gamecontroller.fill"
        case .ios: return "ipad"
        case .android: return "candybarphone"
        }
    }

    private var keyword: String {
        switch self {
        case .all: return ""
        case .epic: return "epic"
        case .nintendo: return "switch"
        default: return rawValue.lowercased()
        }
    }

    func matches(_ g: Giveaway) -> Bool {
        self == .all || g.platformList.contains { $0.lowercased().contains(keyword) }
    }
}

enum SortMode: String, CaseIterable, Identifiable {
    case newest = "Newest"
    case ending = "Ending soon"
    case value = "Highest value"
    case popular = "Most popular"
    var id: String { rawValue }

    func sort(_ list: [Giveaway]) -> [Giveaway] {
        switch self {
        case .newest: return list.sorted { $0.published > $1.published }
        case .ending: return list.sorted { ($0.ends ?? .distantFuture) < ($1.ends ?? .distantFuture) }
        case .value: return list.sorted { $0.priceValue > $1.priceValue }
        case .popular: return list.sorted { ($0.users ?? 0) > ($1.users ?? 0) }
        }
    }
}

/// Decodes the feed, skipping any single malformed entry instead of failing.
/// With no giveaways the API returns a status object rather than an array.
func decodeFeed(_ data: Data) throws -> [Giveaway] {
    struct Lossy: Decodable {
        let value: Giveaway?
        init(from decoder: Decoder) throws { value = try? Giveaway(from: decoder) }
    }
    struct StatusMessage: Decodable { let status: Int }

    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    if (try? decoder.decode(StatusMessage.self, from: data)) != nil { return [] }
    return try decoder.decode([Lossy].self, from: data).compactMap(\.value)
}

// MARK: - UI

#if canImport(SwiftUI)
import SwiftUI
import Observation

private let accent = Color(red: 0.80, green: 0.31, blue: 0.82)

@MainActor
@Observable
final class FeedModel {
    var items: [Giveaway] = []
    var isLoading = false
    var errorText: String?
    var claimed: Set<Int>
    var newIDs: Set<Int> = []

    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private var seen: Set<Int>
    @ObservationIgnored private let cacheFile = URL.cachesDirectory.appending(path: "feed.json")

    init() {
        claimed = Set(UserDefaults.standard.array(forKey: "claimed") as? [Int] ?? [])
        seen = Set(UserDefaults.standard.array(forKey: "seen") as? [Int] ?? [])
        if let data = try? Data(contentsOf: cacheFile), let cached = try? decodeFeed(data) {
            items = cached.filter { $0.isLive() }
        }
    }

    func refresh() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }

        do {
            var request = URLRequest(url: URL(string: "https://www.gamerpower.com/api/giveaways")!)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.timeoutInterval = 20
            let (data, response) = try await URLSession.shared.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(code) else {
                errorText = "GamerPower returned HTTP \(code)."
                return
            }
            let fresh = try decodeFeed(data).filter { $0.isLive() }
            let ids = Set(fresh.map(\.id))
            // Nothing is "new" on the very first launch.
            if !seen.isEmpty { newIDs.formUnion(ids.subtracting(seen)) }
            seen.formUnion(ids)
            defaults.set(Array(seen), forKey: "seen")
            items = fresh
            errorText = nil
            try? data.write(to: cacheFile)
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            errorText = error.localizedDescription
        }
    }

    func toggleClaimed(_ g: Giveaway) {
        if claimed.contains(g.id) { claimed.remove(g.id) } else { claimed.insert(g.id) }
        defaults.set(Array(claimed), forKey: "claimed")
    }
}

@main
struct FreeStuffApp: App {
    @State private var model = FeedModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .tint(accent)
        }
    }
}

struct RootView: View {
    @Environment(FeedModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var shop: Shop? = .all
    @AppStorage("kind") private var kind: Kind = .game
    @AppStorage("sort") private var sort: SortMode = .newest
    @AppStorage("hideClaimed") private var hideClaimed = false
    @State private var search = ""
    @State private var opened: Giveaway?

    private func pool(_ shop: Shop) -> [Giveaway] {
        model.items.filter { g in
            g.kind == kind && shop.matches(g) && !(hideClaimed && model.claimed.contains(g.id))
        }
    }

    private var visible: [Giveaway] {
        let base = pool(shop ?? .all)
        let query = search.trimmingCharacters(in: .whitespaces)
        let hits = query.isEmpty ? base : base.filter { $0.title.localizedCaseInsensitiveContains(query) }
        return sort.sort(hits)
    }

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            NavigationStack { grid }
        }
        .sheet(item: $opened) { DetailView(giveaway: $0) }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active { Task { await model.refresh() } }
        }
    }

    private var sidebar: some View {
        List(selection: $shop) {
            Section("Stores") {
                ForEach(Shop.allCases) { s in
                    Label(s.rawValue, systemImage: s.icon)
                        .badge(pool(s).count)
                        .tag(s)
                }
            }
            Section {
                Toggle("Hide claimed", isOn: $hideClaimed)
            } footer: {
                Link("Data by GamerPower.com", destination: URL(string: "https://www.gamerpower.com")!)
                    .font(.footnote)
                    .padding(.top, 8)
            }
        }
        .navigationTitle("Free Stuff")
    }

    private var grid: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Picker("Type", selection: $kind) {
                    ForEach(Kind.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 420)

                if let error = model.errorText {
                    Label(error, systemImage: "wifi.exclamationmark")
                        .font(.callout)
                        .foregroundStyle(.orange)
                }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), spacing: 18)], spacing: 18) {
                    ForEach(visible) { g in
                        Button { opened = g } label: {
                            CardView(giveaway: g,
                                     isNew: model.newIDs.contains(g.id),
                                     isClaimed: model.claimed.contains(g.id))
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button(model.claimed.contains(g.id) ? "Mark as unclaimed" : "Mark as claimed",
                                   systemImage: "checkmark.circle") { model.toggleClaimed(g) }
                            if let url = g.claimURL { ShareLink(item: url) }
                        }
                    }
                }
            }
            .padding(20)
        }
        .background(Color(.systemGroupedBackground))
        .overlay {
            if visible.isEmpty {
                if model.isLoading {
                    ProgressView()
                } else {
                    ContentUnavailableView("Nothing free here right now", systemImage: "gift",
                                           description: Text("Try another store or type."))
                }
            }
        }
        .navigationTitle((shop ?? .all).rawValue)
        .searchable(text: $search, prompt: "Search games")
        .refreshable { await model.refresh() }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Menu {
                    Picker("Sort", selection: $sort) {
                        ForEach(SortMode.allCases) { Text($0.rawValue).tag($0) }
                    }
                } label: {
                    Label("Sort", systemImage: "arrow.up.arrow.down")
                }
                Button("Refresh", systemImage: "arrow.clockwise") {
                    Task { await model.refresh() }
                }
                .keyboardShortcut("r")
                .disabled(model.isLoading)
            }
        }
    }
}

struct Artwork: View {
    let url: URL?

    var body: some View {
        // Overlay keeps a filled image from stretching its container.
        Color(.secondarySystemFill)
            .overlay {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        Image(systemName: "gift").font(.largeTitle).foregroundStyle(.secondary)
                    }
                }
            }
            .clipped()
    }
}

struct PriceView: View {
    let giveaway: Giveaway

    var body: some View {
        HStack(spacing: 6) {
            if let price = giveaway.price {
                Text(price).strikethrough().foregroundStyle(.secondary)
            }
            Text("FREE").bold().foregroundStyle(accent)
        }
    }
}

struct CardView: View {
    let giveaway: Giveaway
    let isNew: Bool
    let isClaimed: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Artwork(url: giveaway.imageURL)
                .frame(height: 150)
                .overlay(alignment: .topLeading) {
                    if isClaimed {
                        badge("CLAIMED", .green)
                    } else if isNew {
                        badge("NEW", accent)
                    }
                }

            VStack(alignment: .leading, spacing: 6) {
                Text(giveaway.name).font(.headline).lineLimit(2, reservesSpace: true)
                Text(giveaway.storeLabel).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                HStack {
                    PriceView(giveaway: giveaway)
                    Spacer()
                    Text(giveaway.endsText())
                        .foregroundStyle(giveaway.endsSoon() ? Color.orange : Color.secondary)
                }
                .font(.subheadline)
            }
            .padding(14)
        }
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .contentShape(RoundedRectangle(cornerRadius: 16))
        .opacity(isClaimed ? 0.55 : 1)
        .hoverEffect(.lift)
        .accessibilityElement(children: .combine)
    }

    private func badge(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(.caption2.bold())
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(color, in: Capsule())
            .foregroundStyle(.white)
            .padding(10)
    }
}

struct DetailView: View {
    let giveaway: Giveaway
    @Environment(FeedModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Artwork(url: giveaway.imageURL)
                        .frame(height: 260)
                        .clipShape(RoundedRectangle(cornerRadius: 16))

                    VStack(alignment: .leading, spacing: 6) {
                        Text(giveaway.name).font(.title.bold())
                        Text(giveaway.storeLabel).foregroundStyle(.secondary)
                        HStack(spacing: 14) {
                            PriceView(giveaway: giveaway)
                            if let ends = giveaway.ends {
                                Text("Until \(ends.formatted(date: .abbreviated, time: .shortened))")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    HStack {
                        if let url = giveaway.claimURL {
                            Button { openURL(url) } label: {
                                Label("Get it free", systemImage: "arrow.up.right")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        Button { model.toggleClaimed(giveaway) } label: {
                            Label(model.claimed.contains(giveaway.id) ? "Claimed" : "Mark claimed",
                                  systemImage: model.claimed.contains(giveaway.id) ? "checkmark.circle.fill" : "circle")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                    .controlSize(.large)

                    if let text = giveaway.description { Text(text) }
                    if let steps = giveaway.instructions, !steps.isEmpty {
                        Text("How to claim").font(.headline)
                        Text(steps).foregroundStyle(.secondary)
                    }
                }
                .padding(24)
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .tint(accent)
    }
}
#endif
