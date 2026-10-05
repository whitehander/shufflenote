Pod::Spec.new do |s|
  s.name           = 'ShuffleNoteCloudKit'
  s.version        = '1.0.0'
  s.summary        = 'iCloud Drive sync for ShuffleNote'
  s.description    = 'iCloud Drive Markdown note synchronization module for ShuffleNote'
  s.author         = 'Whitehander'
  s.homepage       = 'https://docs.expo.dev/modules/'
  s.platforms      = {
    :ios => '15.1',
    :tvos => '15.1'
  }
  s.source         = { git: '' }
  s.static_framework = true

  s.dependency 'ExpoModulesCore'

  # Swift/Objective-C compatibility
  s.pod_target_xcconfig = {
    'DEFINES_MODULE' => 'YES',
  }

  s.source_files = [
    "ShuffleNoteCloudKitModule.swift",
    "ShuffleNoteCloudRecords.swift",
    "ShuffleNoteSyncCoreBridge.swift",
    "ShuffleNoteEditorSessionModule.swift",
    "ShuffleNoteICloudDriveStore.swift",
    "ShuffleNoteMarkdownCodec.swift",
    "ShuffleNoteWritingEditorModule.swift",
    "ShuffleNoteWritingEditorView.swift",
    "ShuffleNoteShareInboxBridge.swift"
  ]
end
