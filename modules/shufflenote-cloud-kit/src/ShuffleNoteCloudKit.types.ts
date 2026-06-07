export type CloudKitAccountStatus =
  | 'available'
  | 'noAccount'
  | 'restricted'
  | 'couldNotDetermine'
  | 'temporarilyUnavailable'
  | 'unknown'
  | 'unavailable';

export interface CloudKitNoteRecord {
  readonly id: string;
  readonly content: string;
  readonly createdAt: number;
  readonly updatedAt: number;
  readonly likeScore: number;
  readonly latitude?: number | null;
  readonly longitude?: number | null;
  readonly characterCount: number;
  readonly wordCount: number;
}

export interface CloudKitDeletedNoteRecord {
  readonly id: string;
  readonly deletedAt: number;
}

export interface CloudKitSyncResult {
  readonly notes: readonly CloudKitNoteRecord[];
  readonly uploadedCount: number;
  readonly downloadedCount: number;
  readonly deletedNoteIDs: readonly string[];
  readonly deletedCount: number;
  readonly clearedDeletedNoteIDs: readonly string[];
  readonly changed: boolean;
}

export interface CloudKitRemoteChangeEvent {
  readonly reason: 'remoteNotification' | 'foreground';
}
