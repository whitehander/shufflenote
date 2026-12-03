import AppKit
import SwiftUI

struct EditorActionBar: View {
  @ObservedObject var controller: EditorActionController
  @ObservedObject var preferences: AppPreferences

  var body: some View {
    VStack(spacing: 6) {
      if controller.isFindPresented {
        HStack(spacing: 6) {
          TextField("본문에서 찾기", text: $controller.findQuery)
            .textFieldStyle(.roundedBorder)
          Text("\(controller.findRanges.isEmpty ? 0 : controller.findIndex + 1)/\(controller.findRanges.count)")
            .font(.caption)
            .foregroundStyle(.secondary)
          Button("이전") { controller.moveFind(by: -1) }.disabled(controller.findRanges.isEmpty)
          Button("다음") { controller.moveFind(by: 1) }.disabled(controller.findRanges.isEmpty)
          Button("닫기") { controller.closeFind() }
        }
        .padding(.horizontal, 12)
      }
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 6) {
          ForEach(preferences.editorActionOrder) { action in
            Button(action.title) { controller.execute(action) }
              .buttonStyle(.bordered)
              .controlSize(.small)
              .frame(minHeight: 28)
              .disabled(isDisabled(action))
              .help(action.accessibilityLabel)
              .accessibilityLabel(action.accessibilityLabel)
              .background {
                if action == .share {
                  ShareActionAnchor { controller.setShareAnchor($0) }
                }
              }
          }
        }
        .padding(.horizontal, 12)
      }
      .frame(minHeight: 36)
    }
    .background(.bar)
  }

  private func isDisabled(_ action: EditorActionID) -> Bool {
    switch action {
    case .copy, .cut, .delete, .share: return (controller.textView?.textStorage?.length ?? 0) == 0
    case .plusOne, .minusOne: return !controller.canAdjustScore || controller.onScore == nil
    case .undo: return !controller.canUndo
    case .redo: return !controller.canRedo
    case .find: return controller.textView == nil
    }
  }
}

private struct ShareActionAnchor: NSViewRepresentable {
  let onCreate: (NSView) -> Void

  func makeNSView(context: Context) -> NSView {
    let view = NSView(frame: .zero)
    view.postsFrameChangedNotifications = true
    DispatchQueue.main.async { onCreate(view) }
    return view
  }

  func updateNSView(_ nsView: NSView, context: Context) {
    DispatchQueue.main.async { onCreate(nsView) }
  }
}
