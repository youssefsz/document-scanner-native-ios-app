//
//  FolderDetailView.swift
//  document-scaner
//
//

import SwiftUI
import UIKit

struct FolderDetailView: View {
    let folder: DocumentFolder

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    @EnvironmentObject private var library: DocumentLibrary
    @EnvironmentObject private var proStore: ProStore
    @State private var documents: [ScannedDocument] = []
    @State private var query = ""
    @State private var debouncedQuery = ""
    @State private var isLoading = true
    @State private var hasLoadedOnce = false
    @State private var errorMessage: String?
    @State private var selectedDocument: ScannedDocument?
    @Namespace private var documentHeroNamespace
    @State private var showsRename = false
    @State private var showsDelete = false
    @State private var isDeleting = false
    @State private var displayName: String
    @State private var reloadToken = UUID()
    @State private var selectedDocumentIDs: Set<UUID> = []
    @State private var isSelectionMode = false
    @State private var moveRequest: MoveRequest?
    @State private var moveConfirmation: MoveConfirmation?
    @State private var showsDocumentDeletion = false
    @State private var isDeletingDocuments = false
    @State private var showsAddDocuments = false
    @State private var isScannerPresented = false
    @State private var isPhotoImporterPresented = false
    @State private var photoImportProgress: PhotoImportProgress?
    @State private var isNamingPendingScan = false
    @State private var isSavingPendingScan = false
    @State private var pendingScanPages: [UIImage] = []
    @State private var pendingScanTitle = ""

    init(folder: DocumentFolder) {
        self.folder = folder
        _displayName = State(initialValue: folder.name)
    }

    var body: some View {
        ZStack {
            Color(.systemGroupedBackground)
                .ignoresSafeArea()

            ScrollView {
                if !hasLoadedOnce, documents.isEmpty, errorMessage == nil {
                    // Opening a folder takes a moment at most. A loading label would only flash during the push.
                    Color.clear.frame(height: 1)
                } else if documents.isEmpty, isFolderSearchPending {
                    ProgressView(folderSearchLoadingTitle)
                        .padding(.top, 100)
                } else if let errorMessage {
                    AppUnavailableStateView(title: "Folder Unavailable", systemImage: "exclamationmark.triangle", description: errorMessage)
                        .padding(.horizontal, 24)
                        .padding(.top, 80)
                } else if documents.isEmpty {
                    AppUnavailableStateView(
                        title: query.isEmpty ? "Folder Is Empty" : "No Results",
                        systemImage: query.isEmpty ? "folder" : "magnifyingglass",
                        description: query.isEmpty ? "Move documents here from Library selection mode." : "No document titles match your search."
                    )
                    .padding(.horizontal, 24)
                    .padding(.top, 80)
                } else {
                    LazyVGrid(columns: DocumentCardLayout.columns(for: dynamicTypeSize), spacing: 16) {
                        ForEach(documents) { document in
                            LibraryDocumentTile(
                                document: document,
                                cardWidth: nil,
                                isSelectionMode: isSelectionMode,
                                isSelected: isSelectionMode && selectedDocumentIDs.contains(document.id),
                                onTap: { handleTap(document) },
                                onLongPress: { beginSelection(document) }
                            )
                                .documentHeroSource(
                                    id: document.id,
                                    in: documentHeroNamespace,
                                    enabled: !accessibilityReduceMotion
                                )
                        }
                    }
                    .padding(16)
                    .padding(.bottom, 8)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .moveConfirmation($moveConfirmation, library: library)
        .animation(hasLoadedOnce ? folderSearchAnimation : nil, value: documents.map(\.id))
        .animation(hasLoadedOnce ? folderSearchAnimation : nil, value: isFolderSearchPending)
        .pageNavigationBar(
            displayName,
            backTitle: library.selectedSection.rawValue,
            menu: folderMenu,
            selection: isSelectionMode ? barSelection : nil
        )
        .pageSearch(text: $query, prompt: "Search document titles", isHidden: isSelectionMode)
        .onAppear(perform: showKnownDocuments)
        .toolbar {
            if isSelectionMode {
                SelectionActionBar(
                    isDisabled: selectedDocumentIDs.isEmpty || isDeletingDocuments || library.activeOperations.contains(.movingDocuments),
                    move: {
                        moveRequest = MoveRequest(documents: library.allDocuments.filter { selectedDocumentIDs.contains($0.id) })
                    },
                    delete: { showsDocumentDeletion = true }
                )
            }
        }
        .overlay {
            if let photoImportProgress {
                PhotoImportProgressOverlay(progress: photoImportProgress)
            } else if isDeleting {
                ZStack {
                    Color.black.opacity(0.12).ignoresSafeArea()
                    ProgressView("Deleting folder…")
                        .padding(20)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
                }
            }
        }
        .task(id: query) {
            await updateDebouncedFolderQuery()
        }
        .task(id: FolderDetailRequest(folderID: folder.id, query: debouncedQuery, reloadToken: reloadToken)) {
            await loadDocuments(query: debouncedQuery)
        }
        .onChange(of: library.allDocuments) { _ in reloadToken = UUID() }
        .fullScreenCover(item: $selectedDocument) { document in
            DocumentDetailView(document: document)
                .environmentObject(library)
                .documentHeroDestination(
                    id: document.id,
                    in: documentHeroNamespace,
                    reduceMotion: accessibilityReduceMotion
                )
        }
        .documentPhotoImporter(
            isPresented: $isPhotoImporterPresented,
            progress: $photoImportProgress,
            onComplete: preparePendingScan,
            onError: { error in
                library.activeError = LibraryError(message: error.localizedDescription)
            }
        )
        .sheet(isPresented: $isScannerPresented) {
            DocumentScannerSheet(
                onComplete: { pages in
                    isScannerPresented = false
                    preparePendingScan(pages: pages)
                },
                onCancel: {
                    isScannerPresented = false
                },
                onError: { error in
                    isScannerPresented = false
                    library.activeError = LibraryError(message: error.localizedDescription)
                }
            )
            .ignoresSafeArea()
            .interactiveDismissDisabled()
        }
        .sheet(isPresented: $isNamingPendingScan) {
            DocumentTitleEditorSheet(
                title: "Name Document",
                message: "Choose a title before saving this document to “\(displayName)”.",
                saveButtonTitle: "Save to Folder",
                cancelButtonTitle: "Discard",
                isSaving: isSavingPendingScan,
                allowsInteractiveDismiss: false,
                documentTitle: $pendingScanTitle,
                onCancel: discardPendingScan,
                onSave: savePendingScan
            )
        }
        .sheet(isPresented: $showsAddDocuments) {
            AddDocumentsToFolderSheet(
                documents: library.allDocuments.filter { $0.folderID != folder.id },
                folderName: displayName,
                folderNamesByID: Dictionary(
                    uniqueKeysWithValues: library.allFolders.map { ($0.id, $0.folder.name) }
                ),
                onAdd: addExistingDocuments
            )
        }
        .sheet(item: $moveRequest) { request in
            MoveDocumentsSheet(
                documents: request.documents,
                folders: library.allFolders,
                validateName: { library.folderNameValidationMessage($0) },
                createFolder: { await library.createFolderForMove(name: $0) },
                move: { await moveDocuments(request, to: $0) }
            )
            .proPaywallHost(store: proStore)
        }
        .sheet(isPresented: $showsRename) {
            FolderNameSheet(
                title: "Rename Folder",
                actionTitle: "Save",
                initialName: displayName,
                validation: { library.folderNameValidationMessage($0, excluding: folder.id) },
                onSave: { name in
                    let success = await library.renameFolder(id: folder.id, name: name)
                    if success { displayName = name.trimmingCharacters(in: .whitespacesAndNewlines) }
                    return success ? nil : library.consumeActiveErrorMessage()
                }
            )
        }
        .confirmationDialog("Delete “\(displayName)”?", isPresented: $showsDelete, titleVisibility: .visible) {
            Button("Keep Documents", role: .destructive) { deleteFolder(.keepDocuments) }
            Button("Delete Folder and Documents", role: .destructive) { deleteFolder(.deleteDocuments) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This folder contains \(documents.count) documents. You can keep them unfiled or delete them everywhere.")
        }
        .confirmationDialog(
            selectedDocumentIDs.count == 1 ? "Delete 1 document?" : "Delete \(selectedDocumentIDs.count) documents?",
            isPresented: $showsDocumentDeletion,
            titleVisibility: .visible
        ) {
            Button("Delete Documents", role: .destructive) { deleteSelection() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes the selected documents globally, including their PDFs and previews.")
        }
    }

    private var barSelection: BarSelection {
        BarSelection(
            title: "\(selectedDocumentIDs.count) Selected",
            allSelected: selectedDocumentIDs.count == documents.count,
            toggleAll: toggleSelectAll,
            close: endSelection
        )
    }

    private var folderMenu: PageMenu {
        PageMenu(accessibilityLabel: "Folder Actions", groups: [
            [
                .init(title: "Scan into Folder", systemImage: "document.viewfinder") { openScanner() },
                .init(title: "Import Photos", systemImage: "photo.on.rectangle") { isPhotoImporterPresented = true },
                .init(title: "Add Existing Documents", systemImage: "doc.badge.plus") { showsAddDocuments = true }
            ],
            [
                .init(title: "Rename", systemImage: "pencil") { showsRename = true },
                .init(title: "Delete Folder", systemImage: "trash", isDestructive: true) { showsDelete = true }
            ]
        ])
    }

    private var isFolderSearchPending: Bool {
        isLoading || LibraryTextNormalizer.normalize(query) != LibraryTextNormalizer.normalize(debouncedQuery)
    }

    private var folderSearchLoadingTitle: String {
        LibraryTextNormalizer.normalize(query).isEmpty ? "Loading Documents…" : "Searching Documents…"
    }

    private var folderSearchAnimation: Animation? {
        accessibilityReduceMotion ? nil : .easeInOut(duration: 0.2)
    }

    @MainActor
    private func updateDebouncedFolderQuery() async {
        let submittedQuery = LibraryTextNormalizer.ownedCopy(query)
        if LibraryTextNormalizer.normalize(submittedQuery).isEmpty {
            isLoading = documents.isEmpty
            withAnimation(folderSearchAnimation) {
                debouncedQuery = ""
            }
            return
        }

        try? await Task.sleep(nanoseconds: 250_000_000)
        guard !Task.isCancelled else { return }
        isLoading = documents.isEmpty
        withAnimation(folderSearchAnimation) {
            debouncedQuery = submittedQuery
        }
    }

    /// The library already holds these documents, so the page is complete from the first frame of the push.
    private func showKnownDocuments() {
        guard !hasLoadedOnce else { return }
        let known = library.allDocuments.filter { $0.folderID == folder.id }
        guard !known.isEmpty else { return }
        documents = known
        isLoading = false
    }

    private func loadDocuments(query submittedQuery: String) async {
        isLoading = documents.isEmpty
        do {
            let results = try await library.queryDocuments(scope: .folder(folder.id), query: submittedQuery)
            guard !Task.isCancelled else { return }
            documents = results
            errorMessage = nil
            selectedDocumentIDs.formIntersection(Set(documents.map(\.id)))
            if selectedDocumentIDs.isEmpty { isSelectionMode = false }
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
        isLoading = false
        hasLoadedOnce = true
    }

    private func deleteFolder(_ mode: FolderDeletionMode) {
        Task {
            isDeleting = mode == .deleteDocuments && !documents.isEmpty
            let success = await library.deleteFolder(id: folder.id, mode: mode)
            isDeleting = false
            if success { dismiss() }
        }
    }

    private func openScanner() {
        guard DocumentScannerSheet.isSupported else {
            library.activeError = LibraryError(message: "Document scanning requires a physical iPhone or iPad with camera access.")
            return
        }

        isScannerPresented = true
    }

    private func preparePendingScan(pages: [UIImage]) {
        guard !pages.isEmpty else {
            library.activeError = LibraryError(message: DocumentStoreError.emptyScan.localizedDescription)
            return
        }

        pendingScanPages = pages
        pendingScanTitle = DocumentTitleFormatter.default(for: .now)

        Task { @MainActor in
            await Task.yield()
            isNamingPendingScan = true
        }
    }

    private func discardPendingScan() {
        clearPendingScan()
        isNamingPendingScan = false
    }

    private func savePendingScan() {
        let pages = pendingScanPages
        let title = pendingScanTitle
        guard !pages.isEmpty, !isSavingPendingScan else { return }

        isSavingPendingScan = true
        Task {
            await library.importScan(pages: pages, title: title, folderID: folder.id)
            isSavingPendingScan = false
            guard library.activeError == nil else { return }

            clearPendingScan()
            isNamingPendingScan = false
            reloadToken = UUID()
            Haptics.success()
        }
    }

    private func clearPendingScan() {
        pendingScanPages = []
        pendingScanTitle = ""
    }

    private func addExistingDocuments(_ identifiers: Set<UUID>) async -> String? {
        let success = await library.moveDocuments(ids: identifiers, to: folder.id)
        if success {
            reloadToken = UUID()
            Haptics.success()
            return nil
        }
        return library.consumeActiveErrorMessage()
    }

    private func handleTap(_ document: ScannedDocument) {
        if isSelectionMode {
            toggleSelection(document)
        } else {
            selectedDocument = document
        }
    }

    private func beginSelection(_ document: ScannedDocument) {
        guard !isSelectionMode else {
            toggleSelection(document)
            return
        }
        isSelectionMode = true
        selectedDocumentIDs = [document.id]
        Haptics.selectionChanged()
    }

    private func toggleSelection(_ document: ScannedDocument) {
        if selectedDocumentIDs.contains(document.id) {
            selectedDocumentIDs.remove(document.id)
        } else {
            selectedDocumentIDs.insert(document.id)
        }
        isSelectionMode = !selectedDocumentIDs.isEmpty
        Haptics.selectionChanged()
    }

    private func toggleSelectAll() {
        if selectedDocumentIDs.count == documents.count {
            endSelection()
        } else {
            selectedDocumentIDs = Set(documents.map(\.id))
        }
    }

    private func endSelection() {
        selectedDocumentIDs.removeAll()
        isSelectionMode = false
    }

    private func moveDocuments(_ request: MoveRequest, to folderID: UUID?) async -> MoveOutcome {
        let outcome = await library.moveReportingOutcome(ids: request.ids, to: folderID)
        if case .moved = outcome {
            moveRequest = nil
            moveConfirmation = MoveConfirmation(documents: request.documents, destination: library.folder(id: folderID))
            endSelection()
            reloadToken = UUID()
            Haptics.success()
        }
        return outcome
    }

    private func deleteSelection() {
        let selected = documents.filter { selectedDocumentIDs.contains($0.id) }
        Task {
            isDeletingDocuments = true
            await library.delete(selected)
            isDeletingDocuments = false
            if library.activeError == nil {
                endSelection()
                reloadToken = UUID()
            }
        }
    }
}

private struct FolderDetailRequest: Equatable {
    let folderID: UUID
    let query: String
    let reloadToken: UUID
}
