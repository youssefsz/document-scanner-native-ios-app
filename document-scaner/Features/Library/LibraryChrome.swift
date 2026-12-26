//
//  LibraryChrome.swift
//  document-scaner
//
//  Navigation chrome shared by the library and folder screens.
//

import SwiftUI
import UIKit

// MARK: - Page-owned navigation bars

// A NavigationStack shares one bar between screens. A segmented control in that bar slides under the next
// screen's back button and draws its selected title twice. Hiding the bar on one screen only makes iOS move
// it separately from the page, so the back button drifts to the page's edge. Every page therefore has its
// own UINavigationBar: it keeps the system look, and the whole row travels with the page.

/// What a bar shows while documents are being selected.
struct BarSelection {
    let title: String
    let allSelected: Bool
    var isToggleAllDisabled = false
    let toggleAll: () -> Void
    let close: () -> Void
}

/// The actions behind a page's ellipsis button, split into groups.
struct PageMenu {
    struct Action {
        let title: String
        let systemImage: String
        var isDestructive = false
        let perform: () -> Void
    }

    let accessibilityLabel: String
    let groups: [[Action]]
}

extension View {
    /// The title, back button and actions of a page pushed from the library.
    func pageNavigationBar(
        _ title: String,
        backTitle: String,
        menu: PageMenu? = nil,
        selection: BarSelection? = nil
    ) -> some View {
        modifier(PageNavigationBarModifier(title: title, backTitle: backTitle, menu: menu, selection: selection))
    }
}

private struct PageNavigationBarModifier: ViewModifier {
    let title: String
    let backTitle: String
    let menu: PageMenu?
    let selection: BarSelection?

    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        bar(for: content)
            .navigationTitle(selection?.title ?? title)
            .navigationBarTitleDisplayMode(.inline)
            // This also turns off swipe back, so a selection cannot be lost by accident.
            .navigationBarBackButtonHidden(selection != nil)
    }

    @ViewBuilder
    private func bar(for content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .safeAreaBar(edge: .top, spacing: 0) {
                    PageTopBar { search in
                        PageNavigationBar(
                            title: title,
                            backTitle: backTitle,
                            menu: menu,
                            selection: selection,
                            search: search,
                            goBack: { dismiss() }
                        )
                    }
                }
                .toolbar(.hidden, for: .navigationBar)
        } else {
            content.toolbar {
                if let selection {
                    SelectionTopBar(selection: selection)
                } else if let menu {
                    ToolbarItem(placement: .navigationBarTrailing) { PageMenuButton(menu: menu) }
                }
            }
        }
    }
}

extension View {
    /// Keeps swipe back working in a stack whose shared bar is hidden. Goes on the stack's first page.
    @available(iOS 26.0, *)
    func swipeBackWithoutSharedBar() -> some View {
        background { SwipeBackInstaller() }
    }
}

@available(iOS 26.0, *)
private struct SwipeBackInstaller: UIViewControllerRepresentable {
    final class Controller: UIViewController {
        private var delegates: [SwipeBackDelegate] = []

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            guard delegates.isEmpty, let stack = navigationController else { return }
            delegates = [stack.interactivePopGestureRecognizer, stack.interactiveContentPopGestureRecognizer]
                .compactMap { $0 }
                .map { SwipeBackDelegate(stack: stack, gesture: $0) }
        }
    }

    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {}
}

/// iOS ignores swipe back while the shared bar is hidden. This passes every question on to the system's own
/// delegate except that one.
@available(iOS 26.0, *)
private final class SwipeBackDelegate: NSObject, UIGestureRecognizerDelegate {
    private weak var stack: UINavigationController?
    private weak var system: UIGestureRecognizerDelegate?

    init(stack: UINavigationController, gesture: UIGestureRecognizer) {
        self.stack = stack
        system = gesture.delegate
        super.init()
        gesture.delegate = self
    }

    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        guard let stack, stack.viewControllers.count > 1,
              stack.topViewController?.navigationItem.hidesBackButton == false,
              system?.gestureRecognizerShouldBegin?(gesture) ?? true else { return false }
        // A keyboard left up would drag the search bars of both pages along while they slide.
        stack.view.endEditing(true)
        return true
    }

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        system?.gestureRecognizer?(gesture, shouldReceive: touch) ?? true
    }

    func gestureRecognizer(
        _ gesture: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool {
        system?.gestureRecognizer?(gesture, shouldRecognizeSimultaneouslyWith: other) ?? false
    }

    func gestureRecognizer(
        _ gesture: UIGestureRecognizer,
        shouldRequireFailureOf other: UIGestureRecognizer
    ) -> Bool {
        system?.gestureRecognizer?(gesture, shouldRequireFailureOf: other) ?? false
    }
}

/// A navigation bar that belongs to one page and moves with it.
@available(iOS 26.0, *)
private final class PageBar: UINavigationBar {
    /// iPadOS keeps a bar clear of the window buttons only while it touches the window's corner. The bar holds on to that
    /// space, or its back button would jump under them as soon as the page starts to slide.
    private var windowButtonsInset = UIEdgeInsets.zero {
        didSet { if windowButtonsInset != oldValue { safeAreaInsetsDidChange() } }
    }

    override var safeAreaInsets: UIEdgeInsets {
        var insets = super.safeAreaInsets
        insets.left = max(insets.left, windowButtonsInset.left)
        insets.right = max(insets.right, windowButtonsInset.right)
        return insets
    }

    /// Its height is only right once it is in a window.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        invalidateIntrinsicContentSize()
    }

    override func layoutSubviews() {
        if traitCollection.userInterfaceIdiom == .pad, let superview, let window, convert(bounds, to: window).minX == 0 {
            windowButtonsInset = superview.edgeInsets(for: .safeArea(cornerAdaptation: .horizontal))
        }
        super.layoutSubviews()
    }
}

/// The bar of a pushed page: back button, title and an optional menu.
@available(iOS 26.0, *)
private struct PageNavigationBar: UIViewRepresentable {
    let title: String
    let backTitle: String
    let menu: PageMenu?
    let selection: BarSelection?
    let search: PageSearch?
    let goBack: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UINavigationBar {
        let bar = PageBar()
        bar.setContentHuggingPriority(.required, for: .vertical)
        bar.delegate = context.coordinator
        context.coordinator.update(bar)
        return bar
    }

    func updateUIView(_ bar: UINavigationBar, context: Context) {
        context.coordinator.parent = self
        context.coordinator.update(bar)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UINavigationBar, context: Context) -> CGSize? {
        uiView.fittingSize(for: proposal)
    }

    final class Coordinator: NSObject, UINavigationBarDelegate {
        var parent: PageNavigationBar
        private let backItem = UINavigationItem()
        private let pageItem = UINavigationItem()
        private let selectionItem = SelectionNavigationItem()
        private let searchItem = SearchBarButtonItem()
        private var menuItem: UIBarButtonItem?

        init(_ parent: PageNavigationBar) {
            self.parent = parent
            super.init()
            if let menu = parent.menu {
                // Built each time it opens, so the actions always see the page's current state.
                let actions = UIDeferredMenuElement.uncached { [weak self] in $0(self?.menuElements ?? []) }
                let button = UIBarButtonItem(image: UIImage(systemName: "ellipsis"), menu: UIMenu(children: [actions]))
                button.accessibilityLabel = menu.accessibilityLabel
                menuItem = button
            }
        }

        private var menuElements: [UIMenuElement] {
            (parent.menu?.groups ?? []).map { group in
                UIMenu(options: .displayInline, children: group.map { action in
                    UIAction(
                        title: action.title,
                        image: UIImage(systemName: action.systemImage),
                        attributes: action.isDestructive ? .destructive : []
                    ) { _ in action.perform() }
                })
            }
        }

        func update(_ bar: UINavigationBar) {
            backItem.title = parent.backTitle
            pageItem.title = parent.title
            selectionItem.selection = parent.selection
            searchItem.show(parent.search, in: pageItem, beside: menuItem)
            bar.show(parent.selection == nil ? [backItem, pageItem] : [selectionItem])
        }

        /// The stack pops the page, and the bar leaves with it.
        func navigationBar(_ navigationBar: UINavigationBar, shouldPop item: UINavigationItem) -> Bool {
            navigationBar.window?.endEditing(true)
            parent.goBack()
            return false
        }
    }
}

/// The library's own bar: the Library / Folders switch, New Folder and Settings.
@available(iOS 26.0, *)
struct SectionNavigationBar: UIViewRepresentable {
    @Binding var section: LibrarySection
    let isEnabled: Bool
    /// When present, the same bar shows the selection controls.
    let selection: BarSelection?
    let search: PageSearch?
    let newFolder: () -> Void
    let settings: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UINavigationBar {
        let bar = PageBar()
        bar.setContentHuggingPriority(.required, for: .vertical)
        let coordinator = context.coordinator

        let control = UISegmentedControl(items: LibrarySection.allCases.map(\.rawValue))
        control.accessibilityIdentifier = "library-section-picker"
        control.addAction(UIAction { [weak coordinator, weak control] _ in
            guard let coordinator, let control else { return }
            coordinator.parent.section = LibrarySection.allCases[control.selectedSegmentIndex]
        }, for: .valueChanged)
        control.widthAnchor.constraint(equalToConstant: 220).isActive = true
        coordinator.browseItem.titleView = control
        coordinator.control = control

        let settings = UIBarButtonItem(image: UIImage(systemName: "gearshape"), primaryAction: UIAction { [weak coordinator] _ in
            coordinator?.parent.settings()
        })
        settings.image = UIImage(systemName: "gearshape")
        settings.accessibilityLabel = "Settings"
        coordinator.settingsItem = settings

        let newFolder = UIBarButtonItem(primaryAction: UIAction(image: UIImage(systemName: "folder.badge.plus")) { [weak coordinator] _ in
            coordinator?.parent.newFolder()
        })
        newFolder.accessibilityLabel = "New Folder"
        coordinator.newFolderItem = newFolder

        coordinator.searchItem.show(search, in: coordinator.browseItem, beside: settings)
        bar.setItems([coordinator.browseItem], animated: false)
        return bar
    }

    func updateUIView(_ bar: UINavigationBar, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        coordinator.control?.isEnabled = isEnabled
        let index = LibrarySection.allCases.firstIndex(of: section) ?? 0
        if coordinator.control?.selectedSegmentIndex != index { coordinator.control?.selectedSegmentIndex = index }
        let leading = section == .folders ? coordinator.newFolderItem : nil
        if coordinator.browseItem.leftBarButtonItem !== leading {
            coordinator.browseItem.setLeftBarButton(leading, animated: bar.window != nil)
        }
        coordinator.searchItem.show(search, in: coordinator.browseItem, beside: coordinator.settingsItem)
        coordinator.selectionItem.selection = selection
        bar.show([selection == nil ? coordinator.browseItem : coordinator.selectionItem])
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UINavigationBar, context: Context) -> CGSize? {
        uiView.fittingSize(for: proposal)
    }

    final class Coordinator {
        var parent: SectionNavigationBar
        weak var control: UISegmentedControl?
        var newFolderItem: UIBarButtonItem?
        var settingsItem: UIBarButtonItem?
        let browseItem = UINavigationItem()
        let selectionItem = SelectionNavigationItem()
        fileprivate let searchItem = SearchBarButtonItem()
        init(_ parent: SectionNavigationBar) { self.parent = parent }
    }
}

/// Select All, the number selected and close.
@available(iOS 26.0, *)
final class SelectionNavigationItem: UINavigationItem {
    /// Keeps the last selection, so the text stays put while the bar fades back.
    var selection: BarSelection? {
        didSet {
            guard let selection else { return }
            title = selection.title
            toggleAllButton.title = selection.toggleAllTitle
            toggleAllButton.isEnabled = !selection.isToggleAllDisabled
        }
    }

    private let toggleAllButton = UIBarButtonItem()

    init() {
        super.init(title: "")
        toggleAllButton.primaryAction = UIAction(title: "Select All") { [weak self] _ in self?.selection?.toggleAll() }
        let closeButton = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in
            self?.selection?.close()
        })
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        leftBarButtonItem = isPad ? closeButton : toggleAllButton
        rightBarButtonItem = isPad ? toggleAllButton : closeButton
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
}

private extension BarSelection {
    var toggleAllTitle: String { allSelected ? "Deselect All" : "Select All" }
}

private extension UINavigationBar {
    /// Fades to other items once the bar is on screen.
    func show(_ newItems: [UINavigationItem]) {
        guard topItem !== newItems.last else { return }
        guard window != nil else { return setItems(newItems, animated: false) }
        UIView.transition(with: self, duration: 0.2, options: [.transitionCrossDissolve, .allowUserInteraction]) {
            self.setItems(newItems, animated: false)
        }
    }

    func fittingSize(for proposal: ProposedViewSize) -> CGSize {
        let width = proposal.width ?? 390
        return CGSize(width: width, height: sizeThatFits(CGSize(width: width, height: 0)).height)
    }
}

// MARK: - Shared navigation bar items

/// Select All and close, for screens that use the shared navigation bar.
struct SelectionTopBar: ToolbarContent {
    let selection: BarSelection

    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            AppCloseButton(action: selection.close)
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button(selection.toggleAllTitle, action: selection.toggleAll)
                .disabled(selection.isToggleAllDisabled)
        }
    }
}

private struct PageMenuButton: View {
    let menu: PageMenu

    var body: some View {
        Menu {
            ForEach(menu.groups.indices, id: \.self) { index in
                if index > 0 { Divider() }
                ForEach(menu.groups[index], id: \.title) { action in
                    Button(
                        action.title,
                        systemImage: action.systemImage,
                        role: action.isDestructive ? .destructive : nil,
                        action: action.perform
                    )
                }
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel(menu.accessibilityLabel)
    }
}

// MARK: - Page-owned search

/// A page's search: what is typed, and whether the keyboard is up for it.
struct PageSearch {
    @Binding var text: String
    @Binding var isEditing: Bool
    let prompt: String
    let isEnabled: Bool
}

private struct TopBarSearchKey: EnvironmentKey {
    static let defaultValue: PageSearch? = nil
}

private extension EnvironmentValues {
    /// Search for the page's top bar to show. Nil on iPhone, where search sits at the bottom.
    var topBarSearch: PageSearch? {
        get { self[TopBarSearchKey.self] }
        set { self[TopBarSearchKey.self] = newValue }
    }
}

extension View {
    /// Search for a page's documents or folders. With Liquid Glass the page owns its search, for the same reason
    /// it owns its top bar: iOS takes a shared one away as soon as the next page has none.
    /// On iPad the page's top bar shows it, so this goes after the modifier that adds that bar.
    /// - Parameter accessory: Controls at the bottom. They make room while a search is on.
    func pageSearch<Accessory: View>(
        text: Binding<String>,
        prompt: String,
        isEnabled: Bool = true,
        isHidden: Bool,
        @ViewBuilder accessory: () -> Accessory = { EmptyView() }
    ) -> some View {
        modifier(PageSearchModifier(
            text: text, prompt: prompt, isEnabled: isEnabled, isHidden: isHidden, accessory: accessory()
        ))
    }
}

private struct PageSearchModifier<Accessory: View>: ViewModifier {
    @Binding var text: String
    let prompt: String
    let isEnabled: Bool
    let isHidden: Bool
    let accessory: Accessory

    @State private var isEditing = false
    /// Off until the page's own search is used, so a keyboard on another page never moves this one.
    @State private var followsKeyboard = false
    @State private var bottomInset: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion

    private var search: PageSearch {
        PageSearch(text: $text, isEditing: $isEditing, prompt: prompt, isEnabled: isEnabled)
    }

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            let isAtBottom = UIDevice.current.userInterfaceIdiom == .phone
            content
                .environment(\.topBarSearch, isAtBottom || isHidden ? nil : search)
                .appBottomBar {
                    VStack(spacing: 0) {
                        if !isEditing, text.isEmpty {
                            // Out of the way at once, so the search bar never rises across it.
                            accessory.transition(.asymmetric(insertion: .opacity, removal: .identity))
                        }
                        if isAtBottom, !isHidden { bottomSearchBar }
                    }
                    .animation(animation, value: isEditing)
                    .animation(animation, value: text.isEmpty)
                }
                .ignoresSafeArea(isEditing || followsKeyboard ? [] : .keyboard, edges: .bottom)
                .onGeometryChange(for: CGFloat.self, of: { $0.safeAreaInsets.bottom }) { bottomInset = $0 }
                .onChange(of: isEditing) { _, isEditing in if isEditing { followsKeyboard = true } }
                .onDisappear { followsKeyboard = false }
        } else {
            content.librarySearchable(enabled: isEnabled, text: $text, prompt: prompt)
        }
    }

    /// Sits where the system puts search: inset and close to the edge, then full width above the keyboard.
    @available(iOS 26.0, *)
    private var bottomSearchBar: some View {
        PageSearchBar(search: search)
            .padding(.horizontal, isEditing ? 0 : 20)
            .padding(.bottom, isEditing ? 0 : -min(16, bottomInset))
    }

    private var animation: Animation? {
        accessibilityReduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86)
    }
}

/// A page's top bar with its search: inside the bar on iPad, or on a row of its own in a narrow window.
@available(iOS 26.0, *)
struct PageTopBar<Bar: View>: View {
    @Environment(\.topBarSearch) private var search
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @ViewBuilder let bar: (PageSearch?) -> Bar

    var body: some View {
        let isNarrow = horizontalSizeClass == .compact
        VStack(spacing: 0) {
            bar(isNarrow ? nil : search)
            if isNarrow, let search {
                // A search bar has space of its own above the field. The row above already leaves enough.
                PageSearchBar(search: search).padding(.horizontal, 12).padding(.top, -10)
            }
        }
    }
}

@available(iOS 26.0, *)
private struct PageSearchBar: UIViewRepresentable {
    let search: PageSearch

    func makeCoordinator() -> PageSearchField { PageSearchField() }
    func makeUIView(context: Context) -> UISearchBar { context.coordinator.bar }
    func updateUIView(_ bar: UISearchBar, context: Context) { context.coordinator.search = search }

    static func dismantleUIView(_ bar: UISearchBar, coordinator: PageSearchField) { coordinator.search = nil }
}

/// The system's search bar, kept in step with a page's search.
@available(iOS 26.0, *)
private final class PageSearchField: NSObject, UISearchBarDelegate {
    let bar = UISearchBar()

    var search: PageSearch? {
        didSet {
            guard let search else {
                oldValue?.isEditing = false
                return
            }
            if bar.text != search.text { bar.text = search.text }
            if bar.placeholder != search.prompt { bar.placeholder = search.prompt }
            bar.searchTextField.isEnabled = search.isEnabled
        }
    }

    override init() {
        super.init()
        bar.searchBarStyle = .minimal
        bar.delegate = self
        bar.setContentHuggingPriority(.required, for: .vertical)
        // System bars stop growing too. Beyond this size the bar would cover the documents.
        bar.maximumContentSizeCategory = .accessibilityMedium
        let close = UIImage(systemName: "xmark.circle.fill")
        close?.accessibilityLabel = "Close"
        bar.setImage(close, for: .bookmark, state: .normal)
    }

    // Not `searchBarShouldBeginEditing`: UIKit also asks that when a page comes back, without ever starting to edit.
    func searchBarTextDidBeginEditing(_ bar: UISearchBar) {
        search?.isEditing = true
        bar.setShowsCancelButton(true, animated: true)
        // iPad never shows the cancel button, so an empty field gets one of its own.
        bar.showsBookmarkButton = UIDevice.current.userInterfaceIdiom == .pad
    }

    func searchBarTextDidEndEditing(_ bar: UISearchBar) {
        bar.setShowsCancelButton(false, animated: true)
        bar.showsBookmarkButton = false
        search?.isEditing = false
    }

    func searchBar(_ bar: UISearchBar, textDidChange text: String) {
        search?.text = text
    }

    func searchBarSearchButtonClicked(_ bar: UISearchBar) {
        bar.resignFirstResponder()
    }

    func searchBarBookmarkButtonClicked(_ bar: UISearchBar) {
        bar.resignFirstResponder()
    }

    func searchBarCancelButtonClicked(_ bar: UISearchBar) {
        search?.text = ""
        bar.resignFirstResponder()
    }
}

/// Search at the trailing end of a page's top bar.
@available(iOS 26.0, *)
private final class SearchBarButtonItem: UIBarButtonItem {
    private let field = PageSearchField()

    override init() {
        super.init()
        let container = UIView()
        let bar = field.bar
        bar.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(bar)
        NSLayoutConstraint.activate([
            // Room for the longest prompt next to the close button.
            container.widthAnchor.constraint(equalToConstant: 272),
            container.heightAnchor.constraint(equalToConstant: 44),
            bar.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            bar.centerYAnchor.constraint(equalTo: container.centerYAnchor)
        ])
        customView = container
        // The search bar draws its own glass.
        hidesSharedBackground = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func show(_ search: PageSearch?, in item: UINavigationItem, beside other: UIBarButtonItem?) {
        field.search = search
        let items = [search == nil ? nil : self, other].compactMap { $0 }
        if item.rightBarButtonItems ?? [] != items { item.rightBarButtonItems = items }
    }
}

// MARK: - Bottom bars

/// Import Photos and Scan, floating above the library.
struct DocumentCreationBar: View {
    let isDisabled: Bool
    let importPhotos: () -> Void
    let scan: () -> Void

    var body: some View {
        Group {
            if #available(iOS 26.0, *) {
                GlassEffectContainer(spacing: 12) { buttons(height: 38, scanPadding: 14) }
            } else {
                buttons(height: 56, scanPadding: 24)
            }
        }
        .disabled(isDisabled)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    private func buttons(height: CGFloat, scanPadding: CGFloat) -> some View {
        HStack(spacing: 12) {
            Button(action: importPhotos) {
                Image(systemName: "photo.on.rectangle")
                    .font(.system(size: 19, weight: .semibold))
                    .frame(width: height, height: height)
            }
            .appSecondaryCircularButtonStyle()
            .accessibilityLabel("Import Photos")
            .accessibilityHint("Select one or more photos to create a document")

            Button(action: scan) {
                Label("Scan Document", systemImage: "document.viewfinder")
                    .font(.headline)
                    .frame(height: height)
                    .padding(.horizontal, scanPadding)
            }
            .appProminentButtonStyle()
        }
    }
}

/// Move and Delete, in the place Photos and Files put them.
struct SelectionActionBar: ToolbarContent {
    let isDisabled: Bool
    let move: () -> Void
    let delete: () -> Void

    var body: some ToolbarContent {
        ToolbarItem(placement: .bottomBar) {
            Button(action: move) {
                HStack(spacing: 7) {
                    Image(systemName: "folder")
                    Text("Move")
                }
                .padding(.horizontal, 6)
            }
            .disabled(isDisabled)
        }
        if #available(iOS 26.0, *) {
            ToolbarSpacer(.flexible, placement: .bottomBar)
        } else {
            ToolbarItem(placement: .bottomBar) { Spacer() }
        }
        ToolbarItem(placement: .bottomBar) {
            Button("Delete", systemImage: "trash", role: .destructive, action: delete)
                .tint(.red)
                .disabled(isDisabled)
        }
    }
}

// MARK: - Content pieces

/// The newest page in a folder, a lock if it is secure, or a folder glyph if it is empty.
struct FolderThumbnail: View {
    let summary: FolderSummary
    var isAuthenticating = false

    @ViewBuilder
    var body: some View {
        if summary.folder.isSecure {
            placeholder {
                if isAuthenticating {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "lock.fill")
                }
            }
        } else if let newest = summary.newestDocuments.first {
            DocumentThumbnail(url: newest.previewURL, cornerRadius: 5)
                .overlay {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(Color(uiColor: .separator).opacity(0.5), lineWidth: 0.5)
                }
        } else {
            placeholder { Image(systemName: "folder") }
        }
    }

    private func placeholder<Glyph: View>(@ViewBuilder _ glyph: () -> Glyph) -> some View {
        RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill(Color(.tertiarySystemFill))
            .overlay { glyph().font(.system(size: 17, weight: .medium)).foregroundStyle(Color.secondary) }
    }
}
