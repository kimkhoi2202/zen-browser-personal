import SwiftUI
import ZenDesign
import ZenSync

/// The desktop sidebar on a phone: swipe between Spaces, each in its own colours, with its
/// Essentials on top and pinned tabs below. The Space left showing tints the rest of the app.
struct SpacesScreen: View {
    @Environment(AppModel.self) private var model

    @State private var isSigningIn = false
    @State private var position = ScrollPosition(idType: String.self)
    @State private var page: String?
    @State private var prompt: SpacesPrompt?
    @State private var promptText = ""
    @State private var promptTitle = ""
    @Namespace private var switcher

    private static let devicesPage = "other-devices"

    var body: some View {
        let account = model.account
        let spaces = model.spaces

        ZStack {
            SpaceBackdrop(gradient: backdrop)
                .id(page ?? "")
                .transition(.zen(.opacity))

            VStack(spacing: 0) {
                header
                if !account.isSignedIn {
                    SignedOutState { isSigningIn = true }
                } else if spaces.isEmpty, showsDevicesWithoutSpaces {
                    // No Spaces to show, but the tabs open on other devices sync all the same.
                    DevicesPage(devices: account.snapshot?.devices ?? [], spacesHint: NoSpacesState.explanation(for: account)) {
                        model.open($0)
                    }
                } else if spaces.isEmpty {
                    NoSpacesState(account: account) { isSigningIn = true }
                } else {
                    pager(spaces)
                        .overlay(alignment: .bottom) {
                            if let notice = account.spacesNotice {
                                SpacesNoticeBanner(notice: notice) { account.dismissSpacesNotice() }
                                    .padding(.bottom, 10)
                                    .transition(.zen(.opacity.combined(with: .offset(y: 8))))
                                    .id(notice.id)
                            }
                        }
                    spaceSwitcher(spaces)
                }
            }
        }
        .modifier(SpacesPrompts(prompt: $prompt, text: $promptText, secondText: $promptTitle) { model.account.edit($0) })
        // The colours change because the page did: both are on screen, so ease in and out.
        .zenAnimation(ZenMotion.move(), value: page)
        .sheet(isPresented: $isSigningIn) { SignInSheet() }
        // The account is read while this view is open, and at no other time.
        .task { await account.syncIfStale(after: 30) }
        .onAppear {
            let start = model.currentSpace?.id
            page = start
            if let start { position.scrollTo(id: start) }
        }
    }

    private var backdrop: ZenGradient {
        guard let page, let space = model.spaces.first(where: { $0.id == page }) else { return model.gradient }
        return ZenGradient(space.theme)
    }

    /// Signed in and synced, with tabs from other devices to show even though no Spaces came.
    private var showsDevicesWithoutSpaces: Bool {
        let account = model.account
        guard !account.needsSignInAgain, account.syncError == nil, let snapshot = account.snapshot else { return false }
        return snapshot.devices.contains { !$0.tabs.isEmpty }
    }

    private var title: String {
        if page == Self.devicesPage { return "Other devices" }
        if model.spaces.isEmpty, model.account.isSignedIn, showsDevicesWithoutSpaces { return "Other devices" }
        return model.spaces.first { $0.id == page }?.name ?? "Spaces"
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(ZenColor.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .accessibilityAddTraits(.isHeader)
                    .contentShape(Rectangle())
                    .contextMenu {
                        if let space = model.spaces.first(where: { $0.id == page }), let editing = editing(for: space) {
                            SpaceMenu(space: space, editing: editing)
                        }
                    }
                if let syncLine {
                    syncLine
                        .font(.footnote)
                        .foregroundStyle(ZenColor.textSecondary)
                        .lineLimit(1)
                        .contentTransition(.opacity)
                }
            }
            Spacer(minLength: 8)

            if model.account.isSignedIn {
                Button {
                    Task { await model.account.sync() }
                } label: {
                    ZStack {
                        if model.account.isSyncing {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 15, weight: .semibold))
                        }
                    }
                    .frame(width: 40, height: 40)
                    .hitTarget()
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: Circle())
                .disabled(model.account.isSyncing)
                .accessibilityLabel(model.account.isSyncing ? "Syncing" : "Sync now")
            }

            Button {
                model.sheet = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 40, height: 40)
                    .hitTarget()
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: Circle())
            .accessibilityLabel("Close")
        }
        .foregroundStyle(ZenColor.textPrimary)
        .padding(.leading, 20)
        .padding(.trailing, 12)
        .padding(.top, 18)
        .padding(.bottom, 6)
    }

    /// When the account was last read, under the title, so it costs no room in the list.
    private var syncLine: Text? {
        let account = model.account
        guard account.isSignedIn, !model.spaces.isEmpty else { return nil }
        if account.isSavingEdits { return Text("Saving changes…") }
        if account.isSyncing { return Text("Syncing…") }
        if account.pendingEditCount > 0 {
            return Text(account.pendingEditCount == 1 ? "1 change waiting to sync" : "\(account.pendingEditCount) changes waiting to sync")
        }
        guard let fetchedAt = account.snapshot?.fetchedAt else { return nil }
        return Text("Synced \(Text(fetchedAt, style: .relative)) ago")
    }

    // MARK: Pages

    private func pager(_ spaces: [ZenSpace]) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(spaces) { space in
                    SpacePage(space: space, fetchedAt: model.account.snapshot?.fetchedAt) { model.open($0) }
                        .environment(\.spaceEditing, editing(for: space))
                        .containerRelativeFrame(.horizontal)
                }
                DevicesPage(devices: model.account.snapshot?.devices ?? []) { model.open($0) }
                    .containerRelativeFrame(.horizontal)
                    .id(Self.devicesPage)
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition($position)
        .scrollIndicators(.hidden)
        // Rows fade out under the header instead of being cut off at a hard edge.
        .mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                    .frame(height: 12)
                Color.black
            }
        }
        .onChange(of: position.viewID(type: String.self)) { _, visible in
            guard let visible, visible != page else { return }
            page = visible
            ZenHaptics.select()
            if visible != Self.devicesPage { model.settings.currentSpaceID = visible }
        }
    }

    /// What the rows of `space` may change, or nil while the account cannot be edited.
    private func editing(for space: ZenSpace) -> SpaceEditing? {
        guard model.account.canEditSpaces else { return nil }
        return SpaceEditing(
            space: space,
            spaces: model.spaces,
            send: { model.account.edit($0) },
            ask: { next in
                switch next {
                case .renameSpace(_, let current), .renameTab(_, let current), .renameFolder(_, let current):
                    promptText = current
                default:
                    promptText = ""
                }
                promptTitle = ""
                prompt = next
            }
        )
    }

    /// One mark per Space, like the row at the foot of Zen's sidebar.
    private func spaceSwitcher(_ spaces: [ZenSpace]) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 4) {
                ForEach(spaces) { space in
                    switcherButton(id: space.id, label: space.name) {
                        if let emoji = space.emoji {
                            Text(emoji).font(.system(size: 18))
                        } else {
                            Text(space.name.prefix(1).uppercased())
                                .font(.system(size: 15, weight: .semibold, design: .rounded))
                        }
                    }
                }
                switcherButton(id: Self.devicesPage, label: "Other devices") {
                    Image(systemName: "laptopcomputer.and.iphone").font(.system(size: 14, weight: .medium))
                }
            }
            .padding(.horizontal, 16)
            .frame(minWidth: 0, maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: 56)
    }

    private func switcherButton(id: String, label: String, @ViewBuilder mark: () -> some View) -> some View {
        let isCurrent = page == id
        return Button {
            guard page != id else { return }
            page = id
            if id != Self.devicesPage { model.settings.currentSpaceID = id }
            zenAnimate(ZenMotion.move()) { position.scrollTo(id: id) }
        } label: {
            mark()
                .foregroundStyle(isCurrent ? ZenColor.textPrimary : ZenColor.textSecondary)
                .frame(width: 44, height: 40)
                .background {
                    if isCurrent {
                        // One highlight that slides between marks, instead of two that blink.
                        Capsule().fill(ZenColor.fillStrong).matchedGeometryEffect(id: "current", in: switcher)
                    }
                }
                .hitTarget()
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}

// MARK: - One Space

private struct SpacePage: View {
    let space: ZenSpace
    let fetchedAt: Date?
    let onOpen: (URL) -> Void

    var body: some View {
        // Laid out the way Zen draws its sidebar: Essentials as tiles, then pinned tabs and the
        // open tabs straight on the Space's colours, split by a hairline instead of headings.
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if space.essentials.isEmpty, space.pinned.isEmpty, space.tabs.isEmpty {
                    emptyState
                } else {
                    if !space.essentials.isEmpty {
                        EssentialsGrid(tabs: space.essentials) { onOpen($0.url) }
                            .padding(.horizontal, 6)
                            .padding(.bottom, 12)
                    }
                    PinnedList(items: space.pinned, parentID: space.id) { onOpen($0.url) }
                    if !space.tabs.isEmpty {
                        if !space.pinned.isEmpty || !space.essentials.isEmpty {
                            TabsSeparator(count: space.tabs.flatMap(\.allTabs).count)
                        }
                        PinnedList(items: space.tabs, parentID: space.id, reorders: false) { onOpen($0.url) }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Nothing pinned here yet")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(ZenColor.textPrimary)
            Text("Pin a tab in \(space.name) on your computer, or touch and hold the Space’s name above to add one here.")
                .font(.subheadline)
                .foregroundStyle(ZenColor.textSecondary)
        }
        .padding(.top, 8)
        .padding(.horizontal, 10)
    }

}

// MARK: - Other devices

private struct DevicesPage: View {
    let devices: [RemoteDevice]
    /// Why there are no Spaces beside this page, when it is the only one.
    var spacesHint: String?
    let onOpen: (URL) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if let spacesHint {
                    SpacesHint(text: spacesHint)
                }
                if devices.allSatisfy(\.tabs.isEmpty) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("No tabs from other devices")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(ZenColor.textPrimary)
                        Text("Tabs open in Zen or Firefox on your other devices appear here once those devices sync.")
                            .font(.subheadline)
                            .foregroundStyle(ZenColor.textSecondary)
                    }
                    .padding(.top, 8)
                    .padding(.horizontal, 10)
                } else {
                    ForEach(devices.filter { !$0.tabs.isEmpty }) { device in
                        DeviceSection(device: device, onOpen: onOpen)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.top, 10)
            .padding(.bottom, 24)
        }
    }
}

/// A note above the other devices' tabs saying why no Spaces are here, and how to get them.
private struct SpacesHint: View {
    @Environment(AppModel.self) private var model
    let text: String

    var body: some View {
        let account = model.account

        VStack(alignment: .leading, spacing: 6) {
            Text("Spaces aren’t syncing yet")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(ZenColor.textPrimary)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(ZenColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                Task { await account.sync() }
            } label: {
                HStack(spacing: 8) {
                    if account.isSyncing { ProgressView().controlSize(.small) }
                    Text(account.isSyncing ? "Checking…" : "Check again")
                        .font(.system(size: 15, weight: .semibold))
                }
                .foregroundStyle(ZenColor.textPrimary)
                .padding(.horizontal, 14)
                .frame(height: 36)
                .background(Capsule().fill(ZenColor.fillStrong))
                .hitTarget()
            }
            .buttonStyle(.pressable)
            .disabled(account.isSyncing)
            .padding(.top, 6)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(ZenColor.fill))
    }
}

private struct DeviceSection: View {
    let device: RemoteDevice
    let onOpen: (URL) -> Void
    @State private var showsAll = false

    private let preview = 6

    var body: some View {
        let tabs = showsAll ? device.tabs : Array(device.tabs.prefix(preview))
        VStack(alignment: .leading, spacing: 4) {
            SectionLabel(device.name)
                .padding(.leading, 6)
            VStack(spacing: 0) {
                ForEach(tabs) { tab in
                    Button {
                        onOpen(tab.url)
                    } label: {
                        SidebarRowLabel(url: tab.url, title: tab.title.isEmpty ? (tab.url.host ?? tab.url.absoluteString) : tab.title)
                    }
                    .buttonStyle(RowButtonStyle(cornerRadius: SidebarRowLabel.radius))
                }
                if device.tabs.count > preview, !showsAll {
                    Button {
                        zenAnimate(ZenMotion.move()) { showsAll = true }
                    } label: {
                        Text("Show all \(device.tabs.count) tabs")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(ZenColor.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                            .frame(height: SidebarRowLabel.height)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(RowButtonStyle(cornerRadius: SidebarRowLabel.radius))
                }
            }
        }
    }
}

// MARK: - Before there is anything to show

private struct SignedOutState: View {
    let signIn: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Spacer()
            Text("Experience Zen on your phone")
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(ZenColor.textPrimary)
            Text("Zen syncs through a Mozilla account. Sign in with the one you use on your computer and your Spaces, Essentials and pinned tabs appear here.")
                .font(.body)
                .foregroundStyle(ZenColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Sign in with Mozilla account", action: signIn)
                .buttonStyle(.primaryWide)
                .padding(.top, 14)
            Spacer()
            Spacer()
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

/// Signed in, but no Spaces came down. Says which of the three reasons applies and what fixes it.
private struct NoSpacesState: View {
    let account: AccountStore
    let signIn: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Spacer()
            Text(headline)
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(ZenColor.textPrimary)
            Text(explanation)
                .font(.body)
                .foregroundStyle(ZenColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                if account.needsSignInAgain {
                    signIn()
                } else {
                    Task { await account.sync() }
                }
            } label: {
                HStack(spacing: 10) {
                    if account.isSyncing { ProgressView().tint(ZenColor.onButton) }
                    Text(account.needsSignInAgain ? "Sign in again" : account.isSyncing ? "Checking…" : "Check again")
                }
            }
            .buttonStyle(.primaryWide)
            .disabled(account.isSyncing)
            .padding(.top, 14)
            Spacer()
            Spacer()
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var headline: String {
        if account.needsSignInAgain { return "Sign in again to keep syncing" }
        if account.syncError != nil { return "Sync didn’t finish" }
        if account.snapshot == nil { return "Fetching your Spaces…" }
        if account.snapshot?.hasSpacesCollection == false { return "Spaces sync is off on your computer" }
        return "No Spaces came through yet"
    }

    private var explanation: String { Self.explanation(for: account) }

    static func explanation(for account: AccountStore) -> String {
        if account.needsSignInAgain {
            return "Your Mozilla account sign-in expired, which happens after a password change or when this device is removed from the account."
        }
        if let error = account.syncError { return error }
        if account.snapshot == nil { return "This takes a few seconds the first time." }
        if account.snapshot?.hasSpacesCollection == false {
            // Zen ships with this off except in Twilight builds; older settings call it Workspaces.
            return "In Zen on your computer, open Settings, then Sync, and turn on Spaces (older versions list it as Workspaces under what to sync). Zen keeps it off until you do, and it needs Zen 1.22b or newer. Let the computer sync once, then check again."
        }
        return "Your account has Spaces sync on, but no Spaces have been uploaded. Let Zen on your computer finish a sync, then check again."
    }
}

// MARK: - Questions before an edit

/// The alerts, icon picker and confirmation the Spaces view asks with before an edit.
private struct SpacesPrompts: ViewModifier {
    @Binding var prompt: SpacesPrompt?
    @Binding var text: String
    /// The title of a new tab.
    @Binding var secondText: String
    let send: (SpacesEdit) -> Void

    func body(content: Content) -> some View {
        content
            .alert(alertTitle, isPresented: isAsking(\.isTextPrompt), presenting: prompt) { current in
                switch current {
                case .newTab:
                    TextField("Address", text: $text)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Title (optional)", text: $secondText)
                default:
                    TextField("Name", text: $text)
                }
                Button("Cancel", role: .cancel) {}
                Button(confirmLabel(current)) { submit(current) }
            } message: { current in
                if case .renameTab = current {
                    Text("Leave it empty to show the page title.")
                }
            }
            .confirmationDialog(deleteTitle, isPresented: isAsking(\.isDeletePrompt), titleVisibility: .visible, presenting: prompt) { current in
                if case .deleteFolder(let id, _, let count) = current {
                    Button(count == 1 ? "Delete Folder and 1 Tab" : "Delete Folder and \(count) Tabs", role: .destructive) {
                        send(.deleteFolder(folderID: id, keepContents: false))
                    }
                    Button("Remove Folder, Keep Tabs") {
                        send(.deleteFolder(folderID: id, keepContents: true))
                    }
                }
            } message: { _ in
                Text("The tabs close on your computer too.")
            }
            .sheet(isPresented: isAsking(\.isIconPrompt)) {
                if case .icon(let spaceID, let current) = prompt {
                    SpaceIconPicker(current: current) { send(.setSpaceIcon(spaceID: spaceID, icon: $0)) }
                }
            }
    }

    private func isAsking(_ kind: KeyPath<SpacesPrompt, Bool>) -> Binding<Bool> {
        Binding(
            get: { prompt?[keyPath: kind] ?? false },
            set: { if !$0 { prompt = nil } }
        )
    }

    private var alertTitle: String {
        switch prompt {
        case .renameSpace: "Rename Space"
        case .renameTab: "Rename Tab"
        case .renameFolder: "Rename Folder"
        case .newTab(_, let folderID): folderID == nil ? "New Pinned Tab" : "New Pinned Tab in Folder"
        case .newFolder: "New Folder"
        default: ""
        }
    }

    private var deleteTitle: String {
        if case .deleteFolder(_, let name, _) = prompt { return "Delete “\(name.isEmpty ? "Folder" : name)”?" }
        return ""
    }

    private func confirmLabel(_ prompt: SpacesPrompt) -> String {
        switch prompt {
        case .newTab, .newFolder: "Add"
        default: "Rename"
        }
    }

    private func submit(_ prompt: SpacesPrompt) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch prompt {
        case .renameSpace(let id, let current):
            if !value.isEmpty, value != current { send(.renameSpace(spaceID: id, name: value)) }
        case .renameTab(let id, let current):
            if value != current { send(.renameTab(tabID: id, label: value.isEmpty ? nil : value)) }
        case .renameFolder(let id, let current):
            if !value.isEmpty, value != current { send(.renameFolder(folderID: id, name: value)) }
        case .newFolder(let spaceID):
            send(.createFolder(folderID: SpacesEdit.newFolderID(), name: value.isEmpty ? "New Folder" : value, spaceID: spaceID))
        case .newTab(let spaceID, let folderID):
            guard let url = Self.webAddress(value) else { return }
            let title = secondText.trimmingCharacters(in: .whitespacesAndNewlines)
            send(.createPinnedTab(
                tabID: SpacesEdit.newTabID(),
                url: url.absoluteString,
                title: title.isEmpty ? (url.host ?? url.absoluteString) : title,
                spaceID: spaceID,
                folderID: folderID
            ))
        case .icon, .deleteFolder:
            break
        }
    }

    /// What was typed, as a web address: `example.com` becomes `https://example.com`.
    static func webAddress(_ text: String) -> URL? {
        guard !text.isEmpty, !text.contains(" ") else { return nil }
        let candidate = text.contains("://") ? text : "https://\(text)"
        guard let url = URL(string: candidate), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", let host = url.host, host.contains(".")
        else { return nil }
        return url
    }
}

private extension SpacesPrompt {
    var isTextPrompt: Bool {
        switch self {
        case .renameSpace, .renameTab, .renameFolder, .newTab, .newFolder: true
        case .icon, .deleteFolder: false
        }
    }

    var isDeletePrompt: Bool {
        if case .deleteFolder = self { return true }
        return false
    }

    var isIconPrompt: Bool {
        if case .icon = self { return true }
        return false
    }
}
