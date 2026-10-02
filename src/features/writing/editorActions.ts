export const EDITOR_ACTION_IDS = [
  'copy',
  'cut',
  'delete',
  'share',
  'plusOne',
  'minusOne',
  'find',
  'undo',
  'redo',
] as const;

export type EditorActionID = (typeof EDITOR_ACTION_IDS)[number];
export const DEFAULT_EDITOR_ACTION_ORDER: EditorActionID[] = [...EDITOR_ACTION_IDS];

export const normalizeEditorActionOrder = (value: unknown): EditorActionID[] => {
  let parsed: unknown = value;
  if (typeof value === 'string') {
    try {
      parsed = JSON.parse(value);
    } catch {
      return [...DEFAULT_EDITOR_ACTION_ORDER];
    }
  }
  if (!Array.isArray(parsed)) {
    return [...DEFAULT_EDITOR_ACTION_ORDER];
  }
  const allowed = new Set<string>(EDITOR_ACTION_IDS);
  const seen = new Set<EditorActionID>();
  const result: EditorActionID[] = [];
  for (const item of parsed) {
    if (typeof item === 'string' && allowed.has(item) && !seen.has(item as EditorActionID)) {
      seen.add(item as EditorActionID);
      result.push(item as EditorActionID);
    }
  }
  for (const item of DEFAULT_EDITOR_ACTION_ORDER) {
    if (!seen.has(item)) result.push(item);
  }
  return result;
};

export const reorderEditorAction = (order: readonly EditorActionID[], index: number, direction: -1 | 1) => {
  const normalized = normalizeEditorActionOrder(order);
  const target = index + direction;
  if (index < 0 || index >= normalized.length || target < 0 || target >= normalized.length) return normalized;
  [normalized[index], normalized[target]] = [normalized[target], normalized[index]];
  return normalized;
};

export const editorActionLabelKey = (id: EditorActionID) => `writing.editorActions.${id}` as const;
