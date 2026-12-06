import SwiftUI

struct FeedbackEditorToolbar: View {
    @Binding var selectedTool: ScreenshotTool
    let canUndo: Bool
    let isDisabled: Bool
    let strings: FeedbackDuckStrings
    let theme: FeedbackDuckTheme
    let palette: FeedbackDuckPalette
    let onUndo: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                toolButton(
                    title: strings.string(for: "feedback.editor.pen"),
                    isSelected: selectedTool == .pen,
                    identifier: "feedback.editor.pen",
                    icon: PenToolIcon()
                ) {
                    selectedTool = .pen
                }

                toolButton(
                    title: strings.string(for: "feedback.editor.box"),
                    isSelected: selectedTool == .box,
                    identifier: "feedback.editor.box",
                    icon: BoxToolIcon()
                ) {
                    selectedTool = .box
                }

                toolButton(
                    title: strings.string(for: "feedback.editor.hide"),
                    isSelected: selectedTool == .hide,
                    identifier: "feedback.editor.hide",
                    icon: HideToolIcon()
                ) {
                    selectedTool = .hide
                }

                undoButton
            }

            Text(strings.string(for: "feedback.editor.hint"))
                .font(.footnote)
                .foregroundStyle(palette.muted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 20)
        .background(palette.background)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(palette.line)
                .frame(height: 1)
        }
    }

    private var undoButton: some View {
        Button(action: onUndo) {
            VStack(spacing: 3) {
                UndoToolIcon()
                    .stroke(style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                    .frame(width: 20, height: 20)
                Text(strings.string(for: "feedback.editor.undo"))
                    .font(.caption.weight(.semibold))
            }
            .foregroundStyle(palette.ink)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(palette.inset, in: RoundedRectangle(cornerRadius: theme.controlRadius))
            .compositingGroup()
            .opacity(canUndo ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .disabled(!canUndo || isDisabled)
        .accessibilityIdentifier("feedback.editor.undo")
    }

    private func toolButton(
        title: String,
        isSelected: Bool,
        identifier: String,
        icon: some Shape,
        action: @escaping () -> Void
    ) -> some View {
        let foreground = isSelected ? palette.onAccent : palette.ink
        let fill = isSelected ? palette.accent : palette.inset
        return Button(action: action) {
            VStack(spacing: 3) {
                Group {
                    if icon is HideToolIcon {
                        icon.fill(foreground)
                    } else {
                        icon.stroke(
                            foreground,
                            style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round)
                        )
                    }
                }
                .frame(width: 20, height: 20)

                Text(title)
                    .font(.caption.weight(.semibold))
            }
            .foregroundStyle(foreground)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(fill, in: RoundedRectangle(cornerRadius: theme.controlRadius))
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }
}

private struct PenToolIcon: Shape {
    func path(in rect: CGRect) -> Path {
        let scaleX = rect.width / 24
        let scaleY = rect.height / 24
        var path = Path()
        path.move(to: CGPoint(x: 12 * scaleX, y: 20 * scaleY))
        path.addLine(to: CGPoint(x: 21 * scaleX, y: 20 * scaleY))

        path.move(to: CGPoint(x: 16.5 * scaleX, y: 3.5 * scaleY))
        path.addCurve(
            to: CGPoint(x: 19.5 * scaleX, y: 6.5 * scaleY),
            control1: CGPoint(x: 17.5 * scaleX, y: 2.5 * scaleY),
            control2: CGPoint(x: 20.5 * scaleX, y: 5.5 * scaleY)
        )
        path.addLine(to: CGPoint(x: 7 * scaleX, y: 19 * scaleY))
        path.addLine(to: CGPoint(x: 3 * scaleX, y: 20 * scaleY))
        path.addLine(to: CGPoint(x: 4 * scaleX, y: 16 * scaleY))
        path.closeSubpath()
        return path
    }
}

private struct BoxToolIcon: Shape {
    func path(in rect: CGRect) -> Path {
        let scaleX = rect.width / 24
        let scaleY = rect.height / 24
        let box = CGRect(
            x: 4 * scaleX,
            y: 5 * scaleY,
            width: 16 * scaleX,
            height: 14 * scaleY
        )
        return Path(roundedRect: box, cornerRadius: 2 * min(scaleX, scaleY))
    }
}

private struct HideToolIcon: Shape {
    func path(in rect: CGRect) -> Path {
        let scaleX = rect.width / 24
        let scaleY = rect.height / 24
        let box = CGRect(
            x: 4 * scaleX,
            y: 6 * scaleY,
            width: 16 * scaleX,
            height: 12 * scaleY
        )
        return Path(roundedRect: box, cornerRadius: 2 * min(scaleX, scaleY))
    }
}

private struct UndoToolIcon: Shape {
    func path(in rect: CGRect) -> Path {
        let scaleX = rect.width / 24
        let scaleY = rect.height / 24
        var path = Path()
        path.move(to: CGPoint(x: 9 * scaleX, y: 14 * scaleY))
        path.addLine(to: CGPoint(x: 4 * scaleX, y: 9 * scaleY))
        path.addLine(to: CGPoint(x: 9 * scaleX, y: 4 * scaleY))

        path.move(to: CGPoint(x: 4 * scaleX, y: 9 * scaleY))
        path.addLine(to: CGPoint(x: 14.5 * scaleX, y: 9 * scaleY))
        path.addArc(
            center: CGPoint(x: 14.5 * scaleX, y: 14.5 * scaleY),
            radius: 5.5 * min(scaleX, scaleY),
            startAngle: .degrees(-90),
            endAngle: .degrees(90),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: 11 * scaleX, y: 20 * scaleY))
        return path
    }
}
