//
//  ConnectionProfilesView.swift
//  SFTP-Browser
//
//  Created by OpenAI on 4/27/26.
//

import SwiftUI

struct ConnectionProfilesView: View {
    let profiles: [ConnectionProfile]
    let canSaveProfile: Bool
    let canUseProfile: Bool
    let onSave: () -> Void
    let onUse: (ConnectionProfile) -> Void
    let onDelete: (ConnectionProfile) -> Void
    /// Saves an edited or new profile. A nil password leaves the stored password unchanged.
    let onUpdate: (ConnectionProfile, String?) -> Void
    let onClose: () -> Void

    @State private var selectedProfileID: ConnectionProfile.ID?
    @State private var draft: ProfileDraft?
    @State private var isPasswordVisible = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
            Divider()
            footer
        }
        .frame(width: 560, height: 400)
    }

    private var header: some View {
        HStack {
            Text(headerTitle)
                .font(.headline)
            Spacer()
        }
        .padding(16)
    }

    private var headerTitle: String {
        guard let draft else {
            return "Connection Profiles"
        }
        return draft.isNew ? "New Profile" : "Edit Profile"
    }

    @ViewBuilder
    private var content: some View {
        if draft != nil {
            editForm
        } else if profiles.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "person.crop.rectangle.stack")
                    .font(.system(size: 32))
                    .foregroundStyle(.secondary)
                Text("No Profiles")
                    .font(.headline)
                Text("Save the current connection to create a reusable profile.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(selection: $selectedProfileID) {
                ForEach(profiles) { profile in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(profile.displayName)
                            .font(.headline)
                        Text(profile.detailText)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                    .tag(profile.id)
                    .contextMenu {
                        Button("Edit…") {
                            beginEditing(profile)
                        }
                        Button("Use") {
                            onUse(profile)
                        }
                        .disabled(!canUseProfile)
                        Divider()
                        Button("Delete", role: .destructive) {
                            onDelete(profile)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var footer: some View {
        if let current = draft {
            HStack {
                if let message = validationMessage(for: current) {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                Spacer()

                Button("Cancel") {
                    draft = nil
                    isPasswordVisible = false
                }
                .keyboardShortcut(.cancelAction)

                Button("Save") {
                    commit(current)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(validationMessage(for: current) != nil)
            }
            .padding(16)
        } else {
            browseFooter
        }
    }

    private var browseFooter: some View {
        HStack {
            Button {
                draft = ProfileDraft.blank()
            } label: {
                Label("New", systemImage: "plus")
            }

            Button {
                onSave()
            } label: {
                Label("Save Current", systemImage: "square.and.arrow.down")
            }
            .disabled(!canSaveProfile)

            Button {
                if let selectedProfile {
                    beginEditing(selectedProfile)
                }
            } label: {
                Label("Edit", systemImage: "pencil")
            }
            .disabled(selectedProfile == nil)

            Button(role: .destructive) {
                if let selectedProfile {
                    onDelete(selectedProfile)
                    selectedProfileID = nil
                }
            } label: {
                Label("Delete", systemImage: "trash")
            }
            .disabled(selectedProfile == nil)

            Spacer()

            Button("Use") {
                if let selectedProfile {
                    onUse(selectedProfile)
                }
            }
            .disabled(selectedProfile == nil || !canUseProfile)

            Button("Done") {
                onClose()
            }
            .keyboardShortcut(.defaultAction)
        }
        .padding(16)
    }

    private var editForm: some View {
        let binding = Binding<ProfileDraft>(
            get: { draft ?? ProfileDraft.blank() },
            set: { draft = $0 }
        )

        return Form {
            TextField("Name", text: binding.name, prompt: Text("Optional"))
            TextField("Host", text: binding.host)
            TextField("Port", value: binding.port, format: .number.grouping(.never))
            TextField("Username", text: binding.username)
            HStack {
                Group {
                    if isPasswordVisible {
                        TextField("Password", text: binding.password, prompt: Text(passwordPrompt))
                    } else {
                        SecureField("Password", text: binding.password, prompt: Text(passwordPrompt))
                    }
                }
                Button {
                    isPasswordVisible.toggle()
                } label: {
                    Image(systemName: isPasswordVisible ? "eye.slash" : "eye")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(isPasswordVisible ? "Hide Password" : "Show Password")
            }
            TextField("Remote Path", text: binding.remotePath)
        }
        .formStyle(.grouped)
    }

    private var passwordPrompt: String {
        draft?.isNew == true ? "Optional" : "Leave blank to keep saved password"
    }

    private func beginEditing(_ profile: ConnectionProfile) {
        isPasswordVisible = false
        draft = ProfileDraft(profile: profile)
    }

    private func validationMessage(for draft: ProfileDraft) -> String? {
        if draft.host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Host is required."
        }
        if draft.username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Username is required."
        }
        if !(1...65535).contains(draft.port) {
            return "Port must be between 1 and 65535."
        }
        let host = draft.host.trimmingCharacters(in: .whitespacesAndNewlines)
        let username = draft.username.trimmingCharacters(in: .whitespacesAndNewlines)
        let isDuplicate = profiles.contains { other in
            other.id != draft.id
            && other.host.caseInsensitiveCompare(host) == .orderedSame
            && other.port == draft.port
            && other.username == username
        }
        return isDuplicate ? "Another profile already uses this host, port and username." : nil
    }

    private func commit(_ draft: ProfileDraft) {
        let host = draft.host.trimmingCharacters(in: .whitespacesAndNewlines)
        let username = draft.username.trimmingCharacters(in: .whitespacesAndNewlines)
        var remotePath = draft.remotePath.trimmingCharacters(in: .whitespacesAndNewlines)
        if remotePath.isEmpty || remotePath == "." {
            remotePath = "/"
        }
        while remotePath.count > 1, remotePath.hasSuffix("/") {
            remotePath.removeLast()
        }

        let profile = ConnectionProfile(
            id: draft.id,
            name: draft.name.trimmingCharacters(in: .whitespacesAndNewlines),
            host: host,
            port: draft.port,
            username: username,
            remotePath: remotePath,
            updatedAt: Date()
        )
        onUpdate(profile, draft.password.isEmpty ? nil : draft.password)
        selectedProfileID = profile.id
        self.draft = nil
        isPasswordVisible = false
    }

    private var selectedProfile: ConnectionProfile? {
        profiles.first { $0.id == selectedProfileID }
    }
}

private struct ProfileDraft {
    var id: ConnectionProfile.ID
    var isNew: Bool
    var name: String
    var host: String
    var port: Int
    var username: String
    var remotePath: String
    var password = ""

    init(profile: ConnectionProfile) {
        id = profile.id
        isNew = false
        name = profile.name
        host = profile.host
        port = profile.port
        username = profile.username
        remotePath = profile.remotePath
    }

    private init() {
        id = UUID()
        isNew = true
        name = ""
        host = ""
        port = 22
        username = ""
        remotePath = "/"
    }

    static func blank() -> ProfileDraft {
        ProfileDraft()
    }
}
