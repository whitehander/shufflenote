import { Platform } from 'react-native';
import ShuffleNoteCloudKitModule from '../../modules/shufflenote-cloud-kit/src/ShuffleNoteCloudKitModule';
import type { SharedNoteRequest } from '../../modules/shufflenote-cloud-kit/src/ShuffleNoteCloudKit.types';
import { importSharedNote } from './database';
import { useNotesStore } from '@/store/useNotesStore';

export interface SharedOpenIntent {
  readonly noteId: string | null;
  readonly requestIds: readonly string[];
}

export interface ShareDrainResult {
  readonly openIntent: SharedOpenIntent | null;
  readonly failedCount: number;
  readonly syncRequested: boolean;
}

let activeDrain: Promise<ShareDrainResult> | null = null;

const isSupportedRequest = (request: SharedNoteRequest) =>
  request.schemaVersion === 1 &&
  typeof request.requestId === 'string' &&
  typeof request.content === 'string' &&
  Number.isSafeInteger(request.createdAt) &&
  (request.sourceKind === 'text' || request.sourceKind === 'url');

export const drainSharedNotes = (preferredRequestId?: string): Promise<ShareDrainResult> => {
  if (Platform.OS !== 'ios') return Promise.resolve({ openIntent: null, failedCount: 0, syncRequested: false });
  if (activeDrain) return activeDrain;
  activeDrain = (async () => {
    let failedCount = 0;
    const importedNotes = [];
    const importedRequests: SharedNoteRequest[] = [];
    const requests = await ShuffleNoteCloudKitModule.listShareRequests();
    for (const request of requests) {
      if (!isSupportedRequest(request)) { failedCount += 1; continue; }
      try {
        const result = importSharedNote(request);
        if (result.note) importedNotes.push(result.note);
        await ShuffleNoteCloudKitModule.markShareRequestImported(request.requestId);
        importedRequests.push(request);
      } catch (error) {
        failedCount += 1;
        console.warn('Could not import a shared note; it remains queued for retry:', error instanceof Error ? error.message : String(error));
      }
    }
    const merged = useNotesStore.getState().mergeImportedNotes(importedNotes);
    const syncRequested = merged && useNotesStore.getState().preferences.iCloudSyncEnabled;
    const openRequests = importedRequests.filter((request) => request.openRequested);
    if (openRequests.length === 0) return { openIntent: null, failedCount, syncRequested };
    const ordered = [...openRequests].sort((a, b) => a.createdAt - b.createdAt || a.requestId.localeCompare(b.requestId));
    const preferred = preferredRequestId ? ordered.find((request) => request.requestId === preferredRequestId) : undefined;
    if (preferredRequestId && !preferred) return { openIntent: null, failedCount, syncRequested };
    const latest = preferred ?? ordered[ordered.length - 1];
    const availableNoteIds = new Set(useNotesStore.getState().notes.map((note) => note.id));
    const noteId = availableNoteIds.has(`share-${latest.requestId}`) ? `share-${latest.requestId}` : null;
    return { openIntent: { noteId, requestIds: ordered.map((request) => request.requestId) }, failedCount, syncRequested };
  })().finally(() => { activeDrain = null; });
  return activeDrain;
};

export const acknowledgeSharedOpenRequests = async (requestIds: readonly string[]) => {
  if (Platform.OS === 'ios' && requestIds.length > 0) {
    await ShuffleNoteCloudKitModule.acknowledgeShareOpenRequests([...requestIds]);
  }
};
