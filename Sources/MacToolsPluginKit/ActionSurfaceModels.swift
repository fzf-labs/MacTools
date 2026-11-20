import Foundation

public struct ActionSurfaceCatalogItem: Identifiable, Hashable, Sendable {
    public let reference: ActionReference
    public let title: String
    public let subtitle: String?
    public let ownerTitle: String
    public let systemImage: String
    public let availability: ActionAvailability
    public let isSafe: Bool
    public let canOpenOwner: Bool
    public let presentationState: ActionPresentationState?

    public init(
        reference: ActionReference,
        title: String,
        subtitle: String?,
        ownerTitle: String,
        systemImage: String,
        availability: ActionAvailability,
        isSafe: Bool,
        canOpenOwner: Bool = false,
        presentationState: ActionPresentationState? = nil
    ) {
        self.reference = reference
        self.title = title
        self.subtitle = subtitle
        self.ownerTitle = ownerTitle
        self.systemImage = systemImage
        self.availability = availability
        self.isSafe = isSafe
        self.canOpenOwner = canOpenOwner
        self.presentationState = presentationState
    }

    public var id: ActionReference { reference }
}

/// Host bridge for gesture plugins that invoke the same canonical actions used
/// by shortcuts, workflows, and Run Links. Script-like targets should be
/// published as actions instead of adding gesture-specific execution paths, so
/// permission, confirmation, migration, and availability stay shared.
@MainActor
public struct TrackpadActionHostContext {
    private let catalogHandler: () -> [ActionSurfaceCatalogItem]
    private let itemHandler: (ActionReference) -> ActionSurfaceCatalogItem?
    private let migrationHandler: (ActionReference) -> ActionReference?
    private let exportHandler: (ActionReference) -> Bool
    private let restoreHandler: (ActionReference) -> Bool
    private let executionHandler: (ActionReference) -> Void

    public init(
        catalog: @escaping () -> [ActionSurfaceCatalogItem],
        item: @escaping (ActionReference) -> ActionSurfaceCatalogItem?,
        migrate: @escaping (ActionReference) -> ActionReference?,
        canExport: @escaping (ActionReference) -> Bool = { _ in true },
        canRestore: @escaping (ActionReference) -> Bool = { _ in true },
        execute: @escaping (ActionReference) -> Void
    ) {
        self.catalogHandler = catalog
        self.itemHandler = item
        self.migrationHandler = migrate
        self.exportHandler = canExport
        self.restoreHandler = canRestore
        self.executionHandler = execute
    }

    public var catalog: [ActionSurfaceCatalogItem] { catalogHandler() }

    public func item(for reference: ActionReference) -> ActionSurfaceCatalogItem? {
        itemHandler(reference)
    }

    public func migrate(_ reference: ActionReference) -> ActionReference? {
        migrationHandler(reference)
    }

    public func canExport(_ reference: ActionReference) -> Bool {
        exportHandler(reference)
    }

    public func canRestore(_ reference: ActionReference) -> Bool {
        restoreHandler(reference)
    }

    public func execute(_ reference: ActionReference) {
        executionHandler(reference)
    }
}

@MainActor
public protocol TrackpadActionHostContextConsuming: AnyObject {
    var trackpadActionHostContext: TrackpadActionHostContext? { get set }
    func trackpadActionCatalogDidChange()
}

public extension TrackpadActionHostContextConsuming {
    func trackpadActionCatalogDidChange() {}
}

public struct ActionSurfaceAssignmentSummary: Identifiable, Hashable, Sendable {
    public let surfaceID: String
    public let surfaceTitle: String
    public let systemImage: String
    public let detail: String

    public init(
        surfaceID: String,
        surfaceTitle: String,
        systemImage: String,
        detail: String
    ) {
        self.surfaceID = surfaceID
        self.surfaceTitle = surfaceTitle
        self.systemImage = systemImage
        self.detail = detail
    }

    public var id: String { surfaceID }
}

@MainActor
public protocol ActionSurfaceAssignmentSummarizing: AnyObject {
    func actionSurfaceAssignmentSummary(
        for reference: ActionReference
    ) -> ActionSurfaceAssignmentSummary?
}
