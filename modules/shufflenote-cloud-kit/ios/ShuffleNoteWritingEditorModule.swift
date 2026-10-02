import ExpoModulesCore
import UIKit

public final class ShuffleNoteWritingEditorModule: Module {
  public func definition() -> ModuleDefinition {
    Name("ShuffleNoteWritingEditor")
    View(ShuffleNoteWritingEditorView.self) {
      Events("onChangeText", "onScore", "onActionState", "onEditingState")
      Prop("documentReset") { (view: ShuffleNoteWritingEditorView, value: [String: Any]) in view.setDocumentReset(value) }
      Prop("actionOrder") { (view: ShuffleNoteWritingEditorView, value: [String]) in view.setActionOrder(value) }
      Prop("actionLabels") { (view: ShuffleNoteWritingEditorView, value: [String: String]) in view.setActionLabels(value) }
      Prop("textColor") { (view: ShuffleNoteWritingEditorView, value: UIColor) in view.setTextColor(value) }
      Prop("backgroundColor") { (view: ShuffleNoteWritingEditorView, value: UIColor) in view.setEditorBackgroundColor(value) }
      Prop("placeholder") { (view: ShuffleNoteWritingEditorView, value: String) in view.setPlaceholder(value) }
      Prop("selectionColor") { (view: ShuffleNoteWritingEditorView, value: UIColor) in view.setSelectionTint(value) }
      Prop("scoreBusy") { (view: ShuffleNoteWritingEditorView, value: Bool) in view.setScoreBusy(value) }
      Prop("canAdjustScore") { (view: ShuffleNoteWritingEditorView, value: Bool) in view.setCanAdjustScore(value) }
      Prop("scoreRequestCompletion") { (view: ShuffleNoteWritingEditorView, value: [String: Any]?) in view.setScoreRequestCompletion(value) }
      AsyncFunction("focus") { (view: ShuffleNoteWritingEditorView, promise: Promise) in
        view.focusEditor(); promise.resolve()
      }
      AsyncFunction("blur") { (view: ShuffleNoteWritingEditorView, promise: Promise) in
        view.blurEditor(); promise.resolve()
      }
      AsyncFunction("prepareForTransition") { (view: ShuffleNoteWritingEditorView, promise: Promise) in
        view.prepareForTransition { snapshot in promise.resolve(snapshot) }
      }
    }
  }
}
