import CoreGraphics
import Foundation
import IOKit
import IOKit.graphics
import MacToolsPluginKit

enum Arm64DDCServiceMatcher {
    struct CandidateService {
        let service: CFTypeRef
        let name: String?
        let vendorNumber: UInt32?
        let serialNumber: UInt32?
        let productID: UInt32?
        let manufactureYear: UInt32?
        let manufactureWeek: UInt32?
        let location: String?
        let ioDisplayLocation: String?
        let edidUUID: String?
        let serviceLocation: Int

        init(
            service: CFTypeRef,
            name: String? = nil,
            vendorNumber: UInt32? = nil,
            serialNumber: UInt32? = nil,
            productID: UInt32? = nil,
            manufactureYear: UInt32? = nil,
            manufactureWeek: UInt32? = nil,
            location: String? = nil,
            ioDisplayLocation: String? = nil,
            edidUUID: String? = nil,
            serviceLocation: Int = 0
        ) {
            self.service = service
            self.name = name
            self.vendorNumber = vendorNumber
            self.serialNumber = serialNumber
            self.productID = productID
            self.manufactureYear = manufactureYear
            self.manufactureWeek = manufactureWeek
            self.location = location
            self.ioDisplayLocation = ioDisplayLocation
            self.edidUUID = edidUUID
            self.serviceLocation = serviceLocation
        }
    }

    static func resolveServices(for displays: [DisplayInfo]) -> [CGDirectDisplayID: CFTypeRef] {
        guard displays.contains(where: { !$0.isBuiltin }) else { return [:] }
        return resolveServices(for: displays, candidates: discoverCandidates())
    }

    static func resolveServices(
        for displays: [DisplayInfo],
        candidates: [CandidateService],
        readDisplayInfo: (CGDirectDisplayID) -> NSDictionary? = displayInfoDictionary,
        readFramebufferLocation: (CGDirectDisplayID) -> String? = framebufferLocation
    ) -> [CGDirectDisplayID: CFTypeRef] {
        guard !candidates.isEmpty else { return [:] }
        let metadata = displays.compactMap { display -> DisplayMetadata? in
            guard !display.isBuiltin else { return nil }
            let dictionary = readDisplayInfo(display.id)
            return DisplayMetadata(
                info: display,
                attributes: DisplayAttributes(dictionary),
                location: (dictionary?[kIODisplayLocationKey] as? String) ?? readFramebufferLocation(display.id),
                normalizedName: normalizedDisplayName(display.name)
            )
        }
        let scoredMatches = scoredCandidateMatches(for: metadata, candidates: candidates)
        var matches: [CGDirectDisplayID: CFTypeRef] = [:]
        var usedCandidateIndexes: Set<Int> = []

        for match in scoredMatches {
            guard
                matches[match.displayID] == nil,
                !usedCandidateIndexes.contains(match.candidateIndex)
            else {
                continue
            }

            matches[match.displayID] = candidates[match.candidateIndex].service
            usedCandidateIndexes.insert(match.candidateIndex)
        }

        assignRemainingServicesByStableOrder(
            displays: metadata,
            candidates: candidates,
            matches: &matches,
            usedCandidateIndexes: usedCandidateIndexes
        )

        return matches
    }

    private static func assignRemainingServicesByStableOrder(
        displays: [DisplayMetadata],
        candidates: [CandidateService],
        matches: inout [CGDirectDisplayID: CFTypeRef],
        usedCandidateIndexes: Set<Int>
    ) {
        let unmatchedDisplays = displays
            .filter { matches[$0.info.id] == nil }
            .sorted(by: stableDisplaySort)
        let unusedCandidates = candidates.indices
            .filter { !usedCandidateIndexes.contains($0) && isExternalCandidate(candidates[$0]) }
            .map { candidates[$0] }
            .sorted(by: stableCandidateSort)

        guard
            !unmatchedDisplays.isEmpty,
            unmatchedDisplays.count == unusedCandidates.count
        else {
            return
        }

        for (display, candidate) in zip(unmatchedDisplays, unusedCandidates) {
            matches[display.info.id] = candidate.service
        }
    }

    private static func discoverCandidates() -> [CandidateService] {
        var iterator = io_iterator_t()
        guard IOServiceGetMatchingServices(
            kIOMainPortDefault,
            IOServiceNameMatching("DCPAVServiceProxy"),
            &iterator
        ) == KERN_SUCCESS else {
            return []
        }

        defer {
            IOObjectRelease(iterator)
        }

        var result: [CandidateService] = []
        var serviceLocation = 0

        while case let service = IOIteratorNext(iterator), service != 0 {
            defer {
                IOObjectRelease(service)
            }

            guard let avService = PrivateDDCBridge.createService(with: service) else {
                continue
            }

            let location = searchedProperty(
                key: "Location",
                service: service
            ) as? String
            guard location?.localizedCaseInsensitiveContains("external") ?? true else {
                continue
            }

            let nearbyDisplayProperties = nearbyDisplayProperties(for: service) ?? [:]
            let serviceDisplayAttributes = searchedProperty(
                key: "DisplayAttributes",
                service: service
            ) as? [String: Any]
            let displayAttributes = serviceDisplayAttributes ?? nearbyDisplayProperties["DisplayAttributes"] as? [String: Any]
            let productAttributes = displayAttributes?["ProductAttributes"] as? [String: Any]

            serviceLocation += 1
            result.append(
                CandidateService(
                    service: avService,
                    name: productAttributes?["ProductName"] as? String,
                    vendorNumber: numericValue(productAttributes?["LegacyManufacturerID"])
                        ?? numericValue(productAttributes?["ManufacturerID"]),
                    serialNumber: numericValue(productAttributes?["SerialNumber"]),
                    productID: numericValue(productAttributes?["ProductID"]),
                    manufactureYear: numericValue(productAttributes?["YearOfManufacture"]),
                    manufactureWeek: numericValue(productAttributes?["WeekOfManufacture"]),
                    location: location,
                    ioDisplayLocation: (searchedProperty(
                        key: kIODisplayLocationKey,
                        service: service
                    ) as? String) ?? servicePathKey(for: service),
                    edidUUID: (searchedProperty(
                        key: "EDID UUID",
                        service: service
                    ) as? String) ?? nearbyDisplayProperties["EDID UUID"] as? String
                        ?? nearbyDisplayProperties["IOMFBUUID"] as? String,
                    serviceLocation: serviceLocation
                )
            )
        }

        return result
    }

    private struct DisplayMetadata {
        let info: DisplayInfo
        let attributes: DisplayAttributes
        let location: String?
        let normalizedName: String
    }

    private struct DisplayAttributes {
        let serial: Int64?
        let vendor: Int64?
        let product: Int64?
        let year: Int64?
        let week: Int64?
        let edidVendorPrefix: String?
        let edidTokens: [String]

        init(_ dictionary: NSDictionary?) {
            serial = dictionary?[kDisplaySerialNumber] as? Int64
            vendor = dictionary?[kDisplayVendorID] as? Int64
            product = dictionary?[kDisplayProductID] as? Int64
            year = dictionary?[kDisplayYearOfManufacture] as? Int64
            week = dictionary?[kDisplayWeekOfManufacture] as? Int64
            edidVendorPrefix = vendor.flatMap { uuidToken(UInt16(clamping: $0), byteSwapped: false) }

            var tokens: [String] = []
            if let product, let token = uuidToken(UInt16(clamping: product), byteSwapped: true) {
                tokens.append(token)
            }
            if let week, let year, let token = manufactureDateToken(week: week, year: year) {
                tokens.append(token)
            }
            if let horizontal = dictionary?[kDisplayHorizontalImageSize] as? Int64,
               let vertical = dictionary?[kDisplayVerticalImageSize] as? Int64,
               let token = imageSizeToken(horizontal: horizontal, vertical: vertical) {
                tokens.append(token)
            }
            edidTokens = tokens
        }
    }

    private struct ScoredCandidateMatch {
        let displayID: CGDirectDisplayID
        let candidateIndex: Int
        let score: Int
    }

    private static func scoredCandidateMatches(
        for displays: [DisplayMetadata],
        candidates: [CandidateService]
    ) -> [ScoredCandidateMatch] {
        var scoredMatches: [ScoredCandidateMatch] = []

        for display in displays {
            for index in candidates.indices {
                let candidate = candidates[index]
                let score = matchScore(display: display, candidate: candidate)
                guard score >= 4 else {
                    continue
                }

                scoredMatches.append(
                    ScoredCandidateMatch(
                        displayID: display.info.id,
                        candidateIndex: index,
                        score: score
                    )
                )
            }
        }

        return scoredMatches.sorted {
            if $0.score == $1.score {
                if $0.displayID == $1.displayID {
                    return candidates[$0.candidateIndex].serviceLocation < candidates[$1.candidateIndex].serviceLocation
                }

                return $0.displayID < $1.displayID
            }

            return $0.score > $1.score
        }
    }

    private static func stableDisplaySort(_ lhs: DisplayMetadata, _ rhs: DisplayMetadata) -> Bool {
        let lhsLocation = lhs.location ?? ""
        let rhsLocation = rhs.location ?? ""

        if lhsLocation != rhsLocation {
            return lhsLocation < rhsLocation
        }

        return lhs.info.id < rhs.info.id
    }

    private static func isExternalCandidate(_ candidate: CandidateService) -> Bool {
        guard let location = candidate.location?.trimmingCharacters(in: .whitespacesAndNewlines) else {
            return false
        }

        return location.localizedCaseInsensitiveCompare("External") == .orderedSame
    }

    private static func stableCandidateSort(_ lhs: CandidateService, _ rhs: CandidateService) -> Bool {
        let lhsLocation = lhs.ioDisplayLocation ?? ""
        let rhsLocation = rhs.ioDisplayLocation ?? ""

        if lhsLocation != rhsLocation {
            return lhsLocation < rhsLocation
        }

        return lhs.serviceLocation < rhs.serviceLocation
    }

    private static func matchScore(display: DisplayMetadata, candidate: CandidateService) -> Int {
        var score = 0

        if let displayLocation = display.location,
           let candidateLocation = candidate.ioDisplayLocation,
           !displayLocation.isEmpty,
           displayLocation == candidateLocation {
            score += 12
        }

        score += edidMatchScore(attributes: display.attributes, edidUUID: candidate.edidUUID)

        if let serialNumber = display.info.serialNumber, serialNumber != 0, serialNumber == candidate.serialNumber {
            score += 10
        }

        if let vendorNumber = display.info.vendorNumber,
           let candidateVendorNumber = candidate.vendorNumber,
           vendorNumber == candidateVendorNumber {
            score += 3
        }

        if let modelNumber = display.info.modelNumber,
           let productID = candidate.productID,
           modelNumber == productID {
            score += 6
        }

        score += displayAttributesMatchScore(display.attributes, candidate: candidate)

        if let name = candidate.name,
           normalizedDisplayName(name) == display.normalizedName {
            score += 2
        }

        if let location = candidate.location, location.localizedCaseInsensitiveContains("external") {
            score += 1
        }

        return score
    }

    private static func edidMatchScore(attributes: DisplayAttributes, edidUUID: String?) -> Int {
        guard let edidUUID, !edidUUID.isEmpty else { return 0 }
        let uppercaseUUID = edidUUID.uppercased()
        var score = 0

        if let prefix = attributes.edidVendorPrefix, uppercaseUUID.hasPrefix(prefix) {
            score += 2
        }
        for token in attributes.edidTokens where uppercaseUUID.contains(token) {
            score += 2
        }

        return score
    }

    private static func displayAttributesMatchScore(
        _ attributes: DisplayAttributes,
        candidate: CandidateService
    ) -> Int {
        var score = 0

        if let serialNumber = attributes.serial,
           serialNumber > 0,
           UInt32(clamping: serialNumber) == candidate.serialNumber {
            score += 10
        }

        if let vendorID = attributes.vendor,
           vendorID > 0,
           UInt32(clamping: vendorID) == candidate.vendorNumber {
            score += 3
        }

        if let productID = attributes.product,
           productID > 0,
           UInt32(clamping: productID) == candidate.productID {
            score += 6
        }

        if let year = attributes.year,
           year > 0,
           UInt32(clamping: year) == candidate.manufactureYear {
            score += 2
        }

        if let week = attributes.week,
           week > 0,
           UInt32(clamping: week) == candidate.manufactureWeek {
            score += 2
        }

        return score
    }

    private static func uuidToken(_ value: UInt16, byteSwapped: Bool) -> String? {
        if value == 0 {
            return nil
        }

        let normalizedValue = byteSwapped ? value.byteSwapped : value
        return String(format: "%04X", normalizedValue)
    }

    private static func manufactureDateToken(week: Int64, year: Int64) -> String? {
        let normalizedWeek = UInt8(clamping: week)
        let normalizedYear = UInt8(clamping: year - 1990)
        guard normalizedWeek != 0 || normalizedYear != 0 else {
            return nil
        }

        return String(format: "%02X%02X", normalizedWeek, normalizedYear)
    }

    private static func imageSizeToken(horizontal: Int64, vertical: Int64) -> String? {
        let normalizedHorizontal = UInt8(clamping: horizontal / 10)
        let normalizedVertical = UInt8(clamping: vertical / 10)
        guard normalizedHorizontal != 0 || normalizedVertical != 0 else {
            return nil
        }

        return String(format: "%02X%02X", normalizedHorizontal, normalizedVertical)
    }

    private static func normalizedDisplayName(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func numericValue(_ value: Any?) -> UInt32? {
        switch value {
        case let value as UInt32:
            return value == 0 ? nil : value
        case let value as UInt64:
            guard value <= UInt64(UInt32.max) else {
                return nil
            }

            return value == 0 ? nil : UInt32(value)
        case let value as Int:
            guard value > 0, value <= Int(UInt32.max) else {
                return nil
            }

            return UInt32(value)
        case let value as String:
            let normalizedValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return UInt32(normalizedValue) ?? eisaManufacturerID(normalizedValue)
        default:
            return nil
        }
    }

    private static func eisaManufacturerID(_ value: String) -> UInt32? {
        let characters = Array(value.uppercased())
        guard characters.count == 3 else {
            return nil
        }

        var encodedValue: UInt32 = 0
        for character in characters {
            guard
                let scalar = character.unicodeScalars.first,
                scalar.value >= 65,
                scalar.value <= 90
            else {
                return nil
            }

            encodedValue = (encodedValue << 5) | UInt32(scalar.value - 64)
        }

        return encodedValue == 0 ? nil : encodedValue
    }

    static func displayInfoDictionary(for displayID: CGDirectDisplayID) -> NSDictionary? {
        guard let createInfoDictionary = PrivateDDCBridge.coreDisplayCreateInfoDictionary else {
            return nil
        }

        return createInfoDictionary(displayID)?.takeRetainedValue() as NSDictionary?
    }

    private static func framebufferLocation(for displayID: CGDirectDisplayID) -> String? {
        guard let service = PrivateDDCBridge.framebufferService(for: displayID) else {
            return nil
        }

        return servicePathKey(for: service)
    }

    private static func nearbyDisplayProperties(for service: io_service_t) -> [String: Any]? {
        guard let pathKey = servicePathKey(for: service) else {
            return nil
        }

        let displayServiceNames = [
            "AppleCLCD2",
            "IOMobileFramebufferShim"
        ]

        for serviceName in displayServiceNames {
            if let properties = nearbyDisplayProperties(
                serviceName: serviceName,
                pathKey: pathKey
            ) {
                return properties
            }
        }

        return nil
    }

    private static func nearbyDisplayProperties(
        serviceName: String,
        pathKey: String
    ) -> [String: Any]? {
        var iterator = io_iterator_t()
        guard IOServiceGetMatchingServices(
            kIOMainPortDefault,
            IOServiceNameMatching(serviceName),
            &iterator
        ) == KERN_SUCCESS else {
            return nil
        }

        defer {
            IOObjectRelease(iterator)
        }

        while case let displayService = IOIteratorNext(iterator), displayService != 0 {
            defer {
                IOObjectRelease(displayService)
            }

            guard servicePathKey(for: displayService) == pathKey else {
                continue
            }

            var properties: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(
                displayService,
                &properties,
                kCFAllocatorDefault,
                0
            ) == KERN_SUCCESS else {
                continue
            }

            return properties?.takeRetainedValue() as? [String: Any]
        }

        return nil
    }

    private static func servicePathKey(for service: io_service_t) -> String? {
        guard
            let unmanagedPath = IORegistryEntryCopyPath(service, kIOServicePlane),
            let path = unmanagedPath.takeRetainedValue() as String?
        else {
            return nil
        }

        let pattern = #"(?:^|/)disp(?:ext)?\d+(?=[@:/])"#
        guard let range = path.range(of: pattern, options: .regularExpression) else {
            return nil
        }

        return String(path[range]).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    private static func searchedProperty(key: String, service: io_service_t) -> AnyObject? {
        IORegistryEntrySearchCFProperty(
            service,
            kIOServicePlane,
            key as CFString,
            kCFAllocatorDefault,
            IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)
        )
    }
}

private extension UInt16 {
    init(clamping value: Int64) {
        if value < 0 {
            self = 0
        } else if value > Int64(UInt16.max) {
            self = UInt16.max
        } else {
            self = UInt16(value)
        }
    }
}

private extension UInt8 {
    init(clamping value: Int64) {
        if value < 0 {
            self = 0
        } else if value > Int64(UInt8.max) {
            self = UInt8.max
        } else {
            self = UInt8(value)
        }
    }
}

private extension UInt32 {
    init(clamping value: Int) {
        if value < 0 {
            self = 0
        } else if value > Int(UInt32.max) {
            self = UInt32.max
        } else {
            self = UInt32(value)
        }
    }
}
