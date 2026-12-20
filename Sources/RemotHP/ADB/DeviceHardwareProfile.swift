import Foundation
import CoreGraphics

// MARK: - mDNS Wireless Discovery

public enum MDNSServiceKind: String, Codable, Equatable, Sendable {
    case tlsConnect = "_adb-tls-connect._tcp"
    case tlsPairing = "_adb-tls-pairing._tcp"
    case tcpLegacy = "_adb._tcp"
}

public struct MDNSService: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let instanceName: String
    public let kind: MDNSServiceKind
    public let host: String
    public let port: Int

    public init(instanceName: String, kind: MDNSServiceKind, host: String, port: Int) {
        self.id = "\(kind.rawValue)::\(host):\(port)"
        self.instanceName = instanceName
        self.kind = kind
        self.host = host
        self.port = port
    }

    public var address: String { "\(host):\(port)" }
}

// MARK: - Device Form Factor & Display Models

public enum DeviceFormFactor: String, Codable, Equatable, Sendable {
    case standardPhone
    case foldableCover
    case foldableInner
    case flipPhone
    case tablet

    public var displayLabel: String {
        switch self {
        case .standardPhone: return "Phone"
        case .foldableCover: return "Fold • Cover"
        case .foldableInner: return "Fold • Main"
        case .flipPhone: return "Flip"
        case .tablet: return "Tablet"
        }
    }

    /// Ideal macOS corner radius matching the physical screen silhouette.
    public var screenCornerRadius: CGFloat {
        switch self {
        case .standardPhone, .flipPhone: return 34
        case .foldableCover: return 28
        case .foldableInner: return 18
        case .tablet: return 20
        }
    }
}

public enum WindowScaleMode: String, CaseIterable, Codable, Equatable, Sendable {
    case fit
    case realSize1to1
    case pixel1to1

    public var shortLabel: String {
        switch self {
        case .fit: return "Fit"
        case .realSize1to1: return "1:1 Real"
        case .pixel1to1: return "1:1 Px"
        }
    }

    public var next: WindowScaleMode {
        switch self {
        case .fit: return .realSize1to1
        case .realSize1to1: return .pixel1to1
        case .pixel1to1: return .fit
        }
    }
}

public struct AndroidDisplayInfo: Identifiable, Equatable, Hashable, Sendable {
    public let id: Int
    public let name: String
    public let width: Int
    public let height: Int
    public let densityDPI: Int
    public let isInternal: Bool

    public init(id: Int, name: String, width: Int, height: Int, densityDPI: Int, isInternal: Bool = true) {
        self.id = id
        self.name = name
        self.width = width
        self.height = height
        self.densityDPI = densityDPI
        self.isInternal = isInternal
    }

    public var aspectRatio: Double {
        guard height > 0 else { return 0 }
        let shortSide = Double(min(width, height))
        let longSide = Double(max(width, height))
        return longSide / max(1, shortSide)
    }

    public var roleLabel: String {
        if id == 0 {
            if aspectRatio < 1.45 {
                return "Main (Inner)"
            }
            return "Display 0"
        }
        if aspectRatio > 2.1 {
            return "Cover (Front)"
        }
        return "Display \(id)"
    }
}

public struct DeviceHardwareProfile: Equatable, Sendable {
    public let manufacturer: String
    public let modelCode: String
    public let marketName: String
    public let physicalWidth: Int
    public let physicalHeight: Int
    public let densityDPI: Int
    public let isFoldableBook: Bool
    public let isFlip: Bool
    public let isTablet: Bool
    public let displays: [AndroidDisplayInfo]

    public init(
        manufacturer: String,
        modelCode: String,
        marketName: String,
        physicalWidth: Int,
        physicalHeight: Int,
        densityDPI: Int,
        isFoldableBook: Bool,
        isFlip: Bool,
        isTablet: Bool,
        displays: [AndroidDisplayInfo]
    ) {
        self.manufacturer = manufacturer
        self.modelCode = modelCode
        self.marketName = marketName
        self.physicalWidth = physicalWidth
        self.physicalHeight = physicalHeight
        self.densityDPI = densityDPI
        self.isFoldableBook = isFoldableBook
        self.isFlip = isFlip
        self.isTablet = isTablet
        self.displays = displays
    }

    /// Physical screen size in millimeters derived from resolution and Android DPI.
    public var physicalSizeMM: CGSize? {
        guard physicalWidth > 0, physicalHeight > 0, densityDPI > 0 else { return nil }
        let widthInches = Double(physicalWidth) / Double(densityDPI)
        let heightInches = Double(physicalHeight) / Double(densityDPI)
        return CGSize(width: widthInches * 25.4, height: heightInches * 25.4)
    }

    /// Infers current form factor from active video dimensions (handles live Fold/Unfold transitions!).
    public func formFactor(forVideoSize videoSize: CGSize) -> DeviceFormFactor {
        let w = videoSize.width > 0 ? videoSize.width : CGFloat(physicalWidth)
        let h = videoSize.height > 0 ? videoSize.height : CGFloat(physicalHeight)
        guard w > 0, h > 0 else { return .standardPhone }

        let ratio = max(w, h) / min(w, h)

        if isFoldableBook {
            // Unfolded inner screen is near-square (ratio ~1.05 - 1.45); cover screen is tall (>1.85)
            return ratio < 1.55 ? .foldableInner : .foldableCover
        }
        if isFlip {
            return .flipPhone
        }
        if isTablet || (ratio < 1.65 && min(w, h) >= 1200) {
            return .tablet
        }
        return .standardPhone
    }

    /// Detects known foldable/flip/tablet models by model code or marketing name.
    public static func detectCapabilities(manufacturer: String, modelCode: String, marketName: String, width: Int, height: Int, dpi: Int) -> (isFoldableBook: Bool, isFlip: Bool, isTablet: Bool, friendlyName: String) {
        let upperModel = modelCode.uppercased()
        let lowerMarket = marketName.lowercased()

        // Samsung Galaxy Z Fold series (Fold 2/3/4/5/6/7: SM-F916, F926, F936, F946, F956, F966, F958)
        let samsungFoldMap: [(prefix: String, name: String)] = [
            ("SM-F916", "Galaxy Z Fold2"),
            ("SM-F926", "Galaxy Z Fold3"),
            ("SM-F936", "Galaxy Z Fold4"),
            ("SM-F946", "Galaxy Z Fold5"),
            ("SM-F956", "Galaxy Z Fold6"),
            ("SM-F958", "Galaxy Z Fold SE"),
            ("SM-F966", "Galaxy Z Fold7")
        ]
        for entry in samsungFoldMap where upperModel.hasPrefix(entry.prefix) {
            return (true, false, false, entry.name)
        }

        // Samsung Galaxy Z Flip series (SM-F700..F766)
        let samsungFlipMap: [(prefix: String, name: String)] = [
            ("SM-F711", "Galaxy Z Flip3"),
            ("SM-F721", "Galaxy Z Flip4"),
            ("SM-F731", "Galaxy Z Flip5"),
            ("SM-F741", "Galaxy Z Flip6"),
            ("SM-F766", "Galaxy Z Flip7")
        ]
        for entry in samsungFlipMap where upperModel.hasPrefix(entry.prefix) {
            return (false, true, false, entry.name)
        }

        // Other book-style foldables (Pixel Fold, OnePlus Open, OPPO Find N, Honor Magic V, Xiaomi Mix Fold, Vivo X Fold)
        let foldKeywords = ["fold", "find n", "magic v", "mix fold", "x fold", "oneplus open", "phantom v fold"]
        if foldKeywords.contains(where: { lowerMarket.contains($0) || upperModel.lowercased().contains($0) }) {
            return (true, false, false, marketName.isEmpty ? modelCode : marketName)
        }

        // Flip phones
        let flipKeywords = ["flip", "razr"]
        if flipKeywords.contains(where: { lowerMarket.contains($0) || upperModel.lowercased().contains($0) }) {
            return (false, true, false, marketName.isEmpty ? modelCode : marketName)
        }

        // Tablets (by name or diagonal > 7.5 inches)
        var isTablet = lowerMarket.contains("tab") || lowerMarket.contains("pad") || upperModel.hasPrefix("SM-X") || upperModel.hasPrefix("SM-T")
        if !isTablet, width > 0, height > 0, dpi > 0 {
            let diagInches = hypot(Double(width) / Double(dpi), Double(height) / Double(dpi))
            if diagInches >= 7.8 {
                isTablet = true
            }
        }

        let cleanName: String
        if !marketName.isEmpty {
            cleanName = marketName
        } else if !manufacturer.isEmpty && !modelCode.isEmpty {
            cleanName = "\(manufacturer.capitalized) \(modelCode)"
        } else {
            cleanName = modelCode.isEmpty ? "Android" : modelCode
        }
        return (false, false, isTablet, cleanName)
    }

    // MARK: - ADB Output Parsers

    public static func parseMDNSServices(_ output: String) -> [MDNSService] {
        var services: [MDNSService] = []
        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, !line.hasPrefix("List of") else { continue }
            let parts = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            guard parts.count >= 3 else { continue }

            let instance = parts[0]
            let serviceType = parts[1]
            let hostPort = parts[2]

            guard let kind = MDNSServiceKind(rawValue: serviceType) else { continue }
            guard let colonIdx = hostPort.lastIndex(of: ":") else { continue }
            let host = String(hostPort[..<colonIdx]).trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            let portStr = String(hostPort[hostPort.index(after: colonIdx)...])
            guard let port = Int(portStr), !host.isEmpty else { continue }

            services.append(MDNSService(instanceName: instance, kind: kind, host: host, port: port))
        }
        return services
    }

    public static func parseWMSize(_ output: String) -> (width: Int, height: Int)? {
        // Prefer "Override size:" if present, else "Physical size:"
        var physical: (Int, Int)?
        var overrideSize: (Int, Int)?

        for line in output.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let range = trimmed.range(of: #"(\d+)x(\d+)"#, options: .regularExpression) else { continue }
            let dims = String(trimmed[range]).split(separator: "x")
            guard dims.count == 2, let w = Int(dims[0]), let h = Int(dims[1]) else { continue }

            if trimmed.lowercased().contains("override") {
                overrideSize = (w, h)
            } else if trimmed.lowercased().contains("physical") {
                physical = (w, h)
            }
        }
        return overrideSize ?? physical
    }

    public static func parseWMDensity(_ output: String) -> Int? {
        var physical: Int?
        var overrideDPI: Int?

        for line in output.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let range = trimmed.range(of: #"\d+"#, options: .regularExpression),
                  let val = Int(trimmed[range]) else { continue }
            if trimmed.lowercased().contains("override") {
                overrideDPI = val
            } else if trimmed.lowercased().contains("physical") {
                physical = val
            }
        }
        return overrideDPI ?? physical
    }

    /// Parses logical displays from `dumpsys display` (`mDisplayId=` / `DisplayDeviceInfo{...}`).
    public static func parseDisplays(_ dumpsysOutput: String, fallbackWidth: Int, fallbackHeight: Int, fallbackDPI: Int) -> [AndroidDisplayInfo] {
        var found: [AndroidDisplayInfo] = []
        var seenIds = Set<Int>()

        // Match patterns like: DisplayDeviceInfo{"Built-in Screen": uniqueId="...", 1812 x 2176, ..., density 374, ...}
        let lines = dumpsysOutput.components(separatedBy: .newlines)
        var currentDisplayId: Int?

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("mDisplayId=") {
                if let idStr = line.split(separator: "=").last, let id = Int(idStr) {
                    currentDisplayId = id
                }
            } else if line.contains("DisplayDeviceInfo{") {
                let id = currentDisplayId ?? found.count
                guard !seenIds.contains(id) else { continue }

                // Extract quoted name
                var name = "Display \(id)"
                if let firstQuote = line.firstIndex(of: "\""),
                   let secondQuote = line[line.index(after: firstQuote)...].firstIndex(of: "\"") {
                    name = String(line[line.index(after: firstQuote)..<secondQuote])
                }

                // Extract W x H
                var w = fallbackWidth
                var h = fallbackHeight
                if let resRange = line.range(of: #"(\d+)\s*x\s*(\d+)"#, options: .regularExpression) {
                    let nums = String(line[resRange]).components(separatedBy: CharacterSet.decimalDigits.inverted).filter { !$0.isEmpty }
                    if nums.count >= 2, let pw = Int(nums[0]), let ph = Int(nums[1]) {
                        w = pw
                        h = ph
                    }
                }

                // Extract density
                var dpi = fallbackDPI
                if let dpiRange = line.range(of: #"density\s+(\d+)"#, options: .regularExpression) {
                    let digits = String(line[dpiRange]).components(separatedBy: CharacterSet.decimalDigits.inverted).joined()
                    if let parsedDPI = Int(digits) { dpi = parsedDPI }
                }

                let isInternal = line.contains("TYPE_INTERNAL") || name.lowercased().contains("built-in") || id == 0
                seenIds.insert(id)
                found.append(AndroidDisplayInfo(id: id, name: name, width: w, height: h, densityDPI: dpi, isInternal: isInternal))
                currentDisplayId = nil
            }
        }

        if found.isEmpty && fallbackWidth > 0 && fallbackHeight > 0 {
            found.append(AndroidDisplayInfo(
                id: 0,
                name: "Built-in Screen",
                width: fallbackWidth,
                height: fallbackHeight,
                densityDPI: fallbackDPI > 0 ? fallbackDPI : 420,
                isInternal: true
            ))
        }

        return found.sorted { $0.id < $1.id }
    }
}
