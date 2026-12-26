//
//  MoveDocumentsSheet.swift
//  document-scaner
//

import SwiftUI

/// The documents are captured when the sheet opens, so it keeps showing them while it closes.
struct MoveRequest: Identifiable {
    let id = UUID()
    let documents: [ScannedDocument]

    var ids: Set<UUID> { Set(documents.map(\.id)) }
}

enum MoveOutcome {
    case moved
    case cancelled
    case failed(String)
}

/// Pick a folder and the documents go there. Half height, so the library stays in view behind it.
struct MoveDocumentsSheet: View {
    let documents: [ScannedDocument]
    let folders: [FolderSummary]
    let validateName: @MainActor (String) -> String?
    let createFolder: @MainActor (String) async -> (id: UUID?, error: String?)
    let move: @MainActor (UUID?) async -> MoveOutcome

    @Environment(\.dismiss) private var dismiss
    @Environment(\.requestProFeature) private var requestProFeature
    @State private var showsNewFolder = false
    @State private var pendingSecureFolderID: UUID?
    @State private var target: Target?
    @State private var showsProgress = false
    @State private var errorMessage: String?
    @State private var isTall = false

    private enum Target: Equatable {
        case folder(UUID)
        case noFolder
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    MovingDocumentsHeader(documents: documents)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 0, leading: documents.count > 1 ? 4 : 14, bottom: 0, trailing: 4))
                }

                if folders.isEmpty {
                    Section {
                        Button("New Folder", systemImage: "folder.badge.plus") { showsNewFolder = true }
                    } footer: {
                        Text("You don't have any folders yet.")
                    }
                } else {
                    Section {
                        ForEach(sortedFolders) { folderRow($0) }
                    } footer: {
                        if isFromSecureFolder {
                            Text("Documents you move to a folder without a lock are no longer encrypted.")
                        }
                    }
                }

                if documents.contains(where: { $0.folderID != nil }) {
                    Section { noFolderRow }
                }
            }
            .appListSectionSpacing(16)
            .moveSheetBackdrop(isTall: isTall)
            .appScrollContentTopMargin(4)
            .navigationTitle("Move to Folder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    AppCloseButton { dismiss() }
                        .disabled(isWorking)
                }
                if !folders.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        Button("New Folder", systemImage: "folder.badge.plus") { showsNewFolder = true }
                            .disabled(isWorking)
                    }
                }
            }
            .navigationDestination(isPresented: $showsNewFolder) {
                NewFolderStep(
                    isTall: isTall,
                    documentCount: documents.count,
                    validateName: { validateName($0) },
                    createAndMove: { await createAndMove($0) }
                )
            }
        }
        .onGeometryChange(for: Bool.self) { proxy in
            // Half height leaves more space above the sheet than half its own height. Full height does not.
            let frame = proxy.frame(in: .global)
            return frame.minY < frame.height * 0.5
        } action: { isTall = $0 }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(isWorking)
        .alert("Couldn't Move", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var isWorking: Bool { target != nil }

    private var isFromSecureFolder: Bool { documents.contains(where: \.isSecure) }

    private var sortedFolders: [FolderSummary] {
        folders.sorted { $0.folder.name.localizedStandardCompare($1.folder.name) == .orderedAscending }
    }

    /// The folder every selected document is already in, if there is one.
    private var currentFolderID: UUID? {
        let locations = Set(documents.map(\.folderID))
        return locations.count == 1 ? locations.first ?? nil : nil
    }

    private func folderRow(_ summary: FolderSummary) -> some View {
        let isCurrent = summary.id == currentFolderID
        return Button {
            if summary.folder.isSecure {
                requestProFeature(.secureFolder) { pendingSecureFolderID = summary.id }
            } else {
                start(.folder(summary.id))
            }
        } label: {
            HStack(spacing: 14) {
                FolderThumbnail(summary: summary)
                    .frame(width: 36, height: 46)
                VStack(alignment: .leading, spacing: 2) {
                    Text(summary.folder.name)
                        .font(.body.weight(.medium))
                        .foregroundStyle(isCurrent ? Color(.secondaryLabel) : Color.primary)
                        .lineLimit(1)
                    Text(detail(for: summary))
                        .font(.subheadline)
                        .foregroundStyle(Color(.secondaryLabel))
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if showsProgress, target == .folder(summary.id) {
                    ProgressView()
                } else if isCurrent {
                    Text("Current")
                        .font(.subheadline)
                        .foregroundStyle(Color(.secondaryLabel))
                }
            }
            .contentShape(.rect)
        }
        .disabled(isCurrent || isWorking)
        .listRowBackground(MoveRowBackground())
        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
        .alignmentGuide(.listRowSeparatorLeading) { _ in 50 }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("\(summary.folder.name), \(detail(for: summary))")
        .accessibilityValue(isCurrent ? "Current folder" : "")
        .accessibilityHint(isCurrent ? "" : "Moves \(documentPhrase) here")
        .confirmationDialog(
            "Move and Secure?",
            isPresented: Binding(
                get: { pendingSecureFolderID == summary.id },
                set: { if !$0 { pendingSecureFolderID = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Move and Secure") { start(.folder(summary.id)) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(documentPhrase.capitalizedFirstLetter) will be encrypted and moved into \(summary.folder.name).")
        }
    }

    private var noFolderRow: some View {
        Button { start(.noFolder) } label: {
            HStack(spacing: 14) {
                Image(systemName: "folder.badge.minus")
                    .font(.system(size: 20))
                    .foregroundStyle(Color(.secondaryLabel))
                    .frame(width: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Remove from Folder")
                        .font(.body.weight(.medium))
                        .foregroundStyle(Color.primary)
                    Text(documents.count == 1 ? "It stays in your Library" : "They stay in your Library")
                        .font(.subheadline)
                        .foregroundStyle(Color(.secondaryLabel))
                }
                Spacer(minLength: 8)
                if showsProgress, target == .noFolder { ProgressView() }
            }
            .contentShape(.rect)
        }
        .disabled(isWorking)
        .listRowBackground(MoveRowBackground())
        .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
    }

    private var documentPhrase: String { documents.count == 1 ? "1 document" : "\(documents.count) documents" }

    private func detail(for summary: FolderSummary) -> String {
        let count = summary.documentCount == 1 ? "1 document" : "\(summary.documentCount) documents"
        return summary.folder.isSecure ? "Secure, \(count)" : count
    }

    private func start(_ destination: Target) {
        guard !isWorking else { return }
        target = destination
        // Most moves finish at once. Only a slow one, such as encrypting, gets a spinner.
        let spinner = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled { showsProgress = true }
        }
        Task { @MainActor in
            let folderID: UUID? = if case .folder(let id) = destination { id } else { nil }
            let outcome = await move(folderID)
            spinner.cancel()
            showsProgress = false
            if case .failed(let message) = outcome { errorMessage = message }
            target = nil
        }
    }

    private func createAndMove(_ name: String) async -> String? {
        let created = await createFolder(name)
        guard let id = created.id else { return created.error ?? "The folder could not be created." }
        switch await move(id) {
        case .moved:
            return nil
        case .cancelled:
            showsNewFolder = false
            return nil
        case .failed(let message):
            // The folder exists by now, so go back to the list where it can be picked again.
            showsNewFolder = false
            errorMessage = message
            return nil
        }
    }
}

/// Solid, so names stay readable on the glass sheet. Overlaps its neighbour by a hair to hide the seam between rows.
private struct MoveRowBackground: View {
    var body: some View {
        Color(.secondarySystemGroupedBackground).padding(.vertical, -0.5)
    }
}

private extension View {
    /// Glass at half height, the app's grouped background at full height, where the system drops the glass.
    /// Sheets are never glass before iOS 26, so the list keeps its own background there.
    @ViewBuilder
    func moveSheetBackdrop(isTall: Bool) -> some View {
        if #available(iOS 26.0, *) {
            scrollContentBackground(.hidden)
                .background {
                    Color(.systemGroupedBackground)
                        .opacity(isTall ? 1 : 0)
                        .ignoresSafeArea()
                        .animation(.easeOut(duration: 0.2), value: isTall)
                }
                .containerBackground(.clear, for: .navigation)
        } else {
            self
        }
    }
}

// MARK: - What is being moved

private struct MovingDocumentsHeader: View {
    let documents: [ScannedDocument]

    var body: some View {
        HStack(spacing: 16) {
            DocumentStack(documents: documents)
            VStack(alignment: .leading, spacing: 3) {
                Text(documents.count == 1 ? documents[0].displayTitle : "\(documents.count) documents")
                    .font(.headline)
                    .lineLimit(1)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        guard let first = documents.first else { return "" }
        if documents.count == 1 { return first.pageCount == 1 ? "1 page" : "\(first.pageCount) pages" }
        if documents.contains(where: \.isSecure) { return "From a secure folder" }
        if documents.count > 2 { return "\(first.displayTitle) and \(documents.count - 1) more" }
        return documents.map(\.displayTitle).formatted(.list(type: .and))
    }
}

/// Up to three real pages, fanned like paper in a hand.
private struct DocumentStack: View {
    let documents: [ScannedDocument]

    var body: some View {
        let pages = Array(documents.prefix(3))
        ZStack {
            ForEach(Array(pages.enumerated()).reversed(), id: \.element.id) { index, document in
                page(document)
                    .frame(width: 42, height: 54)
                    .rotationEffect(.degrees([0, 8, -8][index]))
                    .offset(x: [0, 9, -9][index], y: index == 0 ? 0 : 1)
            }
        }
        .frame(width: pages.count > 1 ? 70 : 46, height: 64)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func page(_ document: ScannedDocument) -> some View {
        Group {
            if document.isSecure {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
                    .overlay {
                        Image(systemName: "lock.fill").font(.footnote).foregroundStyle(.secondary)
                    }
            } else {
                DocumentThumbnail(url: document.previewURL, cornerRadius: 5)
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(Color(uiColor: .separator).opacity(0.5), lineWidth: 0.5)
        }
        .compositingGroup()
        .shadow(color: .black.opacity(0.14), radius: 3, y: 1.5)
    }
}

// MARK: - New folder

/// Naming a folder here also moves the documents into it, so nobody has to go back and pick it.
private struct NewFolderStep: View {
    let isTall: Bool
    let documentCount: Int
    let validateName: @MainActor (String) -> String?
    let createAndMove: @MainActor (String) async -> String?

    @FocusState private var isFocused: Bool
    @State private var name = ""
    @State private var isSaving = false
    @State private var saveError: String?

    var body: some View {
        Form {
            Section {
                TextField("Folder name", text: $name)
                    .font(.title3.weight(.medium))
                    .focused($isFocused)
                    .textInputAutocapitalization(.words)
                    .submitLabel(.done)
                    .onSubmit(save)
                    .padding(.vertical, 6)
                    .disabled(isSaving)
                    .listRowBackground(MoveRowBackground())
            } footer: {
                if let problem {
                    Text(problem).foregroundStyle(.red)
                } else {
                    Text(documentCount == 1 ? "Your document moves here right away." : "Your \(documentCount) documents move here right away.")
                }
            }
        }
        .moveSheetBackdrop(isTall: isTall)
        .appScrollContentTopMargin(8)
        .navigationTitle("New Folder")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(isSaving)
        .safeAreaInset(edge: .bottom) {
            Button(action: save) {
                ZStack {
                    Text("Create and Move").opacity(isSaving ? 0 : 1)
                    if isSaving { AppProminentProgressView(accessibilityLabel: "Creating folder") }
                }
                .font(.headline)
                .frame(maxWidth: .infinity)
            }
            .appLargeProminentButtonStyle()
            .disabled(isSaving || validateName(name) != nil)
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
        }
        .task { isFocused = true }
        .onChange(of: name) { _ in saveError = nil }
    }

    private var problem: String? {
        if let saveError { return saveError }
        return name.isEmpty ? nil : validateName(name)
    }

    private func save() {
        let submitted = LibraryTextNormalizer.ownedCopy(name)
        guard !isSaving, validateName(submitted) == nil else { return }
        isSaving = true
        Task { @MainActor in
            saveError = await createAndMove(submitted)
            isSaving = false
        }
    }
}

// MARK: - After the move

struct MoveConfirmation: Identifiable {
    let id = UUID()
    let message: String
    /// Where each document was before. Nil when a move cannot simply be reversed.
    let previousLocations: [UUID: UUID?]?

    init(documents: [ScannedDocument], destination: DocumentFolder?) {
        let subject = documents.count == 1 ? "Moved" : "Moved \(documents.count) documents"
        message = destination.map { "\(subject) to \($0.name)" }
            ?? (documents.count == 1 ? "Removed from folder" : "Removed \(documents.count) documents from folder")
        let involvesSecurity = destination?.isSecure == true || documents.contains(where: \.isSecure)
        previousLocations = involvesSecurity
            ? nil
            : Dictionary(uniqueKeysWithValues: documents.map { ($0.id, $0.folderID) })
    }
}

extension View {
    /// Says where the documents went and offers to put them back. Sits just above the bottom bar.
    func moveConfirmation(_ confirmation: Binding<MoveConfirmation?>, library: DocumentLibrary) -> some View {
        modifier(MoveConfirmationModifier(confirmation: confirmation, library: library))
    }
}

private struct MoveConfirmationModifier: ViewModifier {
    @Binding var confirmation: MoveConfirmation?
    let library: DocumentLibrary
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @State private var visible: MoveConfirmation?

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let visible {
                    banner(visible)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 10)
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 10)))
                }
            }
            .task(id: confirmation?.id) {
                guard let confirmation else { return }
                // Wait for the sheet to get out of the way first.
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.25)) { visible = confirmation }
                try? await Task.sleep(for: .seconds(voiceOverEnabled ? 15 : 5))
                guard !Task.isCancelled else { return }
                hide()
            }
    }

    private func banner(_ item: MoveConfirmation) -> some View {
        HStack(spacing: 12) {
            Label(item.message, systemImage: "checkmark")
                .font(.subheadline.weight(.medium))
                .lineLimit(2)
            if let locations = item.previousLocations {
                Button("Undo") { undo(locations) }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.tint)
                    .frame(minHeight: 44)
                    .contentShape(.rect)
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20)
        .padding(.vertical, 2)
        .frame(minHeight: 48)
        .appFloatingSurface(cornerRadius: 24)
    }

    private func hide() {
        withAnimation(.easeOut(duration: 0.18)) { visible = nil }
        confirmation = nil
    }

    private func undo(_ locations: [UUID: UUID?]) {
        hide()
        Task { @MainActor in
            for (folderID, group) in Dictionary(grouping: locations.keys, by: { locations[$0] ?? nil }) {
                guard await library.moveDocuments(ids: Set(group), to: folderID) else { return }
            }
            Haptics.success()
        }
    }
}

// MARK: - Library helpers

extension DocumentLibrary {
    /// Moves documents and hands back the error, so the sheet can show it instead of hiding it underneath itself.
    func moveReportingOutcome(ids: Set<UUID>, to folderID: UUID?) async -> MoveOutcome {
        if await moveDocuments(ids: ids, to: folderID) { return .moved }
        return consumeActiveErrorMessage().map(MoveOutcome.failed) ?? .cancelled
    }

    func createFolderForMove(name: String) async -> (id: UUID?, error: String?) {
        guard await createFolder(name: name) else { return (nil, consumeActiveErrorMessage()) }
        let normalized = try? LibraryTextNormalizer.validatedFolderName(name).normalized
        return (allFolders.first { $0.folder.normalizedName == normalized }?.id, nil)
    }

    func folder(id: UUID?) -> DocumentFolder? {
        allFolders.first { $0.id == id }?.folder
    }
}

private extension ScannedDocument {
    var displayTitle: String { title.isEmpty ? "Secure document" : title }
}

private extension String {
    var capitalizedFirstLetter: String { prefix(1).uppercased() + dropFirst() }
}
