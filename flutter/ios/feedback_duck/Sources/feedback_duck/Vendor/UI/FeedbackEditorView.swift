import SwiftUI
import UIKit

struct FeedbackEditorView: View {
    @Environment(\.dismiss) private var dismiss

    @Bindable var model: FeedbackDuckFormModel
    let theme: FeedbackDuckTheme
    let palette: FeedbackDuckPalette

    @State private var selectedTool: ScreenshotTool = .pen
    @State private var draftMarks: [ScreenshotMark]
    @State private var activePenPoints: [CGPoint] = []
    @State private var activeDragStart: CGPoint?
    @State private var activeDragEnd: CGPoint?
    @State private var isSaving = false
    @State private var saveTask: Task<Void, Never>?

    init(model: FeedbackDuckFormModel, theme: FeedbackDuckTheme, palette: FeedbackDuckPalette) {
        self.model = model
        self.theme = theme
        self.palette = palette
        _draftMarks = State(initialValue: model.screenshotMarks)
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            canvasArea
            if let error = model.editorError {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(palette.danger)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(palette.background)
                    .accessibilityIdentifier("feedback.editor.error")
            }
            FeedbackEditorToolbar(
                selectedTool: $selectedTool,
                canUndo: !draftMarks.isEmpty,
                isDisabled: isSaving,
                strings: model.strings,
                theme: theme,
                palette: palette,
                onUndo: {
                    model.editorError = nil
                    if !draftMarks.isEmpty {
                        draftMarks.removeLast()
                    }
                }
            )
        }
        .background(palette.background.ignoresSafeArea())
        .background(InteractivePopDisabler(isDisabled: isSaving))
        .interactiveDismissDisabled(isSaving)
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .onDisappear {
            saveTask?.cancel()
            saveTask = nil
            model.editorError = nil
        }
    }

    private var topBar: some View {
        HStack(spacing: 4) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.backward")
                    .font(.headline)
                    .foregroundStyle(palette.ink)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isSaving)
            .accessibilityLabel(model.strings.string(for: "feedback.common.back"))

            Spacer()

            Text(model.strings.string(for: "feedback.editor.title"))
                .font(.headline)
                .foregroundStyle(palette.ink)
                .accessibilityAddTraits(.isHeader)

            Spacer()

            Button {
                guard !isSaving else { return }
                saveTask = Task { await saveAndClose() }
            } label: {
                Group {
                    if isSaving {
                        ProgressView()
                            .tint(palette.accent)
                    } else {
                        Text(model.strings.string(for: "feedback.common.done"))
                    }
                }
                .font(.body.weight(.semibold))
                .foregroundStyle(palette.accent)
                .frame(minWidth: 44, minHeight: 44)
                .padding(.horizontal, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isSaving)
            .accessibilityIdentifier("feedback.editor.done")
        }
        .frame(minHeight: 52)
        .padding(.horizontal, 8)
    }

    private var canvasArea: some View {
        GeometryReader { proxy in
            ZStack {
                if let image = model.editableImage {
                    canvasContent(image: image, containerSize: proxy.size)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.inset)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.strings.string(for: "feedback.editor.canvas"))
        .accessibilityIdentifier("feedback.editor.canvas")
    }

    private func canvasContent(image: UIImage, containerSize: CGSize) -> some View {
        let imagePixelSize = FeedbackDuckScreenshotEncoder.pixelSize(of: image)
        let fittedSize = FeedbackEditorRenderer.aspectFitSize(for: imagePixelSize, inside: containerSize)

        return ZStack {
            Image(uiImage: image)
                .resizable()
                .frame(width: fittedSize.width, height: fittedSize.height)

            Canvas { context, canvasSize in
                FeedbackEditorRenderer.drawMarks(
                    draftMarks,
                    active: inProgressMark(),
                    in: &context,
                    imageSize: imagePixelSize,
                    viewSize: canvasSize
                )
            }
            .frame(width: fittedSize.width, height: fittedSize.height)
            .contentShape(Rectangle())
            .gesture(canvasDragGesture(fittedSize: fittedSize, imagePixelSize: imagePixelSize))
        }
        .frame(width: fittedSize.width, height: fittedSize.height)
        .clipShape(RoundedRectangle(cornerRadius: theme.controlRadius))
        .overlay(
            RoundedRectangle(cornerRadius: theme.controlRadius)
                .strokeBorder(palette.line, lineWidth: 1)
        )
        .position(x: containerSize.width / 2, y: containerSize.height / 2)
    }

    private func canvasDragGesture(fittedSize: CGSize, imagePixelSize: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                guard !isSaving else { return }
                let imagePoint = FeedbackDuckScreenshotEncoder.toImagePoint(
                    value.location,
                    viewSize: fittedSize,
                    imageSize: imagePixelSize
                )
                handleDragChanged(imagePoint: imagePoint)
            }
            .onEnded { value in
                guard !isSaving else { return }
                let imagePoint = FeedbackDuckScreenshotEncoder.toImagePoint(
                    value.location,
                    viewSize: fittedSize,
                    imageSize: imagePixelSize
                )
                handleDragEnded(imagePoint: imagePoint)
            }
    }

    private func handleDragChanged(imagePoint: CGPoint) {
        model.editorError = nil
        switch selectedTool {
        case .pen:
            activePenPoints.append(imagePoint)
        case .box, .hide:
            if activeDragStart == nil {
                activeDragStart = imagePoint
            }
            activeDragEnd = imagePoint
        }
    }

    private func handleDragEnded(imagePoint: CGPoint) {
        switch selectedTool {
        case .pen:
            activePenPoints.append(imagePoint)
            draftMarks.append(.pen(points: activePenPoints))
            activePenPoints = []

        case .box:
            let rect = activeDragStart.flatMap {
                FeedbackDuckScreenshotEncoder.normalizedRect(from: $0, to: imagePoint)
            }
            if let rect {
                draftMarks.append(.box(rect: rect))
            }
            activeDragStart = nil
            activeDragEnd = nil

        case .hide:
            let rect = activeDragStart.flatMap {
                FeedbackDuckScreenshotEncoder.normalizedRect(from: $0, to: imagePoint)
            }
            if let rect {
                draftMarks.append(.hide(rect: rect))
            }
            activeDragStart = nil
            activeDragEnd = nil
        }
    }

    private func inProgressMark() -> ScreenshotMark? {
        switch selectedTool {
        case .pen:
            return activePenPoints.isEmpty ? nil : .pen(points: activePenPoints)
        case .box:
            guard let start = activeDragStart, let end = activeDragEnd else { return nil }
            return .box(rect: FeedbackEditorRenderer.rawRect(from: start, to: end))
        case .hide:
            guard let start = activeDragStart, let end = activeDragEnd else { return nil }
            return .hide(rect: FeedbackEditorRenderer.rawRect(from: start, to: end))
        }
    }

    private func saveAndClose() async {
        isSaving = true
        let saved = await model.commitEditorMarks(draftMarks)
        isSaving = false
        saveTask = nil
        guard !Task.isCancelled, saved else { return }
        dismiss()
    }
}

private enum FeedbackEditorRenderer {
    private static let swiftUIMarkColor = Color(
        red: 0xE5 / 255.0,
        green: 0x48 / 255.0,
        blue: 0x4D / 255.0
    )

    static func rawRect(from start: CGPoint, to end: CGPoint) -> CGRect {
        CGRect(
            x: min(start.x, end.x),
            y: min(start.y, end.y),
            width: abs(end.x - start.x),
            height: abs(end.y - start.y)
        )
    }

    static func aspectFitSize(for content: CGSize, inside container: CGSize) -> CGSize {
        guard content.width > 0, content.height > 0, container.width > 0, container.height > 0 else {
            return .zero
        }
        let scale = min(container.width / content.width, container.height / content.height)
        return CGSize(width: content.width * scale, height: content.height * scale)
    }

    static func drawMarks(
        _ marks: [ScreenshotMark],
        active: ScreenshotMark?,
        in context: inout GraphicsContext,
        imageSize: CGSize,
        viewSize: CGSize
    ) {
        let strokeWidth = viewStrokeWidth(imageSize: imageSize, viewSize: viewSize)
        for mark in marks {
            draw(mark: mark, in: &context, imageSize: imageSize, viewSize: viewSize, strokeWidth: strokeWidth)
        }
        if let active {
            draw(mark: active, in: &context, imageSize: imageSize, viewSize: viewSize, strokeWidth: strokeWidth)
        }
    }

    private static func viewStrokeWidth(imageSize: CGSize, viewSize: CGSize) -> CGFloat {
        guard imageSize.width > 0 else { return 3 }
        let pixelStroke = FeedbackDuckScreenshotEncoder.strokeWidth(forImageSize: imageSize)
        return max(1.5, pixelStroke * (viewSize.width / imageSize.width))
    }

    private static func draw(
        mark: ScreenshotMark,
        in context: inout GraphicsContext,
        imageSize: CGSize,
        viewSize: CGSize,
        strokeWidth: CGFloat
    ) {
        switch mark {
        case let .pen(points):
            guard let first = points.first else { return }
            var path = Path()
            let firstViewPoint = FeedbackDuckScreenshotEncoder.toViewPoint(
                first,
                imageSize: imageSize,
                viewSize: viewSize
            )
            path.move(to: firstViewPoint)
            if points.count == 1 {
                path.addLine(to: firstViewPoint)
            } else {
                for point in points.dropFirst() {
                    let nextPoint = FeedbackDuckScreenshotEncoder.toViewPoint(
                        point,
                        imageSize: imageSize,
                        viewSize: viewSize
                    )
                    path.addLine(to: nextPoint)
                }
            }
            context.stroke(
                path,
                with: .color(swiftUIMarkColor),
                style: StrokeStyle(lineWidth: strokeWidth, lineCap: .round, lineJoin: .round)
            )

        case let .box(rect):
            let viewRect = FeedbackDuckScreenshotEncoder.toViewRect(rect, imageSize: imageSize, viewSize: viewSize)
            context.stroke(
                Path(viewRect),
                with: .color(swiftUIMarkColor),
                style: StrokeStyle(lineWidth: strokeWidth, lineJoin: .round)
            )

        case let .hide(rect):
            let viewRect = FeedbackDuckScreenshotEncoder.toViewRect(rect, imageSize: imageSize, viewSize: viewSize)
            context.fill(Path(viewRect), with: .color(.black))
        }
    }
}

private struct InteractivePopDisabler: UIViewControllerRepresentable {
    let isDisabled: Bool

    final class Coordinator {
        weak var navigationController: UINavigationController?
        var previousIsEnabled: Bool?
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIViewController(context _: Context) -> UIViewController {
        let controller = UIViewController()
        controller.view.isHidden = true
        controller.view.isUserInteractionEnabled = false
        return controller
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {
        if let nav = uiViewController.navigationController, context.coordinator.navigationController !== nav {
            context.coordinator.navigationController = nav
            context.coordinator.previousIsEnabled = nav.interactivePopGestureRecognizer?.isEnabled
        }
        guard let popGesture = context.coordinator.navigationController?.interactivePopGestureRecognizer else {
            return
        }
        if isDisabled {
            if context.coordinator.previousIsEnabled == nil {
                context.coordinator.previousIsEnabled = popGesture.isEnabled
            }
            popGesture.isEnabled = false
        } else if let previous = context.coordinator.previousIsEnabled {
            popGesture.isEnabled = previous
            context.coordinator.previousIsEnabled = nil
        }
    }

    static func dismantleUIViewController(_ uiViewController: UIViewController, coordinator: Coordinator) {
        let nav = coordinator.navigationController ?? uiViewController.navigationController
        if let previous = coordinator.previousIsEnabled, let popGesture = nav?.interactivePopGestureRecognizer {
            popGesture.isEnabled = previous
        }
        coordinator.previousIsEnabled = nil
    }
}
