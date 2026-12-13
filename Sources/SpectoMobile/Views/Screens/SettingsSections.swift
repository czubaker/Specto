import SwiftUI

// MARK: - SponsorBlockSection

/// Which community-marked parts of videos Specto skips. What it skips in a song is YouTube
/// Music's own setting (`MusicSettingsScreen`).
struct SponsorBlockSection: View {
    @State private var settings = SettingsManager.shared

    var body: some View {
        @Bindable var settings = self.settings

        Section {
            // The kinds come in under the switch and leave the same way, not at once.
            Toggle(isOn: $settings.sponsorBlockEnabled.animation(.smooth(duration: 0.3))) {
                Text(verbatim: "SponsorBlock")
            }
            if settings.sponsorBlockEnabled {
                ForEach(SponsorBlockSegment.Category.allCases, id: \.self) { category in
                    Toggle(isOn: Binding(
                        get: { settings.sponsorBlockCategories.contains(category) },
                        set: { isOn in
                            if isOn {
                                settings.sponsorBlockCategories.insert(category)
                            } else {
                                settings.sponsorBlockCategories.remove(category)
                            }
                        }
                    )) {
                        Label {
                            Text(category.title)
                        } icon: {
                            Circle()
                                .fill(category.color)
                                .frame(width: 10, height: 10)
                        }
                    }
                }
            }
        } header: {
            Text(String(localized: "Skipped Parts of Videos"))
        } footer: {
            Text(String(localized: "The parts are marked by SponsorBlock's community. Specto asks for them in a way that doesn't tell SponsorBlock which video you are watching."))
        }
        .onChange(of: settings.sponsorBlockEnabled) { _, _ in
            SponsorBlockController.shared.reload()
        }
        .onChange(of: settings.sponsorBlockCategories) { _, _ in
            SponsorBlockController.shared.reload()
        }
    }
}

// MARK: - ImageCacheSection

/// Storage: how much the covers and thumbnails kept on the device take, and a button that
/// lets go of them. The Mac's row.
struct ImageCacheSection: View {
    @State private var size: String = .init(localized: "Calculating...")
    @State private var isClearing = false

    var body: some View {
        Section(String(localized: "Storage")) {
            LabeledContent {
                Button(self.isClearing ? String(localized: "Clearing...") : String(localized: "Clear Cache")) {
                    Task { await self.clear() }
                }
                .buttonStyle(.borderless)
                .disabled(self.isClearing)
            } label: {
                Text(String(localized: "Image Cache"))
                Text(self.size)
                    .contentTransition(.numericText())
            }
        }
        .task {
            await self.measure()
        }
    }

    private func measure() async {
        let bytes = await ImageCache.shared.diskCacheSize()
        withAnimation(.smooth(duration: 0.3)) {
            self.size = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        }
    }

    private func clear() async {
        guard !self.isClearing else { return }
        self.isClearing = true
        defer { self.isClearing = false }
        await ImageCache.shared.clearAllCaches()
        await self.measure()
    }
}

// MARK: - DockSection

/// What the tab bar's two places between Home and Search hold.
struct DockSection: View {
    @State private var settings = SettingsManager.shared

    var body: some View {
        Section {
            self.picker(String(localized: "Second Tab"), place: 0)
            self.picker(String(localized: "Third Tab"), place: 1)
        } header: {
            Text(String(localized: "Tab Bar"))
        } footer: {
            Text(String(localized: "Home and Search are always in the tab bar."))
        }
    }

    private func picker(_ title: String, place: Int) -> some View {
        Picker(title, selection: Binding(
            get: { self.settings.dockItems[place] },
            set: { item in
                var items = self.settings.dockItems
                // Picked what the other place holds: the two change places.
                if items[1 - place] == item {
                    items[1 - place] = items[place]
                }
                items[place] = item
                self.settings.dockItems = items
            }
        )) {
            ForEach(DockItem.allCases) { item in
                Label(item.title, systemImage: item.systemImage).tag(item)
            }
        }
    }
}

// MARK: - AddonsSection

/// The ad blocker add-on for YouTube's web player: installed from its project's own release, and
/// turned on only after its access was reviewed, as on the Mac. The review itself is presented
/// by the screen (`View.adBlockerSetup`), not from these rows.
struct AddonsSection: View {
    let setup: AdBlockerSetup

    @State private var installer = AddonInstaller.shared
    @AppStorage(AddonInstaller.automaticUpdatesKey) private var updatesAutomatically = true

    /// SponsorBlock is built into the mobile app, so only the ad blocker is offered as an add-on.
    private var addon: Addon {
        self.setup.addon
    }

    var body: some View {
        Section {
            HStack(spacing: 12) {
                Image(systemName: self.addon.systemImage)
                    .font(.title3)
                    .foregroundStyle(.tint)
                    .frame(width: 30)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(self.addon.name)
                    Text(self.status)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let pending = self.setup.installed?.pendingUpdate {
                        Text(pending.statusText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                if self.setup.isBusy {
                    ProgressView()
                } else if self.setup.installed == nil {
                    Button(String(localized: "Install")) {
                        Task { await self.setup.install() }
                    }
                    .buttonStyle(.borderless)
                }
            }
            if let installed = self.setup.installed, self.installer.phases[self.addon] == nil {
                if !installed.isEnabled {
                    Button(String(localized: "Review")) {
                        Task { await self.setup.install() }
                    }
                    .disabled(self.setup.isBusy)
                }
                if installed.pendingUpdate?.needsReview == true {
                    Button(String(localized: "Review Update")) {
                        Task { await self.setup.reviewUpdate() }
                    }
                    .disabled(self.setup.isBusy)
                }
                Button(String(localized: "Remove"), role: .destructive) {
                    Task { await self.setup.remove() }
                }
                .disabled(self.setup.isBusy)
            }
        } header: {
            Text(String(localized: "Ad Blocking"))
        } footer: {
            Text(self.addon.summary)
        }
        if self.setup.installed != nil {
            Section {
                Toggle(String(localized: "Update Automatically"), isOn: self.$updatesAutomatically)
            } footer: {
                Text(String(localized: "Once a day Specto asks GitHub for a new release and downloads it. It replaces the installed one the next time Specto opens."))
            }
        }
    }

    private var status: String {
        if let phase = self.installer.phases[self.addon] {
            return phase == .downloading ? String(localized: "Downloading…") : String(localized: "Installing…")
        }
        guard let installed = self.setup.installed else { return String(localized: "Not Installed") }
        let state = installed.isEnabled ? String(localized: "Enabled") : String(localized: "Review Required")
        return [state, installed.version].compactMap(\.self).joined(separator: " · ")
    }
}

// MARK: - AddonReviewSheet

/// What an add-on will be able to do, shown before it is turned on.
struct AddonReviewSheet: View {
    @Environment(\.dismiss) private var dismiss

    let review: ExtensionPermissionReview
    let approve: () async -> Void

    @State private var isApproving = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if !self.review.permissions.websitePatterns.isEmpty {
                        let sites = self.review.permissions.websitePatterns.map(ExtensionPermissions.websiteName(for:))
                        self.row(
                            symbol: "globe",
                            title: String(localized: "Read and change webpages"),
                            detail: Array(Set(sites)).sorted().joined(separator: ", ")
                        )
                    }
                    ForEach(self.descriptions, id: \.title) { description in
                        self.row(symbol: description.symbol, title: description.title, detail: description.detail)
                    }
                } header: {
                    Text(String(localized: "When turned on, it can:"))
                } footer: {
                    Text(self.review.permissions.requestsPageAccess
                        ? String(localized: "It could read and share information shown while you’re signed in. Only turn it on if you trust it.")
                        : String(localized: "An extension can share the information it can access. Only turn it on if you trust it."))
                }
                Section(String(localized: "Technical details")) {
                    Text(self.review.permissions.permissions.joined(separator: ", "))
                        .font(.footnote.monospaced())
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle(self.review.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Cancel")) {
                        self.dismiss()
                    }
                    .disabled(self.isApproving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Turn On")) {
                        self.isApproving = true
                        Task {
                            await self.approve()
                            self.isApproving = false
                        }
                    }
                    .disabled(self.isApproving)
                }
            }
            .interactiveDismissDisabled(self.isApproving)
        }
    }

    private var descriptions: [ExtensionAccessDescription] {
        let permissions = self.review.permissions.permissions
        let named = (permissions.contains("cookies") ? ["cookies"] : []) + ExtensionPermissions.describedPermissions(in: permissions)
        var seen = Set<String>()
        return named.compactMap(ExtensionPermissions.accessDescription(for:)).filter { seen.insert($0.title).inserted }
    }

    private func row(symbol: String, title: String, detail: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: symbol)
                .foregroundStyle(.tint)
        }
    }
}
