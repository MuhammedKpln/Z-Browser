import CryptoKit
import Foundation
import Observation
import UIKit
import WebKit

/// What the quick browser can block. Each has its own switch.
enum BlockCategory: String, CaseIterable, Sendable {
    case ads
    case trackers
    case cookieBanners = "cookie_banners"
}

/// The key a site's own switches are stored under: the host without `www.`.
func blockingSiteKey(_ host: String) -> String {
    var key = host.lowercased()
    while key.hasSuffix(".") { key.removeLast() }
    if key.hasPrefix("www.") { key.removeFirst(4) }
    return key
}

/// The three switches in Settings, and the sites where one of them is turned
/// off from the browser menu. A site can only turn off what Settings has on.
struct ContentBlockingSettings: Equatable, Sendable {
    var ads = true
    var trackers = true
    var cookieBanners = true
    var offForSites: [BlockCategory: Set<String>] = [:]

    func isOn(_ category: BlockCategory) -> Bool {
        switch category {
        case .ads: return ads
        case .trackers: return trackers
        case .cookieBanners: return cookieBanners
        }
    }

    /// On in Settings and not turned off for the site of `host`.
    func isOn(_ category: BlockCategory, host: String?) -> Bool {
        guard isOn(category) else { return false }
        guard let host else { return true }
        return !(offForSites[category] ?? []).contains(blockingSiteKey(host))
    }

    func with(_ category: BlockCategory, on: Bool) -> ContentBlockingSettings {
        var copy = self
        switch category {
        case .ads: copy.ads = on
        case .trackers: copy.trackers = on
        case .cookieBanners: copy.cookieBanners = on
        }
        return copy
    }

    func withSite(_ category: BlockCategory, host: String, on: Bool) -> ContentBlockingSettings {
        var copy = self
        let site = blockingSiteKey(host)
        var sites = copy.offForSites[category] ?? []
        if on { sites.remove(site) } else { sites.insert(site) }
        copy.offForSites[category] = sites
        return copy
    }

    /// Every switch that is on in Settings is off for this site.
    func allOff(for host: String) -> Bool {
        let active = BlockCategory.allCases.filter { isOn($0) }
        return !active.isEmpty && !active.contains { isOn($0, host: host) }
    }

    var cookieBannerSitesOff: Set<String> { offForSites[.cookieBanners] ?? [] }
}

/// What the card at the top of the browser menu says.
enum BlockingCard: Equatable {
    /// Something was blocked on this page.
    case blocked(Int)
    /// The page was reloaded once with blocking off.
    case showingOriginal
    /// Every switch that is on in Settings is off for this site.
    case offForSite(String)
    case hidden

    static func of(settings: ContentBlockingSettings, host: String?, blockedCount: Int, showingOriginal: Bool) -> BlockingCard {
        guard let host, !host.isEmpty else { return .hidden }
        if showingOriginal { return .showingOriginal }
        if settings.allOff(for: host) { return .offForSite(blockingSiteKey(host)) }
        if blockedCount > 0 { return .blocked(blockedCount) }
        return .hidden
    }
}

/// One of the two filter lists, as shipped and as downloaded.
enum FilterList: String, CaseIterable, Sendable {
    case easylist
    case easyprivacy
    // uBlock Origin's own lists (uBlockOrigin/uAssets, GPLv3), meant to be
    // used along EasyList and EasyPrivacy. Fetched by CI at build time and
    // weekly by the app; a build without them still blocks with the two above.
    case ublockFilters = "ublock-filters"
    case ublockBadware = "ublock-badware"
    case ublockQuickFixes = "ublock-quick-fixes"
    case ublockPrivacy = "ublock-privacy"
    case ublockUnbreak = "ublock-unbreak"
    // Domain lists, as uBlock Origin and DNS blockers use them: hosts of ad
    // networks, trackers and device telemetry the lists above leave out.
    // Peter Lowe's list is on by default in uBlock Origin; HaGeZi's Multi
    // LIGHT (GPLv3) is the low-breakage edition, built only from domains
    // seen on top-1M lists.
    case peterLowe = "peter-lowe"
    case hageziLight = "hagezi-light"

    var displayName: String {
        switch self {
        case .easylist: return "EasyList"
        case .easyprivacy: return "EasyPrivacy"
        case .ublockFilters: return "uBlock Origin – Filters"
        case .ublockBadware: return "uBlock Origin – Badware"
        case .ublockQuickFixes: return "uBlock Origin – Quick fixes"
        case .ublockPrivacy: return "uBlock Origin – Privacy"
        case .ublockUnbreak: return "uBlock Origin – Unbreak"
        case .peterLowe: return "Peter Lowe’s Ad and tracking server list"
        case .hageziLight: return "HaGeZi Multi LIGHT"
        }
    }

    var url: URL {
        switch self {
        case .easylist: return URL(string: "https://easylist.to/easylist/easylist.txt")!
        case .easyprivacy: return URL(string: "https://easylist.to/easylist/easyprivacy.txt")!
        case .ublockFilters: return URL(string: "https://ublockorigin.github.io/uAssets/filters/filters.txt")!
        case .ublockBadware: return URL(string: "https://ublockorigin.github.io/uAssets/filters/badware.txt")!
        case .ublockQuickFixes: return URL(string: "https://ublockorigin.github.io/uAssets/filters/quick-fixes.txt")!
        case .ublockPrivacy: return URL(string: "https://ublockorigin.github.io/uAssets/filters/privacy.txt")!
        case .ublockUnbreak: return URL(string: "https://ublockorigin.github.io/uAssets/filters/unbreak.txt")!
        case .peterLowe: return URL(string: "https://pgl.yoyo.org/adservers/serverlist.php?hostformat=adblockplus&showintro=0&mimetype=plaintext")!
        case .hageziLight: return URL(string: "https://cdn.jsdelivr.net/gh/hagezi/dns-blocklists@latest/adblock/light.txt")!
        }
    }

    /// The switches the list belongs to. Unbreak holds exceptions for both,
    /// and an exception only undoes rules in the same compiled list.
    var categories: [BlockCategory] {
        switch self {
        case .easylist, .ublockFilters, .ublockBadware, .ublockQuickFixes, .peterLowe: return [.ads]
        // Mostly trackers and telemetry, and the Trackers list has the room.
        case .easyprivacy, .ublockPrivacy, .hageziLight: return [.trackers]
        case .ublockUnbreak: return [.ads, .trackers]
        }
    }

    /// Lists made mostly of domain rules, checked by how many they hold; uBO's
    /// lists are mostly patterns and exceptions, so they are checked by size.
    var isDomainList: Bool { [.easylist, .easyprivacy, .peterLowe, .hageziLight].contains(self) }

    /// uBlock Origin's own lists, which uBO trusts with its trusted scriptlets.
    var isUBlockOrigin: Bool { rawValue.hasPrefix("ublock-") }
}

/// When to download fresh lists, and which downloads to trust.
enum FilterListUpdates {
    /// Checked once a day: HaGeZi publishes daily and uBlock Origin's lists
    /// expire after five days. A list that hasn't changed costs one small
    /// request ("only if changed").
    static let interval: TimeInterval = 24 * 60 * 60
    /// Well above the real lists, so a broken server can't fill the phone.
    static let maxBytes = 16 * 1024 * 1024
    /// Both real lists have tens of thousands; far fewer means a bad download.
    static let minRules = 1_000

    /// A clock set back (or a date in the future) counts as due.
    static func isDue(lastUpdate: Date?, now: Date) -> Bool {
        guard let lastUpdate else { return true }
        return now.timeIntervalSince(lastUpdate) >= interval || lastUpdate > now
    }

    /// The text, when it is a usable copy of `list`.
    static func accept(_ text: String, for list: FilterList) -> String? {
        if list.isDomainList { return accept(text) != nil ? text : nil }
        // uBO's lists open with their title; a broken server sends a page.
        guard text.hasPrefix("! Title:") || text.hasPrefix("[Adblock") else { return nil }
        let rules = text.split(separator: "\n").filter { !$0.hasPrefix("!") }.count
        return rules >= 20 ? text : nil
    }

    /// The parsed list, or nil when the download isn't a usable filter list.
    static func accept(_ text: String) -> BlockList? {
        guard text.hasPrefix("[Adblock") else { return nil }
        let list = BlockList.parse(text)
        return list.ruleCount >= minRules ? list : nil
    }

    /// The copy to use when both parse: the downloaded one only when it is at
    /// least as new as the bundled one, so a newer list that came with an app
    /// update isn't held back by an older download. Versions are fixed-width
    /// timestamps (`202610242150`), so plain string order is newness; a version
    /// missing on either side keeps the download, as before.
    static func chooseList(bundled: BlockList?, downloaded: BlockList?) -> BlockList? {
        guard let downloaded else { return bundled }
        guard let bundled else { return downloaded }
        guard let bundledVersion = bundled.version, let downloadedVersion = downloaded.version else { return downloaded }
        return downloadedVersion >= bundledVersion ? downloaded : bundled
    }

    /// `24 Oct 2026 21:50 UTC` from the list header becomes `24 Oct 2026`.
    static func displayDate(_ lastModified: String) -> String? {
        let parts = lastModified.split(separator: " ").prefix(3)
        return parts.count == 3 ? parts.joined(separator: " ") : nil
    }
}

/// Wraps the autoconsent bundle so it does nothing on the sites in `skip`.
/// The check uses the top page's host, which frames read from `ancestorOrigins`.
func consentScriptSource(bundle: String, skip: Set<String>) -> String {
    let sites = skip.sorted()
        .map { "\"" + $0.replacingOccurrences(of: "\\", with: "").replacingOccurrences(of: "\"", with: "") + "\"" }
        .joined(separator: ",")
    return """
    (function () {
      var skip = [\(sites)];
      var host = location.hostname;
      try {
        var a = location.ancestorOrigins;
        if (a && a.length) host = new URL(a[a.length - 1]).hostname;
      } catch (e) {}
      host = host.toLowerCase().replace(/^www\\./, '');
      if (skip.indexOf(host) !== -1) return;
    \(bundle)
    })();
    """
}

/// The cookie banner script's place in frames. The bundle is half a
/// megabyte that builds its whole rule table wherever it runs, then checks
/// the page again and again for about ten seconds, reading all its text each
/// time. In every frame that cost repeats per document, and a page that
/// keeps loading frames of its own (an app's views, a benchmark's test pages)
/// ran out of memory with it.
///
/// So the bundle goes into the main frame only. Frames get a few lines that
/// ask for it only when they come from another origin than the page: consent
/// banners in frames are the consent provider's own pages, on its own
/// address or a subdomain of the site's, never on the page's own origin.
/// The app then runs the bundle in that frame, in the page's world, as the
/// frame script did before.
enum ConsentFrames {
    static let handlerName = "zbConsentFrame"
    @MainActor static var world: WKContentWorld { .defaultClient }

    /// The frame script: in the app's own world, so a page can't ask for it.
    static let loader = """
    (function () {
      if (window.top === window) return;
      var top = null;
      try {
        var a = location.ancestorOrigins;
        if (a && a.length) top = a[a.length - 1];
      } catch (e) {}
      if (top === location.origin) return;
      try { window.webkit.messageHandlers.\(handlerName).postMessage(1); } catch (e) {}
    })();
    """

    /// The user scripts for the cookie banner script: the bundle for the main
    /// frame and the loader for frames.
    @MainActor static func userScripts(source: String) -> [WKUserScript] {
        [
            WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page),
            WKUserScript(source: loader, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: world),
        ]
    }

    /// Runs the bundle in the frame that asked. Holds nothing: the web view
    /// comes with the message.
    final class Handler: NSObject, WKScriptMessageHandler {
        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            MainActor.assumeIsolated {
                guard !message.frameInfo.isMainFrame,
                      let webView = message.webView,
                      let source = ContentBlocker.shared.frameConsentSource()
                else { return }
                webView.evaluateJavaScript(source, in: message.frameInfo, in: .page, completionHandler: nil)
            }
        }
    }
}

/// What one web view should have: which compiled rule lists (by identifier,
/// so a weekly refresh counts as a change), and which sites the cookie banner
/// script skips (nil: no script at all).
struct BlockingConfiguration: Equatable {
    var ruleLists: [String]
    var consentSkip: Set<String>?
}

/// The app's content blocker: the switches, the parsed lists and their
/// compiled WebKit rule lists. Lists load and compile in the background at
/// app start; until then nothing is blocked, which only matters for a page
/// opened in the first moments after the first launch.
@MainActor
@Observable
final class ContentBlocker {
    static let shared = ContentBlocker()

    private(set) var settings = ContentBlockingSettings()
    /// False until the setup question was answered.
    private(set) var asked = true
    /// The ad list's own date, for the caption in Settings.
    private(set) var lastModified: String?

    private(set) var subscriptions = FilterSubscriptions()
    private(set) var applyingLists = false
    private(set) var addingList = false
    private(set) var applyFailed = false
    @ObservationIgnored private var requestedBuild = 0
    @ObservationIgnored private var lists: [FilterList: BlockList] = [:]
    @ObservationIgnored private var customDomainLists: [BlockList] = []
    @ObservationIgnored private var ruleLists: [BlockCategory: [WKContentRuleList]] = [:]
    @ObservationIgnored private var consentBundle: String?
    /// The wrapped bundle last put on a web view, for frames that ask for it.
    @ObservationIgnored private var consentSource: (skip: Set<String>, source: String)?
    @ObservationIgnored private let preferences: PreferencesStoring
    @ObservationIgnored private var started = false

    init(preferences: PreferencesStoring = AppServices.preferences) {
        self.preferences = preferences
        if let json = preferences.string(Keys.subscriptions, scope: .standard),
           let saved = try? JSONDecoder().decode(FilterSubscriptions.self, from: Data(json.utf8)) {
            subscriptions = saved
        }
    }

    func start() {
        guard !started else { return }
        started = true
        settings = loadSettings()
        asked = preferences.bool(Keys.asked, scope: .standard)
        Task {
            // The lists compiled last time, at once: pages are protected from
            // the first moment, while the current texts are read and checked.
            await restoreCompiledLists()
            // Half a megabyte: read off the main thread, while the first page
            // starts. Pages set up before it arrives skip cookie banners once.
            consentBundle = await Task.detached(priority: .userInitiated) {
                Bundle.main.url(forResource: "autoconsent", withExtension: "js")
                    .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
            }.value
            await loadLists()
            await updateIfDue()
        }
        // An app left open for days still updates: checked each time it comes back.
        NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                Task { await self.updateIfDue() }
            }
        }
    }

    @ObservationIgnored private var updating = false

    /// Downloads what changed, once a day, and swaps in the new rules. The
    /// rules in use stay in place while the new ones compile.
    private func updateIfDue() async {
        guard !updating else { return }
        let last = preferences.string(Keys.updatedAt, scope: .standard).flatMap(Double.init).map(Date.init(timeIntervalSince1970:))
        // Nothing to keep current while both list switches are off.
        guard settings.ads || settings.trackers, FilterListUpdates.isDue(lastUpdate: last, now: Date()) else { return }
        updating = true
        defer { updating = false }
        let selected = FilterList.allCases.filter { !subscriptions.disabledBuiltIns.contains($0.rawValue) }
        let result = await Self.downloadLists(selected)
        var customChanged = false
        var customChecked = false
        for list in subscriptions.custom where list.enabled {
            guard let update = await Self.fetchCustom(list.url),
                  subscriptions.custom.contains(where: { $0.id == list.id && $0.enabled }) else { continue }
            customChecked = true
            let file = Self.customFile(list.id)
            let wrote = await Task.detached(priority: .utility) {
                guard (try? String(contentsOf: file, encoding: .utf8)) != update.text else { return false }
                return Self.storeCustom(update.text, at: file)
            }.value
            if !subscriptions.custom.contains(where: { $0.id == list.id }) {
                try? FileManager.default.removeItem(at: file)
            } else if wrote { customChanged = true }
        }
        // Checked, even when nothing changed: the next check is a day later.
        if result.checked || customChecked {
            preferences.setString(String(Date().timeIntervalSince1970), Keys.updatedAt, scope: .standard)
        }
        if result.changed || customChanged { await loadLists() }
    }

    /// The compiled lists last used, looked up by the identifiers saved after
    /// they compiled. Looking up is quick; compiling is what takes a minute.
    private func restoreCompiledLists() async {
        guard ruleLists.isEmpty, let store = WKContentRuleListStore.default() else { return }
        var restored: [BlockCategory: [WKContentRuleList]] = [:]
        for category in [BlockCategory.ads, .trackers] {
            let ids = preferences.string(Keys.compiled(category), scope: .standard)?
                .split(separator: "\n").map(String.init) ?? []
            var lists: [WKContentRuleList] = []
            for id in ids {
                guard let list = await store.lookUp(id) else { lists = []; break }
                lists.append(list)
            }
            if !lists.isEmpty { restored[category] = lists }
        }
        // `loadLists` may have finished first; its lists are newer.
        if ruleLists.isEmpty, !restored.isEmpty { ruleLists = restored }
    }

    func setList(_ list: FilterList, enabled: Bool) {
        if enabled { subscriptions.disabledBuiltIns.remove(list.rawValue) }
        else { subscriptions.disabledBuiltIns.insert(list.rawValue) }
        subscriptionsChanged()
    }

    func setCustomList(_ id: UUID, enabled: Bool) {
        guard let i = subscriptions.custom.firstIndex(where: { $0.id == id }) else { return }
        subscriptions.custom[i].enabled = enabled
        subscriptionsChanged()
    }

    func removeCustomList(_ id: UUID) {
        subscriptions.custom.removeAll { $0.id == id }
        try? FileManager.default.removeItem(at: Self.customFile(id))
        subscriptionsChanged()
    }

    enum SubscriptionError: Error { case invalidURL, duplicate, limit, download, storage }

    func addCustomList(_ input: String) async throws {
        guard let url = FilterSubscriptions.url(from: input) else { throw SubscriptionError.invalidURL }
        guard !subscriptions.contains(url, builtIns: FilterList.allCases.map(\.url)) else { throw SubscriptionError.duplicate }
        guard !addingList, subscriptions.custom.count < FilterSubscriptions.maxCustomLists else { throw SubscriptionError.limit }
        addingList = true
        defer { addingList = false }
        guard let result = await Self.fetchCustom(url) else { throw SubscriptionError.download }
        let fallback = url.lastPathComponent.isEmpty || url.lastPathComponent == "/" ? url.host : url.lastPathComponent
        let list = CustomFilterSubscription(id: UUID(), url: url, name: result.title ?? fallback ?? url.absoluteString)
        let saved = await Task.detached(priority: .utility) {
            Self.storeCustom(result.text, at: Self.customFile(list.id))
        }.value
        guard saved else { throw SubscriptionError.storage }
        subscriptions.custom.append(list)
        subscriptionsChanged()
    }

    private func subscriptionsChanged() {
        guard let data = try? JSONEncoder().encode(subscriptions) else { return }
        preferences.setString(String(decoding: data, as: UTF8.self), Keys.subscriptions, scope: .standard)
        Task { await loadLists() }
    }

    private nonisolated static func customFile(_ id: UUID) -> URL {
        downloadedFile(.easylist).deletingLastPathComponent().appendingPathComponent("custom-\(id.uuidString).txt")
    }

    private nonisolated static func storeCustom(_ text: String, at file: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: file, atomically: true, encoding: .utf8)
            return true
        } catch { return false }
    }

    func update(_ settings: ContentBlockingSettings) {
        self.settings = settings
        saveSettings(settings)
    }

    /// The answer to the setup question: the three switches, saved at once.
    func answerSetup(_ settings: ContentBlockingSettings) {
        update(settings)
        preferences.setBool(true, Keys.asked, scope: .standard)
        asked = true
    }

    /// True when a resource the page loaded is on an active list. Used for the
    /// count on iOS, where WebKit doesn't report what it blocked.
    func blocks(_ url: URL, pageHost: String?) -> Bool {
        guard let host = url.host, ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return false }
        if settings.isOn(.ads, host: pageHost), customDomainLists.contains(where: {
            $0.blocks(requestHost: host, pageHost: pageHost)
        }) { return true }
        return lists.contains { entry in
            entry.key.categories.contains { settings.isOn($0, host: pageHost) }
                && entry.value.blocks(requestHost: host, pageHost: pageHost)
        }
    }

    /// True when a new window to `url`, opened by a page on `openerHost`, is
    /// an ad by the lists of a switch that is on for that page.
    func blocksPopup(_ url: URL, openerHost: String?) -> Bool {
        guard let host = url.host, ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return false }
        if settings.isOn(.ads, host: openerHost), customDomainLists.contains(where: {
            $0.blocksPopup(host: host, openerHost: openerHost)
        }) { return true }
        return lists.contains { entry in
            entry.key.categories.contains { settings.isOn($0, host: openerHost) }
                && entry.value.blocksPopup(host: host, openerHost: openerHost)
        }
    }

    /// What a web view needs for a page on `host`; `original` turns blocking off.
    func configuration(host: String?, original: Bool) -> BlockingConfiguration {
        if original { return BlockingConfiguration(ruleLists: [], consentSkip: nil) }
        let wanted = [BlockCategory.ads, .trackers]
            .filter { settings.isOn($0, host: host) }
            .flatMap { (ruleLists[$0] ?? []).compactMap(\.identifier) }
        let skip = settings.isOn(.cookieBanners) && consentBundle != nil ? settings.cookieBannerSitesOff : nil
        return BlockingConfiguration(ruleLists: wanted, consentSkip: skip)
    }

    /// Puts a configuration on a web view's content controller. The caller
    /// adds its own scripts afterwards, because this clears them.
    func apply(_ configuration: BlockingConfiguration, to controller: WKUserContentController) {
        controller.removeAllContentRuleLists()
        for list in ruleLists.values.joined() where configuration.ruleLists.contains(list.identifier) {
            controller.add(list)
        }
        controller.removeAllUserScripts()
        if let skip = configuration.consentSkip, let source = consentSource(skip: skip) {
            ConsentFrames.userScripts(source: source).forEach { controller.addUserScript($0) }
        }
    }

    /// The wrapped bundle for `skip`, built once rather than per page.
    private func consentSource(skip: Set<String>) -> String? {
        guard let consentBundle else { return nil }
        if let consentSource, consentSource.skip == skip { return consentSource.source }
        let source = consentScriptSource(bundle: consentBundle, skip: skip)
        consentSource = (skip, source)
        return source
    }

    /// The bundle for a frame that asked for it, while cookie banners are
    /// handled; nil otherwise.
    func frameConsentSource() -> String? {
        guard settings.isOn(.cookieBanners) else { return nil }
        return consentSource(skip: settings.cookieBannerSitesOff)
    }

    // MARK: - Lists

    /// One rebuild at a time; a choice changed during compilation supersedes
    /// the in-flight snapshot. Keep the last working rules until the new set is ready.
    private func loadLists() async {
        requestedBuild += 1
        guard !applyingLists else { return }
        applyingLists = true
        defer { applyingLists = false }
        while true {
            let generation = requestedBuild
            let selected = subscriptions
            await rebuild(selected, generation: generation)
            if generation == requestedBuild && selected == subscriptions { return }
        }
    }

    private func rebuild(_ selection: FilterSubscriptions, generation: Int) async {
        let builtIns = FilterList.allCases.filter { !selection.disabledBuiltIns.contains($0.rawValue) }
        var texts: [FilterList: String] = [:]
        var loaded: [FilterList: BlockList] = [:]
        for list in builtIns {
            guard let read = await Task.detached(priority: .utility, operation: { Self.readList(list) }).value else { continue }
            texts[list] = read.text
            loaded[list] = read.domains
        }
        var custom: [RuleSource] = []
        for list in selection.custom where list.enabled {
            let source = await Task.detached(priority: .utility) { () -> RuleSource? in
                guard let text = try? String(contentsOf: Self.customFile(list.id), encoding: .utf8) else { return nil }
                return RuleSource(id: list.id.uuidString, text: text, domains: BlockList.parse(text), isCustom: true)
            }.value
            guard let source else { applyFailed = true; return }
            custom.append(source)
        }
        guard generation == requestedBuild, subscriptions == selection else { return }
        var compiled: [BlockCategory: [WKContentRuleList]] = [:]
        for category in [BlockCategory.ads, .trackers] {
            var sources = builtIns.compactMap { list -> RuleSource? in
                guard list.categories.contains(category), let text = texts[list], let domains = loaded[list] else { return nil }
                return RuleSource(id: list.rawValue, text: text, domains: domains)
            }
            if category == .ads { sources += custom }
            if !sources.isEmpty {
                let fresh = await Self.ruleLists(for: category, sources)
                guard !fresh.isEmpty else { applyFailed = true; return }
                compiled[category] = fresh
            }
        }
        let cosmeticLists = builtIns.filter { $0.categories.contains(.ads) || $0 == .ublockPrivacy }
        let trusted = cosmeticLists.filter(\.isUBlockOrigin).compactMap { texts[$0] }.joined(separator: "\n")
        let untrusted = (cosmeticLists.filter { !$0.isUBlockOrigin }.compactMap { texts[$0] } + custom.map(\.text)).joined(separator: "\n")
        let scripts = await Task.detached(priority: .utility) {
            Bundle.main.url(forResource: "scriptlets", withExtension: "json")
                .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        }.value
        guard generation == requestedBuild, subscriptions == selection else { return }
        // Also replace the engine when these are empty, rather than leaving hiding
        // rules or scriptlets from a list that was just switched off in memory.
        CosmeticEngine.shared.load(trusted: trusted, untrusted, resources: scripts)
        ruleLists = compiled
        lists = loaded
        customDomainLists = custom.map(\.domains)
        lastModified = loaded[.easylist]?.lastModified
        for category in [BlockCategory.ads, .trackers] {
            preferences.setString((compiled[category] ?? []).compactMap(\.identifier).joined(separator: "\n"),
                                  Keys.compiled(category), scope: .standard)
        }
        applyFailed = false
        await Self.removeStaleRuleLists(keeping: Set(compiled.values.joined().compactMap(\.identifier)))
    }

    private struct RuleSource: Sendable {
        let id: String
        let text: String
        let domains: BlockList
        var isCustom = false
    }

    /// The copy to use, with its domain rules: the downloaded copy when it is
    /// accepted and at least as new as the bundled one, otherwise the bundled.
    private nonisolated static func readList(_ list: FilterList) -> (text: String, domains: BlockList)? {
        let bundledText = Bundle.main.url(forResource: list.rawValue, withExtension: "txt")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        let downloadedText = (try? String(contentsOf: downloadedFile(list), encoding: .utf8))
            .flatMap { FilterListUpdates.accept($0, for: list) }
        let bundled = bundledText.map { BlockList.parse($0) }
        let downloaded = downloadedText.map { BlockList.parse($0) }
        guard let chosen = FilterListUpdates.chooseList(bundled: bundled, downloaded: downloaded) else { return nil }
        // `chooseList` hands back one of the two, unchanged.
        if let downloaded, let downloadedText, chosen.version == downloaded.version,
           chosen.lastModified == downloaded.lastModified, chosen.ruleCount == downloaded.ruleCount {
            return (downloadedText, chosen)
        }
        guard let bundledText else { return nil }
        return (bundledText, chosen)
    }

    /// WebKit caps a compiled list at 150,000 rules; a little room is kept.
    private nonisolated static let maxRulesPerList = 149_000

    /// The category's compiled lists: every member's domain rules and pattern
    /// rules, blocks first and exceptions after, split into as many lists as
    /// the cap needs (each with all the exceptions). Looked up by a hash of
    /// the texts, so they are compiled again only when a list changed. If
    /// WebKit refuses them, the domain rules alone are used, as before.
    private static func ruleLists(for category: BlockCategory, _ sources: [RuleSource]) async -> [WKContentRuleList] {
        guard let store = WKContentRuleListStore.default() else { return [] }
        let hash = await Task.detached(priority: .utility) { () -> String in
            var hasher = SHA256()
            hasher.update(data: Data("v\(NetworkFilters.version)".utf8))
            for source in sources {
                hasher.update(data: Data(source.id.utf8))
                hasher.update(data: Data(source.text.utf8))
            }
            return hasher.finalize().prefix(8).map { String(format: "%02x", $0) }.joined()
        }.value
        let prefix = "zsync-\(category.rawValue)-\(hash)-"

        // Already compiled: every part, in order.
        var found: [WKContentRuleList] = []
        while let part = await store.lookUp(prefix + String(found.count)) { found.append(part) }
        if !found.isEmpty { return found }
        let fallback = prefix + "domains"
        if let existing = await store.lookUp(fallback) { return [existing] }

        let parts = await Task.detached(priority: .utility) { () -> [String] in
            var blocks: [String] = []
            var exceptions: [String] = []
            for source in sources {
                blocks += source.domains.blockRules()
                exceptions += source.domains.exceptionRules()
            }
            for source in sources {
                for rule in NetworkFilters.rules(in: source.text) {
                    if rule.exception { exceptions.append(rule.json) } else { blocks.append(rule.json) }
                }
            }
            if category == .ads { blocks += NetworkFilters.builtInAds.map(\.json) }
            // Lists overlap (a tracker on two lists): each rule once, in order.
            var seen = Set<String>()
            blocks = blocks.filter { seen.insert($0).inserted }
            exceptions = exceptions.filter { seen.insert($0).inserted }
            let room = max(10_000, maxRulesPerList - exceptions.count)
            var parts: [String] = []
            var start = 0
            repeat {
                let chunk = blocks[start..<min(start + room, blocks.count)]
                parts.append("[" + (Array(chunk) + exceptions).joined(separator: ",") + "]")
                start += room
            } while start < blocks.count
            return parts
        }.value

        var compiled: [WKContentRuleList] = []
        for (index, json) in parts.enumerated() {
            guard let list = await store.compile(prefix + String(index), json) else {
                compiled = []
                break
            }
            compiled.append(list)
        }
        if !compiled.isEmpty { return compiled }

        // WebKit refused a part: the domain rules alone, which always compiled
        // before. Without the frame rules, so they fit in one list.
        NSLog("Content blocking: %@ pattern rules refused, using domain rules only", category.rawValue)
        for index in parts.indices { await store.remove(prefix + String(index)) }
        // A custom list must never silently downgrade already-working protection
        // to the domain-only fallback just because WebKit rejects the new set.
        if sources.contains(where: { $0.isCustom }) { return [] }
        let json = await Task.detached(priority: .utility) { () -> String in
            var seen = Set<String>()
            let blocks = sources.flatMap { $0.domains.blockRules(frames: false) }.filter { seen.insert($0).inserted }
            let exceptions = sources.flatMap { $0.domains.exceptionRules() }.filter { seen.insert($0).inserted }
            return "[" + (blocks + exceptions).joined(separator: ",") + "]"
        }.value
        return await store.compile(fallback, json).map { [$0] } ?? []
    }

    /// Compiled lists this version no longer uses, so the store doesn't grow
    /// every week.
    private static func removeStaleRuleLists(keeping current: Set<String>) async {
        guard let store = WKContentRuleListStore.default() else { return }
        for old in await store.availableIdentifiers() where old.hasPrefix("zsync-") && !current.contains(old) {
            await store.remove(old)
        }
    }

    /// Asks for every list "only if changed" (the server's `ETag` and
    /// `Last-Modified` from last time). Each new copy that passes replaces its
    /// own file, so one list that fails doesn't hold the others back.
    /// `checked`: at least one server answered; `changed`: a file was replaced.
    private nonisolated static func downloadLists(_ selected: [FilterList]) async -> (checked: Bool, changed: Bool) {
        let folder = downloadedFile(.easylist).deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let defaults = UserDefaults.standard
        var checked = false
        var changed = false
        for list in selected {
            let file = downloadedFile(list)
            // Validators only count while the file they describe is there.
            let haveFile = FileManager.default.fileExists(atPath: file.path)
            let etag = haveFile ? defaults.string(forKey: "content_blocking_etag_\(list.rawValue)") : nil
            let modified = haveFile ? defaults.string(forKey: "content_blocking_modified_\(list.rawValue)") : nil
            switch await fetch(list.url, etag: etag, lastModified: modified) {
            case .notModified:
                checked = true
            case .fetched(let text, let newEtag, let newModified):
                checked = true
                guard FilterListUpdates.accept(text, for: list) != nil else { continue }
                guard (try? text.write(to: file, atomically: true, encoding: .utf8)) != nil else { continue }
                defaults.set(newEtag, forKey: "content_blocking_etag_\(list.rawValue)")
                defaults.set(newModified, forKey: "content_blocking_modified_\(list.rawValue)")
                changed = true
            case .failed:
                continue
            }
        }
        return (checked, changed)
    }

    /// Custom URLs use an ephemeral session without cookies/credentials or a
    /// shared cache. Never forward a request to a non-HTTPS/credentialed URL.
    private final class SecureListRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            let allowed = request.url.flatMap { FilterSubscriptions.url(from: $0.absoluteString) } != nil
            completionHandler(allowed ? request : nil)
        }
    }

    private nonisolated static func fetchCustom(_ url: URL) async -> (title: String?, text: String)? {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 45
        let session = URLSession(configuration: config, delegate: SecureListRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let limit = FilterSubscriptions.maxCustomBytes
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue("text/plain,*/*;q=0.1", forHTTPHeaderField: "Accept")
        guard let (bytes, response) = try? await session.bytes(for: request),
              let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.mimeType?.lowercased() != "text/html", response.expectedContentLength <= Int64(limit),
              let body = await read(bytes, expected: response.expectedContentLength, limit: limit) else { return nil }
        return FilterSubscriptions.customRules(body)
    }

    private enum FetchResult {
        case notModified
        case fetched(text: String, etag: String?, lastModified: String?)
        case failed
    }

    /// The body as text, or nil on any failure. Reading stops at the size
    /// limit, so a broken server can't fill memory.
    private nonisolated static func fetch(_ url: URL, etag: String?, lastModified: String?) async -> FetchResult {
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        if let etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        if let lastModified { request.setValue(lastModified, forHTTPHeaderField: "If-Modified-Since") }
        guard let (bytes, response) = try? await URLSession.shared.bytes(for: request),
              let http = response as? HTTPURLResponse else { return .failed }
        if http.statusCode == 304 { return .notModified }
        guard http.statusCode == 200,
              response.expectedContentLength <= Int64(FilterListUpdates.maxBytes) else { return .failed }
        let newEtag = http.value(forHTTPHeaderField: "ETag")
        let newModified = http.value(forHTTPHeaderField: "Last-Modified")
        guard let text = await read(bytes, expected: response.expectedContentLength) else { return .failed }
        return .fetched(text: text, etag: newEtag, lastModified: newModified)
    }

    private nonisolated static func read(_ bytes: URLSession.AsyncBytes, expected: Int64, limit: Int = FilterListUpdates.maxBytes) async -> String? {
        var data = Data()
        data.reserveCapacity(max(0, Int(min(expected, Int64(limit)))))
        do {
            for try await byte in bytes {
                data.append(byte)
                if data.count > limit {
                    bytes.task.cancel()
                    return nil
                }
            }
        } catch {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    private nonisolated static func downloadedFile(_ list: FilterList) -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("content-blocking", isDirectory: true)
            .appendingPathComponent("\(list.rawValue).txt")
    }

    // MARK: - Settings storage

    private enum Keys {
        static let subscriptions = "content_blocking_subscriptions_v1"
        static let asked = "content_blocking_setup_asked"
        static let updatedAt = "content_blocking_lists_updated_at"
        /// The compiled lists last in use, one identifier per line.
        static func compiled(_ category: BlockCategory) -> String { "content_blocking_compiled_\(category.rawValue)" }
        static func on(_ category: BlockCategory) -> String { "content_blocking_\(category.rawValue)" }
        static func sites(_ category: BlockCategory) -> String { "content_blocking_off_for_sites_\(category.rawValue)" }
    }

    private func loadSettings() -> ContentBlockingSettings {
        var loaded = ContentBlockingSettings()
        for category in BlockCategory.allCases {
            let key = Keys.on(category)
            let on = preferences.hasObject(key, scope: .standard) ? preferences.bool(key, scope: .standard) : true
            loaded = loaded.with(category, on: on)
            let sites = preferences.string(Keys.sites(category), scope: .standard)?
                .split(separator: "\n").map(String.init) ?? []
            loaded.offForSites[category] = Set(sites)
        }
        return loaded
    }

    private func saveSettings(_ settings: ContentBlockingSettings) {
        for category in BlockCategory.allCases {
            preferences.setBool(settings.isOn(category), Keys.on(category), scope: .standard)
            let sites = (settings.offForSites[category] ?? []).sorted().joined(separator: "\n")
            preferences.setString(sites, Keys.sites(category), scope: .standard)
        }
    }
}

/// Completion-handler calls wrapped for async use; errors only mean "no list".
private extension WKContentRuleListStore {
    func lookUp(_ identifier: String) async -> WKContentRuleList? {
        await withCheckedContinuation { continuation in
            lookUpContentRuleList(forIdentifier: identifier) { list, _ in continuation.resume(returning: list) }
        }
    }

    func compile(_ identifier: String, _ json: String) async -> WKContentRuleList? {
        await withCheckedContinuation { continuation in
            compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: json) { list, error in
                if let error { NSLog("Content rule list %@ failed to compile: %@", identifier, error.localizedDescription) }
                continuation.resume(returning: list)
            }
        }
    }

    func remove(_ identifier: String) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            removeContentRuleList(forIdentifier: identifier) { _ in continuation.resume() }
        }
    }

    func availableIdentifiers() async -> [String] {
        await withCheckedContinuation { continuation in
            getAvailableContentRuleListIdentifiers { continuation.resume(returning: $0 ?? []) }
        }
    }
}
