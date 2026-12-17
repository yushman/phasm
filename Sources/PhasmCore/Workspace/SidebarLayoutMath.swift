import Foundation

public enum SidebarLayoutMath {
    public static func minHeight(for section: SidebarSection) -> Double {
        if section == .workspaces { return 56 }
        return 140
    }

    public static func currentVisibleFractions(
        for order: [SidebarSection],
        actualHeights: [SidebarSection: Double]?,
        splitBoundsHeight: Double,
        didApplyInitialSplitPositions: Bool,
        visibleSectionWeights: [SidebarSection: Double],
        sectionHeightRatios: [SidebarSection: Double]
    ) -> [SidebarSection: Double] {
        guard !order.isEmpty else { return [:] }
        if didApplyInitialSplitPositions, splitBoundsHeight > 120, let actualHeights {
            let heights = order.map { max(0, actualHeights[$0] ?? 0) }
            let total = heights.reduce(0, +)
            if total > 40 {
                var result: [SidebarSection: Double] = [:]
                for (section, height) in zip(order, heights) {
                    result[section] = height / total
                }
                return result
            }
        }

        let sum = order.reduce(0.0) { $0 + (visibleSectionWeights[$1] ?? sectionHeightRatios[$1] ?? 0.33) }
        var result: [SidebarSection: Double] = [:]
        if sum > 0.01 {
            for section in order {
                result[section] = (visibleSectionWeights[section] ?? sectionHeightRatios[section] ?? 0.33) / sum
            }
        } else {
            let equal = 1.0 / Double(order.count)
            for section in order {
                result[section] = equal
            }
        }
        return result
    }

    public static func rebalanceWeights(
        oldOrder: [SidebarSection],
        newOrder: [SidebarSection],
        canonicalOrder: [SidebarSection],
        currentFractions: [SidebarSection: Double],
        sectionHeightRatios: inout [SidebarSection: Double]
    ) -> [SidebarSection: Double] {
        var nextWeights = currentFractions

        let hiddenSections = oldOrder.filter { !newOrder.contains($0) }
        for section in hiddenSections {
            let freed = nextWeights.removeValue(forKey: section) ?? 0
            if oldOrder.count >= 2, freed > 0.05 {
                sectionHeightRatios[section] = min(max(freed, 0.12), 0.70)
            }
            let idx = canonicalOrder.firstIndex(of: section) ?? 0
            let receiver = newOrder.last(where: { (canonicalOrder.firstIndex(of: $0) ?? 0) < idx })
                ?? newOrder.first
            if let receiver {
                nextWeights[receiver, default: 0] += freed
            }
        }

        let shownSections = newOrder.filter { !oldOrder.contains($0) }
        for section in shownSections {
            let desired = min(max(sectionHeightRatios[section] ?? 0.27, 0.15), 0.55)
            if nextWeights.isEmpty {
                nextWeights[section] = 1.0
            } else {
                let idx = canonicalOrder.firstIndex(of: section) ?? 0
                let donor = nextWeights.keys
                    .filter { (canonicalOrder.firstIndex(of: $0) ?? 0) < idx }
                    .max(by: { (canonicalOrder.firstIndex(of: $0) ?? 0) < (canonicalOrder.firstIndex(of: $1) ?? 0) })

                if let donor, let donorWeight = nextWeights[donor], donorWeight - desired >= 0.15 {
                    nextWeights[donor] = donorWeight - desired
                    nextWeights[section] = desired
                } else {
                    let scale = max(0.1, 1.0 - desired)
                    for key in Array(nextWeights.keys) {
                        nextWeights[key] = (nextWeights[key] ?? 0) * scale
                    }
                    nextWeights[section] = desired
                }
            }
        }

        let weightSum = newOrder.reduce(0.0) { $0 + (nextWeights[$1] ?? 0) }
        var normalized: [SidebarSection: Double] = [:]
        if weightSum > 0.01 {
            for section in newOrder {
                normalized[section] = (nextWeights[section] ?? 0) / weightSum
            }
        } else if !newOrder.isEmpty {
            let equal = 1.0 / Double(newOrder.count)
            for section in newOrder {
                normalized[section] = equal
            }
        }
        return normalized
    }

    public static func computeSectionHeights(
        for visibleOrder: [SidebarSection],
        availableHeight: Double,
        visibleSectionWeights: [SidebarSection: Double],
        sectionHeightRatios: [SidebarSection: Double]
    ) -> [SidebarSection: Double] {
        guard !visibleOrder.isEmpty else { return [:] }
        if visibleOrder.count == 1 {
            return [visibleOrder[0]: availableHeight]
        }

        let ratioSum = visibleOrder.reduce(0.0) { $0 + (visibleSectionWeights[$1] ?? sectionHeightRatios[$1] ?? 0.33) }
        let safeSum = ratioSum > 0.01 ? ratioSum : Double(visibleOrder.count)

        let totalMin = visibleOrder.reduce(0.0) { $0 + minHeight(for: $1) }
        var heights: [SidebarSection: Double] = [:]

        if availableHeight <= totalMin {
            let safeMin = max(totalMin, 1)
            var used = 0.0
            for (idx, section) in visibleOrder.enumerated() {
                if idx == visibleOrder.count - 1 {
                    heights[section] = max(0, availableHeight - used)
                } else {
                    let h = floor(availableHeight * (minHeight(for: section) / safeMin))
                    heights[section] = h
                    used += h
                }
            }
            return heights
        }

        for section in visibleOrder {
            let weight = ratioSum > 0.01 ? (visibleSectionWeights[section] ?? sectionHeightRatios[section] ?? 0.33) : 1
            heights[section] = max(minHeight(for: section), floor(availableHeight * (weight / safeSum)))
        }

        var currentSum = visibleOrder.reduce(0.0) { $0 + (heights[$1] ?? 0) }
        if currentSum > availableHeight {
            var excess = currentSum - availableHeight
            for section in visibleOrder {
                guard excess > 0 else { break }
                let minH = minHeight(for: section)
                let current = heights[section] ?? minH
                let reducible = max(0, current - minH)
                let delta = min(reducible, excess)
                heights[section] = current - delta
                excess -= delta
            }
            currentSum = visibleOrder.reduce(0.0) { $0 + (heights[$1] ?? 0) }
        }

        if let last = visibleOrder.last, currentSum < availableHeight {
            heights[last] = (heights[last] ?? 0) + (availableHeight - currentSum)
        }
        return heights
    }
}
