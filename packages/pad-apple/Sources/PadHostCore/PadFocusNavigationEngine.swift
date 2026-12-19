#if os(macOS)
import CoreGraphics
import Foundation
import PadProtocol

/// Pure value representation of a focusable macOS accessibility control.
public struct PadFocusCandidate: Equatable, Sendable {
    public let id: String
    public let title: String
    public let role: PadFocusElementRole
    /// Global screen bounds in top-left Accessibility coordinates.
    public let frame: CGRect
    public let isEnabled: Bool
    public let isSystemFocused: Bool
    public let isDefaultAction: Bool

    public init(
        id: String,
        title: String,
        role: PadFocusElementRole,
        frame: CGRect,
        isEnabled: Bool = true,
        isSystemFocused: Bool = false,
        isDefaultAction: Bool = false
    ) {
        self.id = id
        self.title = title
        self.role = role
        self.frame = frame
        self.isEnabled = isEnabled
        self.isSystemFocused = isSystemFocused
        self.isDefaultAction = isDefaultAction
    }
}

/// Deterministic spatial navigation, deduplication, and selection engine for focus navigation.
enum PadFocusNavigationEngine {
    static let maxElements = 200
    private static let rowBucketTolerance: CGFloat = 14

    static func deduplicateAndSort(_ raw: [PadFocusCandidate], windowBounds: CGRect?) -> [PadFocusCandidate] {
        let clipBounds = windowBounds?.insetBy(dx: -4, dy: -4)
        var filtered: [PadFocusCandidate] = []
        filtered.reserveCapacity(raw.count)

        for candidate in raw {
            let rect = candidate.frame
            guard isFinite(rect), rect.width >= 8, rect.height >= 8 else { continue }
            if let clipBounds {
                let overlap = rect.intersection(clipBounds)
                guard !overlap.isNull, overlap.width * overlap.height >= 16 else { continue }
            }
            filtered.append(candidate)
        }

        // Deduplicate near-identical overlapping frames, keeping the highest-priority descriptor.
        var deduped: [PadFocusCandidate] = []
        deduped.reserveCapacity(filtered.count)
        for candidate in filtered {
            if let existingIndex = deduped.firstIndex(where: { isDuplicateFrame($0.frame, candidate.frame) }) {
                if candidatePriority(candidate) > candidatePriority(deduped[existingIndex]) {
                    deduped[existingIndex] = candidate
                }
            } else {
                deduped.append(candidate)
            }
        }

        var sorted = deduped.sorted { lhs, rhs in
            let lRect = lhs.frame
            let rRect = rhs.frame
            if abs(lRect.midY - rRect.midY) <= rowBucketTolerance {
                if abs(lRect.midX - rRect.midX) > 1 {
                    return lRect.midX < rRect.midX
                }
                return lhs.id < rhs.id
            }
            return lRect.midY < rRect.midY
        }

        if sorted.count > maxElements {
            // Preserve default action and text input candidates when trimming dense pages.
            var keptIndices = Set<Int>()
            for (index, item) in sorted.enumerated() where item.isDefaultAction || item.role.isTextInput {
                keptIndices.insert(index)
            }
            if keptIndices.count > maxElements {
                let prioritized = keptIndices.sorted().prefix(maxElements)
                sorted = prioritized.map { sorted[$0] }
            } else {
                for index in sorted.indices where keptIndices.count < maxElements {
                    keptIndices.insert(index)
                }
                sorted = keptIndices.sorted().map { sorted[$0] }
            }
        }

        return sorted
    }

    static func initialSelectionIndex(in candidates: [PadFocusCandidate]) -> Int? {
        guard !candidates.isEmpty else { return nil }
        if let index = candidates.firstIndex(where: \.isDefaultAction) {
            return index
        }
        if let index = candidates.firstIndex(where: \.isSystemFocused) {
            return index
        }
        if let index = candidates.firstIndex(where: { $0.role == .button || $0.role == .textInput }) {
            return index
        }
        return 0
    }

    static func nextIndex(
        from currentIndex: Int,
        direction: PadFocusDirection,
        in candidates: [PadFocusCandidate]
    ) -> Int? {
        guard !candidates.isEmpty else { return nil }
        guard candidates.indices.contains(currentIndex) else {
            return initialSelectionIndex(in: candidates)
        }
        guard candidates.count > 1 else { return nil }

        switch direction {
        case .next:
            return (currentIndex + 1) % candidates.count
        case .previous:
            return (currentIndex - 1 + candidates.count) % candidates.count
        case .up, .down, .left, .right:
            let origin = candidates[currentIndex].frame
            var bestConeIndex: Int?
            var bestConeScore = CGFloat.greatestFiniteMagnitude
            var bestFallbackIndex: Int?
            var bestFallbackScore = CGFloat.greatestFiniteMagnitude

            for (index, candidate) in candidates.enumerated() where index != currentIndex {
                let target = candidate.frame
                guard let metrics = directionalMetrics(from: origin, to: target, direction: direction) else {
                    continue
                }
                let inCone = metrics.orthogonalOverlap > 0 || metrics.orthogonalGap <= metrics.primary * 1.25
                if inCone {
                    let score = metrics.primary + metrics.orthogonalGap * 2.5 + metrics.centerOrtho * 0.25
                    if score < bestConeScore {
                        bestConeScore = score
                        bestConeIndex = index
                    }
                } else {
                    let score = metrics.primary + metrics.orthogonalGap * 3.5 + metrics.centerOrtho * 0.5
                    if score < bestFallbackScore {
                        bestFallbackScore = score
                        bestFallbackIndex = index
                    }
                }
            }
            return bestConeIndex ?? bestFallbackIndex
        }
    }

    static func nextTextInputIndex(from currentIndex: Int?, in candidates: [PadFocusCandidate]) -> Int? {
        let inputIndices = candidates.indices.filter { candidates[$0].role.isTextInput }
        guard !inputIndices.isEmpty else { return nil }
        if let currentIndex, let position = inputIndices.firstIndex(of: currentIndex) {
            return inputIndices[(position + 1) % inputIndices.count]
        }
        // Favor the largest composer/editor box, breaking ties toward lower screen position.
        return inputIndices.max { lhs, rhs in
            let lFrame = candidates[lhs].frame
            let rFrame = candidates[rhs].frame
            let lArea = min(lFrame.width, 900) * min(lFrame.height, 300)
            let rArea = min(rFrame.width, 900) * min(rFrame.height, 300)
            if abs(lArea - rArea) > 1 {
                return lArea < rArea
            }
            return lFrame.midY < rFrame.midY
        }
    }

    static func matchPreviousSelection(
        previous: PadFocusCandidate?,
        in candidates: [PadFocusCandidate]
    ) -> Int? {
        guard !candidates.isEmpty else { return nil }
        guard let previous else {
            return initialSelectionIndex(in: candidates)
        }
        let prevCenter = CGPoint(x: previous.frame.midX, y: previous.frame.midY)

        if let bestExact = bestMatch(
            in: candidates,
            maxDistance: 40,
            near: prevCenter,
            predicate: { $0.role == previous.role && $0.title == previous.title }
        ) {
            return bestExact
        }
        if let bestRole = bestMatch(
            in: candidates,
            maxDistance: 20,
            near: prevCenter,
            predicate: { $0.role == previous.role }
        ) {
            return bestRole
        }
        return initialSelectionIndex(in: candidates)
    }

    private struct DirectionalMetrics {
        let primary: CGFloat
        let orthogonalOverlap: CGFloat
        let orthogonalGap: CGFloat
        let centerOrtho: CGFloat
    }

    private static func directionalMetrics(
        from origin: CGRect,
        to target: CGRect,
        direction: PadFocusDirection
    ) -> DirectionalMetrics? {
        switch direction {
        case .right:
            guard target.midX > origin.midX + 2 || target.minX >= origin.maxX - 2 else { return nil }
            let primary = max(1, target.midX - origin.midX)
            let overlap = min(origin.maxY, target.maxY) - max(origin.minY, target.minY)
            let gap = overlap > 0 ? 0 : max(0, max(origin.minY - target.maxY, target.minY - origin.maxY))
            return DirectionalMetrics(primary: primary, orthogonalOverlap: overlap, orthogonalGap: gap, centerOrtho: abs(target.midY - origin.midY))
        case .left:
            guard target.midX < origin.midX - 2 || target.maxX <= origin.minX + 2 else { return nil }
            let primary = max(1, origin.midX - target.midX)
            let overlap = min(origin.maxY, target.maxY) - max(origin.minY, target.minY)
            let gap = overlap > 0 ? 0 : max(0, max(origin.minY - target.maxY, target.minY - origin.maxY))
            return DirectionalMetrics(primary: primary, orthogonalOverlap: overlap, orthogonalGap: gap, centerOrtho: abs(target.midY - origin.midY))
        case .down:
            guard target.midY > origin.midY + 2 || target.minY >= origin.maxY - 2 else { return nil }
            let primary = max(1, target.midY - origin.midY)
            let overlap = min(origin.maxX, target.maxX) - max(origin.minX, target.minX)
            let gap = overlap > 0 ? 0 : max(0, max(origin.minX - target.maxX, target.minX - origin.maxX))
            return DirectionalMetrics(primary: primary, orthogonalOverlap: overlap, orthogonalGap: gap, centerOrtho: abs(target.midX - origin.midX))
        case .up:
            guard target.midY < origin.midY - 2 || target.maxY <= origin.minY + 2 else { return nil }
            let primary = max(1, origin.midY - target.midY)
            let overlap = min(origin.maxX, target.maxX) - max(origin.minX, target.minX)
            let gap = overlap > 0 ? 0 : max(0, max(origin.minX - target.maxX, target.minX - origin.maxX))
            return DirectionalMetrics(primary: primary, orthogonalOverlap: overlap, orthogonalGap: gap, centerOrtho: abs(target.midX - origin.midX))
        case .next, .previous:
            return nil
        }
    }

    private static func bestMatch(
        in candidates: [PadFocusCandidate],
        maxDistance: CGFloat,
        near center: CGPoint,
        predicate: (PadFocusCandidate) -> Bool
    ) -> Int? {
        var bestIndex: Int?
        var bestDistance = maxDistance
        for (index, candidate) in candidates.enumerated() where predicate(candidate) {
            let dist = hypot(candidate.frame.midX - center.x, candidate.frame.midY - center.y)
            if dist <= bestDistance {
                bestDistance = dist
                bestIndex = index
            }
        }
        return bestIndex
    }

    private static func isDuplicateFrame(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
        if abs(lhs.midX - rhs.midX) <= 6,
           abs(lhs.midY - rhs.midY) <= 6,
           abs(lhs.width - rhs.width) <= 8,
           abs(lhs.height - rhs.height) <= 8 {
            return true
        }
        let intersection = lhs.intersection(rhs)
        guard !intersection.isNull else { return false }
        let interArea = intersection.width * intersection.height
        let unionArea = lhs.width * lhs.height + rhs.width * rhs.height - interArea
        guard unionArea > 0 else { return false }
        return interArea / unionArea > 0.85
    }

    private static func candidatePriority(_ candidate: PadFocusCandidate) -> Int {
        var score = 0
        if candidate.isDefaultAction { score += 1000 }
        if candidate.isSystemFocused { score += 100 }
        switch candidate.role {
        case .textInput, .button: score += 40
        case .link, .checkbox, .radioButton, .popUpButton, .tab, .menuItem, .slider: score += 25
        case .listItem: score += 10
        case .other: break
        }
        let trimmed = candidate.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty && trimmed != candidate.role.displayName {
            score += 20
        }
        if candidate.isEnabled { score += 5 }
        return score
    }

    private static func isFinite(_ rect: CGRect) -> Bool {
        rect.origin.x.isFinite && rect.origin.y.isFinite && rect.size.width.isFinite && rect.size.height.isFinite
    }
}
#endif
