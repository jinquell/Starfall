import AppKit
import FreefallClient
import FreefallCore
import SwiftUI

/// The top of Settings: a drawing of the screen as the AI gets it. It follows
/// the choices below it; it is not a capture.
struct SettingsSky: View {
    @ObservedObject var state: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let height: CGFloat = 244
    private static func hex(_ h: UInt32) -> Color { Color(nsColor: NSColor(hex: h)) }
    private static let blue = hex(0x2944E8), deep = hex(0x1A2FB4), pale = hex(0xB9C2F7), mid = hex(0x7484EE)

    private var oneApp: Bool { state.captureMode == .app }

    /// (headline, the lines under it)
    static func words(_ state: AppState) -> (title: String, note: String) {
        let ai = ModelMark.name(provider: state.provider, claudeWidget: state.claudeWidget)
            .replacingOccurrences(of: "Claude Code", with: "Claude")
        let stays = !state.claudeWidget && state.notesRecipient == nil
        let title: String
        if state.captureMode == .app {
            title = state.privateApp.isEmpty ? sfText("Pick the app\nto share")
                : stays ? String(format: sfText("The model on this Mac\nsees only %@"), state.privateApp)
                : String(format: sfText("%1$@ gets\n%2$@ only"), ai, state.privateApp)
        } else {
            title = stays ? sfText("Your screen\nstays on this Mac") : String(format: sfText("The screen\n%@ gets"), ai)
        }
        let first = state.captureMode == .app ? "The rest of the screen is blacked out."
            : state.hidePasswordManagers ? "Password managers are blacked out." : "Password managers are included."
        return (title, sfText(first) + "\n" + sfText(state.letModelSeeFreefall ? "The widget is included." : "The widget is left out."))
    }

    var body: some View {
        let words = Self.words(state)
        ZStack(alignment: .topLeading) {
            Self.blue
            screen.accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 9) {
                Text(words.title).font(.system(size: 23, weight: .bold)).lineSpacing(2)
                    .minimumScaleFactor(0.7).lineLimit(3).accessibilityAddTraits(.isHeader)
                Text(words.note).font(.system(size: 13)).lineSpacing(4)
            }
            .foregroundStyle(.white)
            .frame(width: 220, height: 152, alignment: .leading)
            .offset(x: 40, y: 72)
            .transaction { $0.animation = nil }  // two headlines over each other cannot be read
        }
        .frame(width: SettingsView.width, height: Self.height)
        .clipped()
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: oneApp)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: state.hidePasswordManagers)
    }

    private var screen: some View {
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                Self.deep
                Self.pale.frame(height: 13)
                bar(10, 4, 16, Self.blue); bar(31, 4, 12, Self.mid); bar(48, 4, 12, Self.mid)
                ZStack {
                    state.hidePasswordManagers ? Color.black : Self.pale
                    Text(sfText("Passwords")).font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(state.hidePasswordManagers ? .white : Self.deep)
                }
                .frame(width: 126, height: 120).offset(x: 184, y: 104)
                Color.black.opacity(oneApp ? 1 : 0)
                window.offset(x: 26, y: 32)
            }
            .frame(width: 336, height: 220, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: 7))
            .offset(x: 272, y: 44)
            Path { p in  // the widget, a star falling in
                p.addLines([CGPoint(x: 617.6, y: -5.6), CGPoint(x: 622.4, y: -2.4), CGPoint(x: 568.2, y: 106.3), CGPoint(x: 539.8, y: 87.7)])
                p.closeSubpath()
                p.addEllipse(in: CGRect(x: 537, y: 80, width: 34, height: 34))
            }
            .fill(.white, style: FillStyle(eoFill: false))
            StarglintSpark().fill(Self.blue).frame(width: 20, height: 24).offset(x: 544, y: 85)
        }
    }

    private var window: some View {
        ZStack(alignment: .topLeading) {
            Color.white
            Self.pale.frame(height: 1).offset(y: 18)
            ForEach(0..<3, id: \.self) { i in
                Circle().fill(Self.pale).frame(width: 5.2, height: 5.2).offset(x: 7.4 + 8 * CGFloat(i), y: 6.4)
            }
            Text(verbatim: oneApp && !state.privateApp.isEmpty ? state.privateApp : "Safari")
                .font(.system(size: 10, weight: .semibold)).foregroundStyle(Self.deep).lineLimit(1)
                .frame(width: 110, height: 18).offset(x: 35)
            Self.blue.frame(width: 76, height: 62).offset(x: 16, y: 34)
            ForEach(Array([60, 50, 58, 34].enumerated()), id: \.offset) { i, w in bar(104, 36 + 13 * CGFloat(i), CGFloat(w), Self.pale) }
            ForEach(Array([148, 134, 144, 84].enumerated()), id: \.offset) { i, w in bar(16, 110 + 13 * CGFloat(i), CGFloat(w), Self.pale) }
        }
        .frame(width: 180, height: 200, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: 5))
    }

    private func bar(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ c: Color) -> some View {
        c.frame(width: w, height: 5).offset(x: x, y: y)
    }
}
