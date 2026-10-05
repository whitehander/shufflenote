import { NativeModule, requireNativeModule } from 'expo';
import type {
  CloudKitAccountStatus,
  CloudKitDeletedNoteRecord,
  CloudKitNoteRecord,
  CloudKitRemoteChangeEvent,
  CloudKitSyncResult,
  LocalSQLiteInventoryResult,
  SyncCoreCommitResult,
  SyncCoreRecoveryResult,
  SharedNoteRequest,
} from './ShuffleNoteCloudKit.types';

declare class ShuffleNoteCloudKitModule extends NativeModule<{
  onRemoteChange(event: CloudKitRemoteChangeEvent): void;
}> {
  checkAccountStatus(): Promise<CloudKitAccountStatus>;
  ensureSubscription(): Promise<{ success: boolean }>;
  registerForRemoteNotifications(): Promise<{ requested: boolean }>;
  syncNotes(notes: CloudKitNoteRecord[], deletedNotes: CloudKitDeletedNoteRecord[]): Promise<CloudKitSyncResult>;
  saveNotes(notes: CloudKitNoteRecord[]): Promise<{ success: boolean; savedCount: number }>;
  fetchNotes(): Promise<{ notes: CloudKitNoteRecord[] }>;
  deleteAllNotes(): Promise<{ success: boolean; deletedCount: number }>;
  configureSyncCore(databaseName: string): { success: boolean; databasePath: string };
  recoverLocalProjection(databaseName: string): SyncCoreRecoveryResult;
  localSQLiteInventory(databaseName: string): LocalSQLiteInventoryResult;
  commitLocalDocument(databaseName: string, note: CloudKitNoteRecord): SyncCoreCommitResult;
  deleteLocalDocument(databaseName: string, id: string): SyncCoreCommitResult;
  listShareRequests(): Promise<SharedNoteRequest[]>;
  markShareRequestImported(requestId: string): Promise<void>;
  acknowledgeShareOpenRequests(requestIds: string[]): Promise<void>;
}

export default requireNativeModule<ShuffleNoteCloudKitModule>('ShuffleNoteCloudKit');
export type {
  CloudKitAccountStatus,
  CloudKitDeletedNoteRecord,
  CloudKitNoteRecord,
  CloudKitRemoteChangeEvent,
  CloudKitSyncResult,
  LocalSQLiteInventoryResult,
  SyncCoreCommitResult,
  SyncCoreRecoveryResult,
  SharedNoteRequest,
};
