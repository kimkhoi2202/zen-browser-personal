import SwiftUI
import WebKit
import ZenDesign

/// Settings, laid out as Arc Search lays them out: a sheet of frosted glass with two capsules
/// on top (Downloads, Archive) and grouped rows under them, each with a small coloured tile.
///
/// The same sheet opens three ways: on everything, on the site in front, or straight on the
/// downloads list.
struct SettingsScreen: View {
    enum Start {
        case settings, site, downloads
    }

    enum Page: Hashable {
        case settings, downloads, archive, allowedSites, acknowledgements
    }

    @Environment(AppModel.self) private var model
    let start: Start
    @State private var path: [Page] = []

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                switch start {
                case .settings:
                    SettingsRoot(path: $path)
                case .site:
                    if let tab = model.tabs.active {
                        SiteSettingsPage(tab: tab)
                    } else {
                        SettingsRoot(path: $path)
                    }
                case .downloads:
                    DownloadsList().settingsPage()
                }
            }
            .navigationDestination(for: Page.self) { page in
                switch page {
                case .settings: SettingsRoot(path: $path)
                case .downloads: DownloadsList().settingsPage()
                case .archive: ArchiveList().settingsPage()
                case .allowedSites: AllowedSitesList().settingsPage()
                case .acknowledgements: Acknowledgements().settingsPage()
                }
            }
        }
        .background(ZenColor.sheetBackground)
        // Checkmarks, back buttons and links are plain ink, as in Arc; only switches are green.
        .tint(ZenColor.textPrimary)
        .toggleStyle(GreenSwitch())
    }
}

/// The system switch in the system green, whatever the surrounding tint.
private struct GreenSwitch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Toggle(configuration)
            .toggleStyle(.switch)
            .tint(ZenColor.toggleOn)
    }
}

private extension View {
    /// What every page of the sheet shares: a small title, Done on the right, glass showing
    /// through the list.
    func settingsPage() -> some View {
        modifier(SettingsPage())
    }
}

private struct SettingsPage: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            // Arc's Settings is plain grey, opaque, with nothing of the page or Space behind it.
            .containerBackground(ZenColor.sheetBackground, for: .navigation)
            // Arc starts its list close under the title.
            .contentMargins(.top, 6, for: .scrollContent)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { model.sheet = nil }
                        .fontWeight(.semibold)
                        .foregroundStyle(ZenColor.textPrimary)
                }
            }
    }
}

// MARK: - Rows

/// A row's name beside a small coloured tile, as in the system's own Settings.
private struct SettingLabel: View {
    let title: String
    let symbol: String
    let color: Color

    init(_ title: String, symbol: String, color: Color) {
        self.title = title
        self.symbol = symbol
        self.color = color
    }

    var body: some View {
        Label {
            Text(title)
                .foregroundStyle(ZenColor.textPrimary)
        } icon: {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 29, height: 29)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(color))
        }
    }
}

/// A group of rows on the grey that controls wear on glass.
private struct RowGroup<Content: View, Footer: View>: View {
    @ViewBuilder let content: Content
    @ViewBuilder let footer: Footer

    var body: some View {
        Section {
            content
        } footer: {
            footer
        }
        .listRowBackground(ZenColor.sheetGroup)
    }
}

private extension RowGroup where Footer == EmptyView {
    init(@ViewBuilder content: () -> Content) {
        self.init(content: content, footer: { EmptyView() })
    }
}

// MARK: - Everything

private struct SettingsRoot: View {
    @Environment(AppModel.self) private var model
    @Binding var path: [SettingsScreen.Page]

    @State private var isSigningIn = false
    @State private var confirmsSignOut = false
    @State private var confirmsClearData = false
    @State private var confirmsCloseAll = false
    @State private var didClearData = false

    var body: some View {
        @Bindable var settings = model.settings
        let account = model.account

        List {
            Section {
                HStack(spacing: 12) {
                    shortcut("Downloads", symbol: "folder", page: .downloads)
                    shortcut("Archive", symbol: "archivebox", page: .archive)
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }

            RowGroup {
                if account.isSignedIn {
                    LabeledContent {
                        Text(account.credentials?.email ?? "Signed in")
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } label: {
                        SettingLabel("Mozilla Account", symbol: "person.fill", color: .indigo)
                    }
                    Button {
                        Task { await account.sync() }
                    } label: {
                        LabeledContent {
                            if account.isSyncing {
                                ProgressView()
                            } else if let last = account.snapshot?.fetchedAt {
                                Text(last, format: .relative(presentation: .named))
                            }
                        } label: {
                            SettingLabel("Sync Now", symbol: "arrow.triangle.2.circlepath", color: .blue)
                        }
                    }
                    .disabled(account.isSyncing)
                } else {
                    Button {
                        isSigningIn = true
                    } label: {
                        SettingLabel("Sign In to Sync Spaces", symbol: "person.fill", color: .indigo)
                    }
                }
            } footer: {
                if let error = account.syncError {
                    Text(error)
                }
            }

            RowGroup {
                Picker(selection: $settings.searchEngine) {
                    ForEach(SearchEngine.allCases) { engine in
                        Text(engine.name).tag(engine)
                    }
                } label: {
                    SettingLabel("Search Engine", symbol: "magnifyingglass", color: .blue)
                }
                // Arc shows the choice in grey with a chevron, and picks from a list.
                .pickerStyle(.navigationLink)
                Toggle(isOn: $settings.showsSearchSuggestions) {
                    SettingLabel("Search Suggestions", symbol: "text.magnifyingglass", color: .teal)
                }
            } footer: {
                Text(
                    settings.showsSearchSuggestions
                        ? "What you type is sent to \(settings.searchEngine.name) as you type it. Addresses and anything typed for a private tab are not."
                        : "Nothing is sent until you press Go."
                )
            }

            RowGroup {
                Toggle(isOn: $settings.blocksAds) {
                    SettingLabel("Block Ads and Trackers", symbol: "shield.lefthalf.filled", color: .green)
                }
                Toggle(isOn: $settings.hidesCookieBanners) {
                    SettingLabel("Hide Cookie Banners", symbol: "rectangle.badge.xmark", color: .orange)
                }
                .disabled(!settings.blocksAds)
                if !settings.unblockedHosts.isEmpty {
                    NavigationLink(value: SettingsScreen.Page.allowedSites) {
                        LabeledContent {
                            Text(settings.unblockedHosts.count, format: .number).monospacedDigit()
                        } label: {
                            SettingLabel("Sites Left Unblocked", symbol: "hand.raised.slash.fill", color: .gray)
                        }
                    }
                }
            } footer: {
                Text(blockingNote)
            }
            .onChange(of: settings.blocksAds) { model.blockingSettingsChanged() }
            .onChange(of: settings.hidesCookieBanners) { model.blockingSettingsChanged() }

            RowGroup {
                Toggle(isOn: $settings.opensKeyboardOnLaunch) {
                    SettingLabel("Auto-Open Keyboard", symbol: "keyboard.fill", color: .yellow)
                }
                Picker(selection: $settings.archiveInterval) {
                    ForEach(ArchiveInterval.allCases) { interval in
                        Text(interval.label).tag(interval)
                    }
                } label: {
                    SettingLabel("Archive Inactive Tabs", symbol: "archivebox.fill", color: .purple)
                }
                .pickerStyle(.navigationLink)
                Button {
                    confirmsCloseAll = true
                } label: {
                    SettingLabel("Close All Tabs…", symbol: "xmark.square.fill", color: .gray)
                }
                .disabled(model.tabs.tabs.isEmpty)
                Button {
                    confirmsClearData = true
                } label: {
                    SettingLabel(didClearData ? "Browsing Data Cleared" : "Clear Browsing Data…", symbol: "eraser.fill", color: .red)
                }
                .disabled(didClearData)
            } footer: {
                Text("Archived tabs leave the deck but can be reopened from Archive. Pinned tabs are never archived.")
            }

            if account.isSignedIn {
                // Its own group, away from Sync, so a slip of the thumb cannot sign out.
                RowGroup {
                    Button {
                        confirmsSignOut = true
                    } label: {
                        SettingLabel("Sign Out…", symbol: "rectangle.portrait.and.arrow.right.fill", color: .red)
                    }
                }
            }

            RowGroup {
                NavigationLink(value: SettingsScreen.Page.acknowledgements) {
                    SettingLabel("Acknowledgements", symbol: "heart.fill", color: .pink)
                }
                LabeledContent {
                    Text(Self.version).monospacedDigit()
                } label: {
                    SettingLabel("Version", symbol: "info", color: .gray)
                }
            } footer: {
                Text("A personal, unofficial build. Not made by or affiliated with Zen Browser, Mozilla or The Browser Company.")
            }
        }
        .navigationTitle("Settings")
        .settingsPage()
        .sheet(isPresented: $isSigningIn) { SignInSheet() }
        .confirmationDialog("Sign out of sync?", isPresented: $confirmsSignOut, titleVisibility: .visible) {
            Button("Sign Out", role: .destructive) {
                Task { await account.signOut() }
            }
        } message: {
            Text("Your Spaces disappear from this phone. Nothing changes on your computer.")
        }
        .confirmationDialog("Close all \(model.tabs.tabs.count) tabs?", isPresented: $confirmsCloseAll, titleVisibility: .visible) {
            Button("Close All Tabs", role: .destructive) {
                model.tabs.closeAll()
            }
        } message: {
            Text("Closed tabs are not archived.")
        }
        .confirmationDialog("Clear browsing data?", isPresented: $confirmsClearData, titleVisibility: .visible) {
            Button("Clear Data", role: .destructive) {
                Task {
                    await WKWebsiteDataStore.default().removeData(
                        ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                        modifiedSince: .distantPast
                    )
                    didClearData = true
                }
            }
        } message: {
            Text("Removes cookies, site data and cached files, which signs you out of websites. Open tabs and your sync sign-in stay.")
        }
    }

    private func shortcut(_ title: String, symbol: String, page: SettingsScreen.Page) -> some View {
        Button {
            path.append(page)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .medium))
                Text(title)
                    .font(.system(size: 17, weight: .medium))
            }
            .foregroundStyle(ZenColor.textPrimary)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background(Capsule().fill(ZenColor.sheetGroup))
            .contentShape(Capsule())
        }
        .buttonStyle(.pressable)
    }

    private var blockingNote: String {
        switch model.blocker.status {
        case .preparing:
            return "Getting the block lists ready. This takes a few seconds the first time."
        case .failed(let reason):
            return "Blocking isn’t working: \(reason)"
        case .ready:
            guard let manifest = model.blocker.manifest else { return "" }
            let rules = manifest.totalRules.formatted(.number)
            return "\(rules) rules from EasyList, EasyPrivacy and AdGuard, built into this version on \(manifest.builtAt). Turn blocking off for one site from its Site Settings."
        }
    }

    private static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "0"
        let build = info?["CFBundleVersion"] as? String ?? "0"
        return "\(short) (\(build))"
    }
}

// MARK: - One site

/// What applies to the site in front: opened from the page menu's Site Settings row.
private struct SiteSettingsPage: View {
    @Environment(AppModel.self) private var model
    let tab: BrowserTab

    @State private var confirmsClear = false
    @State private var didClear = false

    var body: some View {
        let settings = model.settings
        let host = tab.displayHost
        let blocksHere = Binding(
            get: { !model.blocker.isUnblocked(tab.url?.host, in: settings) },
            set: { isOn in
                guard let host = tab.url?.host else { return }
                model.blocker.setBlocking(isOn, forHost: host, in: settings)
                model.blockingSettingsChanged()
            }
        )
        let desktopSite = Binding(
            get: { tab.prefersDesktopSite },
            set: { if $0 != tab.prefersDesktopSite { tab.toggleDesktopSite() } }
        )

        List {
            Section {
                HStack(spacing: 14) {
                    Favicon(url: tab.url, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(host.isEmpty ? "This page" : host)
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(ZenColor.textPrimary)
                            .lineLimit(1)
                        Text(connectionNote)
                            .font(.system(size: 14))
                            .foregroundStyle(tab.isSecure || tab.url == nil ? ZenColor.textSecondary : ZenColor.danger)
                    }
                }
                .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
                .listRowBackground(Color.clear)
                .accessibilityElement(children: .combine)
            }

            RowGroup {
                Toggle(isOn: blocksHere) {
                    SettingLabel("Block Ads and Trackers", symbol: "shield.lefthalf.filled", color: .green)
                }
                .disabled(!settings.blocksAds || tab.url?.host == nil)
                Toggle(isOn: desktopSite) {
                    SettingLabel("Request Desktop Site", symbol: "laptopcomputer", color: .blue)
                }
            } footer: {
                Text(
                    settings.blocksAds
                        ? "Turn blocking off here if \(host.isEmpty ? "the page" : host) doesn’t work properly with it on. The page reloads."
                        : "Blocking is off for every site. Turn it on in Settings."
                )
            }

            RowGroup {
                Button {
                    confirmsClear = true
                } label: {
                    SettingLabel(didClear ? "Site Data Cleared" : "Clear This Site’s Data…", symbol: "eraser.fill", color: .red)
                }
                .disabled(didClear || tab.url?.host == nil)
            }

            RowGroup {
                NavigationLink(value: SettingsScreen.Page.settings) {
                    SettingLabel("Settings", symbol: "gearshape.fill", color: .gray)
                }
            }
        }
        .navigationTitle("Site Settings")
        .settingsPage()
        .confirmationDialog("Clear data for \(host)?", isPresented: $confirmsClear, titleVisibility: .visible) {
            Button("Clear Data", role: .destructive) {
                Task {
                    await clearData()
                    didClear = true
                }
            }
        } message: {
            Text("Removes this site’s cookies and stored data, which signs you out of it.")
        }
    }

    private var connectionNote: String {
        if tab.isPrivate { return "Private tab" }
        if tab.url == nil { return "" }
        return tab.isSecure ? "Secure connection" : "Connection is not secure"
    }

    private func clearData() async {
        guard let host = tab.url?.host?.lowercased() else { return }
        let store = tab.isPrivate ? PrivateBrowsing.dataStore : WKWebsiteDataStore.default()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        // WebKit files data under the site's registrable name, such as "example.com".
        let records = await store.dataRecords(ofTypes: types).filter { record in
            let name = record.displayName.lowercased()
            return host == name || host.hasSuffix("." + name)
        }
        await store.removeData(ofTypes: types, for: records)
        tab.reloadOrStop()
    }
}

// MARK: - Sites left unblocked

private struct AllowedSitesList: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let hosts = model.settings.unblockedHosts.sorted()

        List {
            RowGroup {
                ForEach(hosts, id: \.self) { host in
                    HStack(spacing: 12) {
                        Favicon(url: URL(string: "https://\(host)"), size: 24)
                        Text(host)
                            .foregroundStyle(ZenColor.textPrimary)
                            .lineLimit(1)
                    }
                    .swipeActions(edge: .trailing) {
                        Button("Block Again") {
                            model.blocker.setBlocking(true, forHost: host, in: model.settings)
                            model.blockingSettingsChanged()
                        }
                        .tint(.green)
                    }
                }
            } footer: {
                Text("Ads and trackers are not blocked on these sites. Swipe one to block it again.")
            }
        }
        .overlay {
            if hosts.isEmpty {
                ContentUnavailableView {
                    Label("Blocking everywhere", systemImage: "shield.lefthalf.filled")
                } description: {
                    Text("To leave one site unblocked, open it and turn blocking off in its Site Settings.")
                }
            }
        }
        .navigationTitle("Sites Left Unblocked")
    }
}

// MARK: - Archive

private struct ArchiveList: View {
    @Environment(AppModel.self) private var model
    @State private var confirmsClear = false

    var body: some View {
        let archived = model.tabs.archived

        Group {
            if archived.isEmpty {
                ContentUnavailableView {
                    Label("Nothing archived yet", systemImage: "archivebox")
                } description: {
                    Text("Tabs you leave untouched for a while move here on their own, so the deck stays short.\(model.settings.archiveInterval == .never ? " Archiving is off right now." : "")")
                }
            } else {
                List {
                    RowGroup {
                        ForEach(archived) { item in
                            Button {
                                model.tabs.restore(item)
                                model.sheet = nil
                            } label: {
                                HStack(spacing: 12) {
                                    Favicon(url: item.url, size: 24)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.title)
                                            .foregroundStyle(ZenColor.textPrimary)
                                            .lineLimit(1)
                                        Text(item.url.host ?? item.url.absoluteString)
                                            .font(.footnote)
                                            .foregroundStyle(ZenColor.textSecondary)
                                            .lineLimit(1)
                                    }
                                }
                            }
                            .accessibilityHint("Reopens this tab")
                        }
                    }
                }
            }
        }
        .navigationTitle("Archive")
        .toolbar {
            if !archived.isEmpty {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Clear…", role: .destructive) { confirmsClear = true }
                }
            }
        }
        .confirmationDialog("Clear \(archived.count) archived tabs?", isPresented: $confirmsClear, titleVisibility: .visible) {
            Button("Clear Archive", role: .destructive) {
                model.tabs.clearArchive()
            }
        } message: {
            Text("They can’t be reopened afterwards.")
        }
    }
}

// MARK: - Acknowledgements

/// Whose work this app stands on, and under which terms.
private struct Acknowledgements: View {
    private struct Credit: Identifiable {
        let name: String
        let detail: String
        var id: String { name }
    }

    private let credits = [
        Credit(
            name: "Zen Browser",
            detail: "The logo, colours and Space gradients follow Zen’s source code, which is published under the Mozilla Public License 2.0. Zen’s names and logo belong to the Zen team."
        ),
        Credit(
            name: "Arc Search",
            detail: "The layout of the bar, tab deck, page menu and search sheet follows Arc Search by The Browser Company."
        ),
        Credit(
            name: "EasyList, EasyPrivacy and EasyList Cookie List",
            detail: "Ad, tracker and cookie-banner rules by the EasyList authors, used under the Creative Commons Attribution-ShareAlike 3.0 licence. easylist.to"
        ),
        Credit(
            name: "AdGuard Mobile Ads filter and SafariConverterLib",
            detail: "Mobile ad rules, and the tool that turns all the lists into WebKit’s format when the app is built. Both GPL-3.0, by AdGuard."
        ),
        Credit(
            name: "Readability",
            detail: "The article finder behind the reader, the same one Firefox uses. Apache License 2.0, by Mozilla and Arc90."
        ),
        Credit(
            name: "Firefox Sync",
            detail: "Spaces are read from your Mozilla account, and tabs are sent to your computer, using Mozilla’s published sync protocol."
        ),
    ]

    var body: some View {
        List {
            RowGroup {
                ForEach(credits) { credit in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(credit.name)
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(ZenColor.textPrimary)
                        Text(credit.detail)
                            .font(.system(size: 14))
                            .foregroundStyle(ZenColor.textSecondary)
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .navigationTitle("Acknowledgements")
    }
}
