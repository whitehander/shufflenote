import type { NoteMailbox } from '../../../src/types/note';

export type CloudKitAccountStatus =
  | 'available'
  | 'noAccount'
  | 'restricted'
  | 'couldNotDetermine'
  | 'temporarilyUnavailable'
  | 'unknown'
  | 'unavailable';

export interface CloudKitNoteRecord {
  id: string;
  content: string;
  createdAt: number;
  updatedAt: number;
  likeScore: number;
  mailbox?: NoteMailbox;
  latitude?: number | null;
  longitude?: number | null;
  characterCount: number;
  wordCount: number;
}

export interface CloudKitDeletedNoteRecord {
  id: string;
  deletedAt: number;
}

export interface CloudKitSyncResult {
  notes: CloudKitNoteRecord[];
  uploadedCount: number;
  downloadedCount: number;
  deletedNoteIDs: string[];
  deletedCount: number;
  clearedDeletedNoteIDs: string[];
  changed: boolean;
}

export interface CloudKitRemoteChangeEvent {
  reason: 'remoteNotification' | 'foreground';
}
