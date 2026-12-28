import AppKit
import SwiftUI

struct IslandTabBar: View {
    let viewModel: IslandViewModel
    @ObservedObject var registry: ModuleRegistry
    @Binding var selectedModuleID: String?
    let activeModuleID: String
    @Namespace private var tabHighlight
    @Namespace private var tabSpace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var gestureActive = false
    @State private var hoveredTabID: String?
    @State private var drag: TabDrag?
    @State private var settling: TabDrag?

    private static let tabWidth: CGFloat = 38
    private static let tabHeight: CGFloat = 30
    private static let tabSpacing: CGFloat = 2
    private static var tabStride: CGFloat { tabWidth + tabSpacing }

    private var partingAnimation: Animation {
        reduceMotion ? .easeInOut(duration: 0.15)
            : .spring(response: 0.34, dampingFraction: 0.78, blendDuration: 0.08)
    }

    private var settleAnimation: Animation {
        reduceMotion ? .easeInOut(duration: 0.15)
            : .spring(response: 0.38, dampingFraction: 0.74)
    }

    var body: some View {
        let modules = registry.islandModules()
        let ids = modules.map(\.id)
        ZStack(alignment: .topLeading) {
            ForEach(Array(modules.enumerated()), id: \.element.id) { index, module in
                moduleTab(module, at: index)
            }
        }
        .frame(width: max(0, CGFloat(modules.count) * Self.tabStride - Self.tabSpacing),
               height: Self.tabHeight, alignment: .topLeading)
        .coordinateSpace(name: tabSpace)
        .onChange(of: gestureActive) { _, active in
            guard !active, let session = drag?.session else { return }
            // Let mouse-up commit before treating a gesture reset as cancellation.
            DispatchQueue.main.async {
                if drag?.session == session { settleDrag() }
            }
        }
        .onChange(of: ids) { _, _ in settleDrag() }
        .onDisappear {
            drag = nil
            settling = nil
            viewModel.endTabDrag()
        }
        .padding(3)
        .morganizerGlass(in: Capsule())
    }

    private func moduleTab(_ module: any MorganizerModule, at index: Int) -> some View {
        let lifted = drag?.draggedID == module.id
        let receded = drag != nil && !lifted
        let scale = reduceMotion ? 1 : (lifted ? 1.12 : (receded ? 0.95 : 1))
        let x = CGFloat(index) * Self.tabStride + (drag?.offset(at: index) ?? 0)
        return Button {
            selectedModuleID = module.id
        } label: {
            tabLabel(module, lifted: lifted)
                .overlay {
                    Capsule()
                        .strokeBorder(Color.white.opacity(lifted ? 0.22 : 0), lineWidth: 0.75)
                }
                .shadow(color: .black.opacity(lifted ? 0.45 : 0), radius: 8, x: 0, y: 4)
                .scaleEffect(scale)
                .offset(y: lifted && !reduceMotion ? -2 : 0)
                .opacity(receded ? 0.78 : 1)
                .animation(drag == nil ? settleAnimation : partingAnimation, value: drag?.draggedID)
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
        .help(module.title)
        .accessibilityLabel(module.title)
        .accessibilityAddTraits(activeModuleID == module.id ? .isSelected : [])
        .onHover { hovering in
            hoveredTabID = hovering ? module.id : (hoveredTabID == module.id ? nil : hoveredTabID)
        }
        .highPriorityGesture(reorderGesture(id: module.id))
        .offset(x: x)
        .transaction(value: x) { transaction in
            if lifted {
                transaction.animation = nil
            } else if drag != nil {
                transaction.animation = partingAnimation
            }
        }
        .zIndex(lifted || settling?.draggedID == module.id ? 10 : 0)
    }

    private func tabLabel(_ module: any MorganizerModule, lifted: Bool) -> some View {
        let selected = activeModuleID == module.id
        let highlighted = hoveredTabID == module.id || lifted
        return Image(systemName: module.systemImage)
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(selected || highlighted ? .white : MorganizerTheme.ColorToken.secondaryText)
            .frame(width: Self.tabWidth, height: Self.tabHeight)
            .contentShape(Rectangle())
            .background {
                if selected {
                    Capsule()
                        .fill(MorganizerTheme.ColorToken.tabSelected)
                        .overlay(Capsule().strokeBorder(MorganizerTheme.specularBorder, lineWidth: 0.75))
                        .matchedGeometryEffect(id: "selection", in: tabHighlight)
                } else {
                    Capsule().fill(MorganizerTheme.ColorToken.hoverFill)
                        .opacity(highlighted ? 1 : 0)
                        .animation(.easeOut(duration: 0.12), value: highlighted)
                }
            }
    }

    private func reorderGesture(id: String) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named(tabSpace))
            .updating($gestureActive) { _, active, _ in active = true }
            .onChanged { updateDrag(id: id, translation: $0.translation.width) }
            .onEnded { value in
                guard let drag, drag.draggedID == id else { return }
                let ids = registry.islandModules().map(\.id)
                guard ids == drag.ids else {
                    settleDrag()
                    return
                }
                let released = tracking(drag, translation: value.translation.width)
                settleDrag(to: released.targetIndex)
            }
    }

    private func updateDrag(id: String, translation: CGFloat) {
        if let drag {
            guard drag.draggedID == id else { return }
            self.drag = tracking(drag, translation: translation)
            return
        }

        guard abs(translation) >= 6 else { return }
        let ids = registry.islandModules().map(\.id)
        guard let sourceIndex = ids.firstIndex(of: id) else { return }
        let pickup = TabDrag(draggedID: id, ids: ids, sourceIndex: sourceIndex, targetIndex: sourceIndex)
        settling = nil
        viewModel.beginTabDrag()
        performAlignmentHaptic()
        drag = tracking(pickup, translation: translation)
    }

    private func tracking(_ drag: TabDrag, translation: CGFloat) -> TabDrag {
        var current = drag
        current.rawTranslationX = translation
        let slot = current.sourceIndex + Int((current.translationX / Self.tabStride).rounded())
        current.targetIndex = min(max(slot, 0), current.ids.count - 1)
        if current.targetIndex != drag.targetIndex { performAlignmentHaptic() }
        return current
    }

    private func settleDrag(to targetIndex: Int? = nil) {
        guard let current = drag else { return }
        settling = current
        // Every tab animates a single bar-relative x position across the registry update.
        withAnimation(settleAnimation, completionCriteria: .removed) {
            if let targetIndex, targetIndex != current.sourceIndex {
                registry.moveIslandModule(id: current.draggedID, toIndex: targetIndex)
            }
            drag = nil
        } completion: {
            if settling?.session == current.session { settling = nil }
        }
        viewModel.endTabDrag()
    }

    private func performAlignmentHaptic() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    private struct TabDrag {
        let session = UUID()
        let draggedID: String
        let ids: [String]
        let sourceIndex: Int
        var targetIndex: Int
        var rawTranslationX: CGFloat = 0

        var translationX: CGFloat {
            let lower = -CGFloat(sourceIndex) * IslandTabBar.tabStride
            let upper = CGFloat(ids.count - 1 - sourceIndex) * IslandTabBar.tabStride
            let bounded = min(max(rawTranslationX, lower), upper)
            return bounded + (rawTranslationX - bounded) * 0.22
        }

        func offset(at index: Int) -> CGFloat {
            if index == sourceIndex { return translationX }
            if sourceIndex < index && index <= targetIndex { return -IslandTabBar.tabStride }
            if targetIndex <= index && index < sourceIndex { return IslandTabBar.tabStride }
            return 0
        }
    }
}
