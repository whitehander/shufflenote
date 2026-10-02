import { forwardRef, useImperativeHandle, useRef, type ComponentType, type Ref } from 'react';
import { Platform, View, type ColorValue, type NativeSyntheticEvent, type StyleProp, type ViewStyle } from 'react-native';
import { requireNativeViewManager } from 'expo-modules-core';
import type { EditorActionID } from '@/features/writing/editorActions';

type DocumentResetIdentity = { documentKey: string; resetVersion: number; sequence: number };
type ChangeEvent = { text: string; selectionStart: number; selectionEnd: number; documentReset: DocumentResetIdentity };
type ScoreEvent = { delta: 1 | -1; requestID: number; text: string; documentReset: { documentKey: string; resetVersion: number; sequence: number } };
type StateEvent = { canUndo: boolean; canRedo: boolean };
type EditingStateEvent = { documentReset: DocumentResetIdentity; marked: boolean; hasUncommittedInput: boolean };

interface NativeProps {
  documentReset: { documentKey: string; resetVersion: number; text: string };
  actionOrder: EditorActionID[];
  actionLabels?: Record<string, string>;
  textColor: ColorValue;
  backgroundColor: ColorValue;
  placeholder: string;
  selectionColor?: ColorValue;
  scoreBusy?: boolean;
  canAdjustScore?: boolean;
  scoreRequestCompletion?: { requestID: number; documentKey: string; resetVersion: number; success: boolean } | null;
  onChangeText?: (event: NativeSyntheticEvent<ChangeEvent>) => void;
  onScore?: (event: NativeSyntheticEvent<ScoreEvent>) => void;
  onActionState?: (event: NativeSyntheticEvent<StateEvent>) => void;
  onEditingState?: (event: NativeSyntheticEvent<EditingStateEvent>) => void;
  style?: StyleProp<ViewStyle>;
}

interface NativeEditorRef {
  focus: () => Promise<void>;
  blur: () => Promise<void>;
  prepareForTransition: () => Promise<ChangeEvent>;
}

const NativeEditor = Platform.OS === 'ios'
  ? requireNativeViewManager<NativeProps>('ShuffleNoteWritingEditor')
  : View;
const NativeEditorWithRef = NativeEditor as ComponentType<NativeProps & { ref?: Ref<any> }>;

export const ShuffleNoteWritingEditor = forwardRef<NativeEditorRef, NativeProps>((props, ref) => {
  const nativeRef = useRef<any>(null);
  useImperativeHandle(ref, () => ({
    focus: () => nativeRef.current?.focus?.() ?? Promise.resolve(),
    blur: () => nativeRef.current?.blur?.() ?? Promise.resolve(),
    prepareForTransition: () => nativeRef.current?.prepareForTransition?.() ?? Promise.resolve({ text: '', selectionStart: 0, selectionEnd: 0, documentReset: { documentKey: '', resetVersion: 0, sequence: 0 } }),
  }), []);
  return <NativeEditorWithRef ref={nativeRef} {...props} />;
});

ShuffleNoteWritingEditor.displayName = 'ShuffleNoteWritingEditor';
export type {
  ChangeEvent as ShuffleNoteWritingEditorChangeEvent,
  EditingStateEvent as ShuffleNoteWritingEditorEditingStateEvent,
  NativeEditorRef as ShuffleNoteWritingEditorRef,
};
