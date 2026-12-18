//
//  ContentView.swift
//  SFTP-Browser
//
//  Created by George Babichev on 1/18/26.
//

import SwiftUI

@MainActor
private enum WindowRegistry {
    static var openCount = 0
}

struct ContentView: View {
    @EnvironmentObject private var aboutController: AboutOverlayController
    @StateObject private var viewModel = AppViewModel()
    @AppStorage("connection.host") private var storedHost = ""
    @AppStorage("connection.port") private var storedPort = 22
    @AppStorage("connection.username") private var storedUsername = ""
    @AppStorage("connection.remotePath") private var storedRemotePath = "/"

    @State private var profiles: [ConnectionProfile] = []
    @State private var selectedProfileID: ConnectionProfile.ID?
    @State private var isProfilesPresented = false
    @State private var isTrustedHostsPresented = false
    @State private var isPasswordVisible = false

    private let profileStore = ConnectionProfileStore()
    private let knownHostStore = KnownHostStore()

    var body: some View {
        VStack(spacing: 0) {
            connectionPanel
                .padding([.horizontal, .top], 16)
                .padding(.bottom, 12)
            browserPanel
                .padding(.horizontal, 16)
            Spacer(minLength: 0)
            footer
        }
        .frame(minWidth: 720, minHeight: 520)
        .navigationTitle(windowTitle)
        .background(
            WindowCloseGuard {
                viewModel.confirmInterruptingActivity(continueTitle: "Close Window")
            }
        )
        .focusedSceneValue(\.sftpBrowserCommandContext, commandContext)
        .overlay {
            if viewModel.isBusyOverlayVisible || viewModel.isTransferOverlayVisible {
                busyOverlay
            }
        }
        .overlay {
            if aboutController.isPresented {
                AboutOverlayView(isPresented: $aboutController.isPresented)
            }
        }
        .toolbar {
            ToolbarItemGroup {
                connectionMenu
            }

            ToolbarItemGroup {
                Button {
                    viewModel.upload()
                } label: {
                    Label("Upload", systemImage: "square.and.arrow.up")
                }
                .disabled(!viewModel.isConnected || viewModel.isBusy)

                Button {
                    viewModel.download()
                } label: {
                    Label("Download", systemImage: "square.and.arrow.down")
                }
                .disabled(!viewModel.isConnected || viewModel.isBusy || !viewModel.canDownloadSelection)
            }
        }
        .sheet(isPresented: $isProfilesPresented) {
            ConnectionProfilesView(
                profiles: profiles,
                canSaveProfile: viewModel.canConnect,
                canUseProfile: !viewModel.isConnected && !viewModel.isBusy,
                onSave: {
                    saveCurrentProfile()
                },
                onUse: { profile in
                    apply(profile)
                    isProfilesPresented = false
                },
                onDelete: { profile in
                    delete(profile)
                },
                onUpdate: { profile, password in
                    update(profile, password: password)
                },
                onClose: {
                    isProfilesPresented = false
                }
            )
        }
        .sheet(isPresented: $isTrustedHostsPresented) {
            TrustedHostsView(
                store: knownHostStore,
                onClose: {
                    isTrustedHostsPresented = false
                }
            )
        }
        .onAppear {
            // Only the first window restores the last-used connection; extra windows start fresh.
            if WindowRegistry.openCount == 0 {
                restoreStoredConnection()
            } else {
                reloadProfiles()
            }
            WindowRegistry.openCount += 1
        }
        .onDisappear {
            WindowRegistry.openCount = max(0, WindowRegistry.openCount - 1)
            viewModel.shutdown()
        }
        .onChange(of: viewModel.host) { _, host in
            storedHost = host
            selectedProfileID = matchingProfileID()
        }
        .onChange(of: viewModel.port) { _, port in
            storedPort = port
            selectedProfileID = matchingProfileID()
        }
        .onChange(of: viewModel.username) { _, username in
            storedUsername = username
            selectedProfileID = matchingProfileID()
        }
        .onChange(of: viewModel.remotePath) { _, remotePath in
            storedRemotePath = remotePath
        }
    }

    private var windowTitle: String {
        guard viewModel.isConnected else {
            return "SFTP Browser"
        }
        let host = viewModel.host.trimmingCharacters(in: .whitespacesAndNewlines)
        let user = viewModel.username.trimmingCharacters(in: .whitespacesAndNewlines)
        if let profile = matchingProfile(host: host, port: viewModel.port, username: user),
           !profile.name.isEmpty {
            return profile.name
        }
        return user.isEmpty ? host : "\(user)@\(host)"
    }

    private var commandContext: SFTPBrowserCommandContext {
        let canUseRemoteActions = viewModel.isConnected && !viewModel.isBusy
        return SFTPBrowserCommandContext(
            canRefresh: canUseRemoteActions,
            canCreateFolder: canUseRemoteActions,
            canUpload: canUseRemoteActions,
            canDownload: canUseRemoteActions && viewModel.canDownloadSelection,
            canDelete: canUseRemoteActions && viewModel.canDeleteSelection,
            canOpenSelectedFolder: canUseRemoteActions && viewModel.canOpenSelectedFolder,
            canGoUp: canUseRemoteActions && viewModel.canGoUp,
            canCleanDSStoreFiles: viewModel.canCleanDSStoreFiles,
            refresh: {
                viewModel.refresh()
            },
            newFolder: {
                viewModel.createFolder()
            },
            upload: {
                viewModel.upload()
            },
            download: {
                viewModel.download()
            },
            deleteSelection: {
                viewModel.deleteSelection()
            },
            openSelectedFolder: {
                viewModel.openSelectedFolder()
            },
            goUp: {
                viewModel.goUp()
            },
            cleanDSStoreFiles: {
                viewModel.cleanDSStoreFiles()
            }
        )
    }

    private var busyOverlay: some View {
        let activeTransferJob = viewModel.activeTransferJob
        let isTransferOverlay = activeTransferJob != nil
        let progress = activeTransferJob?.progress ?? viewModel.transferProgress
        let message = activeTransferJob?.title ?? viewModel.busyMessage
        let progressText = activeTransferJob?.progressText ?? viewModel.transferProgressText

        return ZStack {
            Color.black.opacity(0.08)
            VStack(spacing: 14) {
                if let progress {
                    ProgressView(value: progress)
                        .frame(width: 240)
                } else {
                    ProgressView()
                        .controlSize(.large)
                }
                Text(message)
                    .font(.headline)
                if !progressText.isEmpty {
                    Text(progressText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if !isTransferOverlay {
                    Text(overlayDetailText())
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if activeTransferJob != nil {
                    Button(role: .cancel) {
                        viewModel.cancelActiveTransfer()
                    } label: {
                        Label("Cancel", systemImage: "xmark.circle")
                    }
                    .keyboardShortcut(.cancelAction)
                    .disabled(viewModel.isCancellingTransfer)
                } else if viewModel.canCancelBusyOperation {
                    Button(role: .cancel) {
                        viewModel.cancelBusyOperation()
                    } label: {
                        Label("Cancel", systemImage: "xmark.circle")
                    }
                    .keyboardShortcut(.cancelAction)
                    .disabled(viewModel.isCancellingBusyOperation)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
            .shadow(radius: 12, y: 4)
        }
        .ignoresSafeArea()
    }

    private func overlayDetailText() -> String {
        if viewModel.canCancelBusyOperation {
            return "You can cancel this operation if it is taking too long."
        }
        return "Please wait until the current operation finishes."
    }

    private var connectionMenu: some View {
        Menu {
            if profiles.isEmpty {
                Text("No Profiles")
            } else {
                ForEach(profiles) { profile in
                    Button {
                        connect(using: profile)
                    } label: {
                        Label(profile.displayName, systemImage: "person.crop.rectangle")
                    }
                    .disabled(viewModel.isBusy && !viewModel.canCancelBusyOperation)
                }
            }

            Divider()

            Button {
                isProfilesPresented = true
            } label: {
                Label("Manage Profiles", systemImage: "person.crop.rectangle.stack")
            }

            Button {
                isTrustedHostsPresented = true
            } label: {
                Label("Trusted Hosts", systemImage: "shield")
            }
        } label: {
            Label(
                viewModel.isConnected ? "Disconnect" : "Connect",
                systemImage: viewModel.isConnected ? "bolt.slash" : "bolt"
            )
        } primaryAction: {
            if viewModel.isConnected {
                if viewModel.confirmInterruptingActivity(continueTitle: "Disconnect") {
                    viewModel.disconnect()
                }
            } else if viewModel.canConnect {
                connectCurrentConnection()
            }
        }
        .help(viewModel.isConnected ? "Disconnect" : "Connect (click arrow for saved profiles)")
        // Toolbar menus cache their items; rebuild when anything that affects enabled state changes,
        // otherwise entries can stay greyed out after disconnecting.
        .id(MenuIdentity(
            profiles: profiles,
            isConnected: viewModel.isConnected,
            isBusy: viewModel.isBusy,
            canCancelBusy: viewModel.canCancelBusyOperation
        ))
    }

    private var connectionPanel: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                TextField("Host", text: $viewModel.host)
                    .iconFieldStyle("network")
                    .frame(minWidth: 160)

                TextField("Port", value: $viewModel.port, format: .number)
                    .iconFieldStyle(nil)
                    .frame(width: 68)

                TextField("Username", text: $viewModel.username)
                    .iconFieldStyle("person")
                    .frame(minWidth: 130)

                Group {
                    if isPasswordVisible {
                        TextField("Password", text: $viewModel.password)
                    } else {
                        SecureField("Password", text: $viewModel.password)
                    }
                }
                .onSubmit {
                    if !viewModel.isConnected, viewModel.canConnect {
                        connectCurrentConnection()
                    }
                }
                .iconFieldStyle("lock") {
                    Button {
                        isPasswordVisible.toggle()
                    } label: {
                        Image(systemName: isPasswordVisible ? "eye.slash" : "eye")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help(isPasswordVisible ? "Hide Password" : "Show Password")
                    .accessibilityLabel(isPasswordVisible ? "Hide Password" : "Show Password")
                }
                .frame(minWidth: 150)
            }
            .controlSize(.small)

            HStack(spacing: 8) {
                TextField("Remote Path", text: $viewModel.remotePath)
                    .controlSize(.regular)
                    .iconFieldStyle("folder")
                    .onSubmit {
                        submitRemotePath()
                    }
                    .frame(maxWidth: .infinity)

                Button {
                    viewModel.goUp()
                } label: {
                    Label("Parent Folder", systemImage: "arrow.up")
                }
                .labelStyle(.iconOnly)
                .help("Parent Folder")
                .disabled(!viewModel.isConnected || viewModel.isBusy)

                Button {
                    viewModel.refresh()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .labelStyle(.iconOnly)
                .help("Refresh")
                .disabled(!viewModel.isConnected || viewModel.isBusy)

                Button {
                    viewModel.createFolder()
                } label: {
                    Label("New Folder", systemImage: "folder.badge.plus")
                }
                .labelStyle(.iconOnly)
                .help("New Folder")
                .disabled(!viewModel.isConnected || viewModel.isBusy)

                Button(role: .destructive) {
                    viewModel.deleteSelection()
                } label: {
                    Label("Delete", systemImage: "trash")
                }
                .labelStyle(.iconOnly)
                .help("Delete Selected Items")
                .disabled(!viewModel.isConnected || viewModel.isBusy || !viewModel.canDeleteSelection)
            }
            .controlSize(.small)
        }
    }

    private var browserPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            RemoteFileTableView(
                items: viewModel.items,
                selectedItemIDs: $viewModel.selectedItemIDs,
                focusRequestID: viewModel.fileListFocusRequestID,
                actionsEnabled: viewModel.isConnected && !viewModel.isBusy,
                onOpen: { item in
                    viewModel.open(item)
                },
                onQuickLook: {
                    viewModel.quickLookSelection()
                },
                onRefresh: {
                    viewModel.refresh()
                },
                onDownloadSelection: {
                    viewModel.download()
                },
                onRename: { item in
                    viewModel.rename(item)
                },
                onDelete: { item in
                    viewModel.delete(item)
                },
                onDeleteSelection: {
                    viewModel.deleteSelection()
                },
                onCreateFolder: {
                    viewModel.createFolder()
                },
                onUpload: { urls in
                    viewModel.upload(urls)
                },
                makeFilePromiseWriter: { item in
                    viewModel.filePromiseWriter(for: item)
                }
            )
        }
    }

    private var footer: some View {
        VStack(spacing: 0) {
            Divider()
            if !viewModel.transferJobs.isEmpty {
                TransferQueueFooter(
                    jobs: viewModel.transferJobs,
                    summary: viewModel.transferQueueSummary,
                    hasFinishedTransfers: viewModel.hasFinishedTransfers,
                    onCancel: { id in
                        viewModel.cancelTransfer(id)
                    },
                    onClearFinished: {
                        viewModel.clearFinishedTransfers()
                    }
                )
                Divider()
            }
            HStack(spacing: 8) {
                if footerShowsActivity {
                    ProgressView()
                        .controlSize(.small)
                }
                Text(footerStatusText)
                    .font(.caption)
                    .foregroundColor(viewModel.errorMessage == nil ? Color.secondary : Color.red)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.bar)
        }
    }

    private var footerShowsActivity: Bool {
        viewModel.isBusyFeedbackVisible && viewModel.activeTransferJob == nil
    }

    private var footerStatusText: String {
        if viewModel.errorMessage != nil || viewModel.isBusyFeedbackVisible {
            return viewModel.statusText
        }
        if viewModel.isConnected {
            return "Connected to \(viewModel.username)@\(viewModel.host)"
        }
        return "Disconnected"
    }

    private func restoreStoredConnection() {
        reloadProfiles()
        viewModel.host = storedHost
        viewModel.port = storedPort
        viewModel.username = storedUsername
        viewModel.remotePath = storedRemotePath == "." ? "/" : storedRemotePath
        selectedProfileID = matchingProfileID()
    }

    private func apply(_ profile: ConnectionProfile) {
        viewModel.host = profile.host
        viewModel.port = profile.port
        viewModel.username = profile.username
        viewModel.remotePath = profile.remotePath == "." ? "/" : profile.remotePath
        selectedProfileID = profile.id
        viewModel.password = ""
        loadSavedPasswordForCurrentConnectionIfNeeded()
    }

    private func connect(using profile: ConnectionProfile) {
        // Picking a profile switches servers: drop any current session or cancellable operation first.
        if viewModel.isBusy, !viewModel.canCancelBusyOperation {
            return
        }
        guard viewModel.confirmInterruptingActivity(continueTitle: "Switch Server") else {
            return
        }
        if viewModel.isBusy {
            viewModel.cancelBusyOperation()
        }
        if viewModel.isConnected {
            viewModel.disconnect()
        }
        apply(profile)
        connectCurrentConnection()
    }

    private func saveCurrentProfile() {
        let host = viewModel.host.trimmingCharacters(in: .whitespacesAndNewlines)
        let username = viewModel.username.trimmingCharacters(in: .whitespacesAndNewlines)
        let remotePath = normalizedRemotePath(viewModel.remotePath)
        let existingProfile = matchingProfile(
            host: host,
            port: viewModel.port,
            username: username,
            remotePath: remotePath
        )

        guard let name = promptForProfileName(existingProfile: existingProfile) else {
            return
        }

        let now = Date()
        let profile = ConnectionProfile(
            id: existingProfile?.id ?? UUID(),
            name: name,
            host: host,
            port: viewModel.port,
            username: username,
            remotePath: remotePath,
            updatedAt: now
        )

        profileStore.save(profile)
        selectedProfileID = profile.id
        passwordStore(for: profile).savePassword(viewModel.password)
        reloadProfiles()
    }

    private func update(_ profile: ConnectionProfile, password: String?) {
        profileStore.save(profile)
        if let password {
            passwordStore(for: profile).savePassword(password)
        }
        reloadProfiles()
        selectedProfileID = matchingProfileID()
    }

    private func delete(_ profile: ConnectionProfile) {
        profileStore.delete(profile)
        passwordStore(for: profile).deletePassword()
        legacyPasswordStore(for: profile).deletePassword()
        if selectedProfileID == profile.id {
            selectedProfileID = nil
        }
        reloadProfiles()
    }

    private func reloadProfiles() {
        profiles = profileStore.profiles()
        if selectedProfileID != nil, profiles.first(where: { $0.id == selectedProfileID }) == nil {
            selectedProfileID = nil
        }
    }

    private func matchingProfileID() -> ConnectionProfile.ID? {
        matchingProfile(
            host: viewModel.host.trimmingCharacters(in: .whitespacesAndNewlines),
            port: viewModel.port,
            username: viewModel.username.trimmingCharacters(in: .whitespacesAndNewlines)
        )?.id
    }

    private func matchingProfile(host: String, port: Int, username: String) -> ConnectionProfile? {
        profiles.first { profile in
            profile.host.caseInsensitiveCompare(host) == .orderedSame
            && profile.port == port
            && profile.username == username
        }
    }

    private func matchingProfile(host: String, port: Int, username: String, remotePath: String) -> ConnectionProfile? {
        profiles.first { profile in
            profile.host.caseInsensitiveCompare(host) == .orderedSame
            && profile.port == port
            && profile.username == username
            && normalizedRemotePath(profile.remotePath) == remotePath
        }
    }

    private func promptForProfileName(existingProfile: ConnectionProfile?) -> String? {
        let alert = NSAlert()
        alert.messageText = "Save Connection Profile"
        alert.informativeText = "Enter a name for this connection profile."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")

        let defaultName = existingProfile?.name ?? "\(viewModel.username)@\(viewModel.host)"
        let textField = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        textField.stringValue = defaultName
        textField.selectText(nil)
        alert.accessoryView = textField

        guard alert.runModal() == .alertFirstButtonReturn else {
            return nil
        }

        let name = textField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? defaultName : name
    }

    private func submitRemotePath() {
        if !viewModel.isConnected, viewModel.canConnect {
            loadSavedPasswordForCurrentConnectionIfNeeded()
        }
        viewModel.submitRemotePath()
    }

    private func connectCurrentConnection() {
        loadSavedPasswordForCurrentConnectionIfNeeded()
        saveCurrentPasswordIfNeeded()
        viewModel.connect()
    }

    private func loadSavedPasswordForCurrentConnectionIfNeeded() {
        guard viewModel.password.isEmpty else {
            return
        }

        let savedPassword = loadCurrentPassword()
        if !savedPassword.isEmpty {
            viewModel.password = savedPassword
        }
    }

    private func saveCurrentPasswordIfNeeded() {
        guard !viewModel.password.isEmpty else {
            return
        }

        guard let profile = matchingProfile(
            host: viewModel.host.trimmingCharacters(in: .whitespacesAndNewlines),
            port: viewModel.port,
            username: viewModel.username.trimmingCharacters(in: .whitespacesAndNewlines)
        ) else {
            return
        }

        passwordStore(for: profile).savePassword(viewModel.password)
    }

    private func passwordStore(for profile: ConnectionProfile) -> KeychainPasswordStore {
        KeychainPasswordStore(account: "connection-profile-password:\(profile.id.uuidString)")
    }

    private func legacyPasswordStore(for profile: ConnectionProfile) -> KeychainPasswordStore {
        KeychainPasswordStore(account: legacyPasswordAccount(
            host: profile.host,
            port: profile.port,
            username: profile.username
        ))
    }

    private func loadCurrentPassword() -> String {
        guard let profile = matchingProfile(
            host: viewModel.host.trimmingCharacters(in: .whitespacesAndNewlines),
            port: viewModel.port,
            username: viewModel.username.trimmingCharacters(in: .whitespacesAndNewlines)
        ) else {
            return ""
        }

        let profilePasswordStore = passwordStore(for: profile)
        let profilePassword = profilePasswordStore.loadPassword()
        if !profilePassword.isEmpty {
            return profilePassword
        }

        let legacyPassword = legacyPasswordStore(for: profile).loadPassword()
        if !legacyPassword.isEmpty {
            profilePasswordStore.savePassword(legacyPassword)
            legacyPasswordStore(for: profile).deletePassword()
        }
        return legacyPassword
    }

    private func legacyPasswordAccount(host: String, port: Int, username: String) -> String {
        let normalizedHost = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normalizedUsername = username.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return "sftp-password:\(normalizedUsername)@\(normalizedHost):\(port)"
    }

    private func normalizedRemotePath(_ path: String) -> String {
        var trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "." {
            return "/"
        }
        while trimmed.count > 1, trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        return trimmed
    }
}

private struct TransferQueueFooter: View {
    let jobs: [TransferJob]
    let summary: String
    let hasFinishedTransfers: Bool
    let onCancel: (TransferJob.ID) -> Void
    let onClearFinished: () -> Void

    private var visibleJobs: [TransferJob] {
        let runningJobs = jobs.filter { $0.status == .running }
        let otherJobs = jobs.filter { $0.status != .running }
        let remainingSlots = max(0, 4 - runningJobs.count)
        return runningJobs + Array(otherJobs.suffix(remainingSlots))
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Label("Transfers", systemImage: "arrow.up.arrow.down")
                    .font(.caption.weight(.semibold))
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if hasFinishedTransfers {
                    Button {
                        onClearFinished()
                    } label: {
                        Label("Clear Finished Transfers", systemImage: "xmark.circle")
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Clear Finished Transfers")
                }
            }

            ForEach(visibleJobs) { job in
                TransferQueueRow(job: job, onCancel: onCancel)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.bar)
    }
}

private struct TransferQueueRow: View {
    let job: TransferJob
    let onCancel: (TransferJob.ID) -> Void

    private var canCancel: Bool {
        job.status == .queued || job.status == .running
    }

    private var statusColor: Color {
        switch job.status {
        case .failed:
            return .red
        case .cancelled:
            return .secondary
        case .completed:
            return .green
        case .queued, .running:
            return .secondary
        }
    }

    private var timestamp: Date {
        switch job.status {
        case .completed, .failed, .cancelled:
            return job.completedAt ?? job.startedAt ?? job.enqueuedAt
        case .running:
            return job.startedAt ?? job.enqueuedAt
        case .queued:
            return job.enqueuedAt
        }
    }

    private var timestampText: String {
        timestamp.formatted(.dateTime.hour().minute().second())
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: job.kind.systemImage)
                .foregroundStyle(.secondary)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(job.title)
                        .font(.caption)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(job.status.label)
                        .font(.caption2)
                        .foregroundStyle(statusColor)
                }

                if job.status == .running || job.status == .queued {
                    if let progress = job.progress {
                        ProgressView(value: progress)
                            .frame(width: 160)
                    } else {
                        ProgressView(value: job.status == .queued ? 0 : nil)
                            .frame(width: 160)
                    }
                } else if let errorDescription = job.errorDescription, !errorDescription.isEmpty {
                    Text(errorDescription)
                        .font(.caption2)
                        .foregroundStyle(statusColor)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer(minLength: 8)

            Text(timestampText)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)

            if canCancel {
                Button(role: .cancel) {
                    onCancel(job.id)
                } label: {
                    Label("Cancel", systemImage: "xmark.circle")
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Cancel Transfer")
            }
        }
    }
}

#Preview {
    ContentView()
}

private extension View {
    /// Plain text field with an optional leading icon (and optional trailing accessory) drawn inside a
    /// rounded, bordered container, so every field in the connection panel looks the same.
    func iconFieldStyle(_ systemImage: String?) -> some View {
        iconFieldStyle(systemImage) { EmptyView() }
    }

    func iconFieldStyle<Trailing: View>(
        _ systemImage: String?,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        HStack(spacing: 6) {
            if let systemImage {
                Image(systemName: systemImage)
                    .foregroundStyle(.secondary)
                    .frame(width: 14)
            }
            textFieldStyle(.plain)
            trailing()
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(Color(nsColor: .separatorColor), lineWidth: 0.75)
        )
    }
}

private struct MenuIdentity: Hashable {
    let profiles: [ConnectionProfile]
    let isConnected: Bool
    let isBusy: Bool
    let canCancelBusy: Bool
}

/// Asks for confirmation before this view's window closes, while keeping SwiftUI's own window delegate working.
private struct WindowCloseGuard: NSViewRepresentable {
    let shouldClose: () -> Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(shouldClose: shouldClose)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            context.coordinator.install(on: view.window)
        }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.shouldClose = shouldClose
        context.coordinator.install(on: view.window)
    }

    final class Coordinator: NSObject, NSWindowDelegate {
        var shouldClose: () -> Bool
        private weak var original: NSWindowDelegate?

        init(shouldClose: @escaping () -> Bool) {
            self.shouldClose = shouldClose
        }

        func install(on window: NSWindow?) {
            guard let window, window.delegate !== self else {
                return
            }
            original = window.delegate
            window.delegate = self
        }

        func windowShouldClose(_ sender: NSWindow) -> Bool {
            guard shouldClose() else {
                return false
            }
            return original?.windowShouldClose?(sender) ?? true
        }

        override func responds(to aSelector: Selector!) -> Bool {
            super.responds(to: aSelector) || (original?.responds(to: aSelector) ?? false)
        }

        override func forwardingTarget(for aSelector: Selector!) -> Any? {
            original?.responds(to: aSelector) == true ? original : super.forwardingTarget(for: aSelector)
        }
    }
}
