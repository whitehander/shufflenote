import { NativeModule, requireNativeModule } from 'expo';
import type {
  CloudKitAccountStatus,
  CloudKitNoteRecord,
  CloudKitRemoteChangeEvent,
  CloudKitSyncResult,
} from './ShuffleNoteCloudKit.types';

declare class ShuffleNoteCloudKitModule extends NativeModule<{
  onRemoteChange(event: CloudKitRemoteChangeEvent): void;
}> {
  checkAccountStatus(): Promise<CloudKitAccountStatus>;
  ensureSubscription(): Promise<{ success: boolean }>;
  registerForRemoteNotifications(): Promise<{ success: boolean }>;
  syncNotes(notes: CloudKitNoteRecord[]): Promise<CloudKitSyncResult>;
  saveNotes(notes: CloudKitNoteRecord[]): Promise<{ success: boolean; savedCount: number }>;
  fetchNotes(): Promise<{ notes: CloudKitNoteRecord[] }>;
  deleteAllNotes(): Promise<{ success: boolean; deletedCount: number }>;
}

export default requireNativeModule<ShuffleNoteCloudKitModule>('ShuffleNoteCloudKit');
export type {
  CloudKitAccountStatus,
  CloudKitNoteRecord,
  CloudKitRemoteChangeEvent,
  CloudKitSyncResult,
};
