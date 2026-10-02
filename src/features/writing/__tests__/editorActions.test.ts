import {
  DEFAULT_EDITOR_ACTION_ORDER,
  EDITOR_ACTION_IDS,
  normalizeEditorActionOrder,
  reorderEditorAction,
} from '../editorActions';

const equal = (actual: unknown, expected: unknown, message: string): void => {
  if (JSON.stringify(actual) !== JSON.stringify(expected)) {
    throw new Error(`${message}: expected ${JSON.stringify(expected)}, got ${JSON.stringify(actual)}`);
  }
};

equal(EDITOR_ACTION_IDS.length, 9, 'the action bar has nine fixed actions');
equal(normalizeEditorActionOrder(undefined), DEFAULT_EDITOR_ACTION_ORDER, 'missing preferences use defaults');
equal(normalizeEditorActionOrder('{bad json'), DEFAULT_EDITOR_ACTION_ORDER, 'invalid JSON uses defaults');
equal(
  normalizeEditorActionOrder(['find', 'copy', 'find', 'unknown']),
  ['find', 'copy', 'cut', 'delete', 'share', 'plusOne', 'minusOne', 'undo', 'redo'],
  'duplicates and unknown actions are removed and missing actions appended',
);
equal(
  reorderEditorAction(DEFAULT_EDITOR_ACTION_ORDER, 1, -1),
  ['cut', 'copy', 'delete', 'share', 'plusOne', 'minusOne', 'find', 'undo', 'redo'],
  'an action moves one position up',
);
equal(reorderEditorAction(DEFAULT_EDITOR_ACTION_ORDER, 0, -1), DEFAULT_EDITOR_ACTION_ORDER, 'top boundary is stable');
equal(reorderEditorAction(DEFAULT_EDITOR_ACTION_ORDER, 8, 1), DEFAULT_EDITOR_ACTION_ORDER, 'bottom boundary is stable');

console.log('PASS fixed action IDs, preference normalization, and bounded reordering');
