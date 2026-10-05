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

export interface SyncCoreProjectionRecord {
  readonly id: string;
  readonly content: string;
  readonly isDeleted: boolean;
}

export interface SyncCoreCommitResult {
  readonly success: boolean;
  readonly scope: 'local' | 'cloud';
}

export interface SyncCoreRecoveryResult {
  readonly success: boolean;
  readonly recoveredCount: number;
  readonly tombstonedCount: number;
  readonly seededLegacyCount: number;
}

export interface LocalSQLiteInventoryResult {
  readonly success: boolean;
  readonly completeness: 'complete' | 'incomplete' | 'error';
  readonly fingerprint: string | null;
  readonly liveCount: number | null;
  readonly tombstoneCount: number | null;
}

export interface SharedNoteRequest {
  readonly requestId: string;
  readonly schemaVersion: number;
  readonly content: string;
  readonly createdAt: number;
  readonly sourceKind: 'text' | 'url';
  readonly openRequested: boolean;
  readonly imported: boolean;
}
