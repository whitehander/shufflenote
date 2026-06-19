import { Platform } from 'react-native';
import ShuffleNoteCloudKitModule from '../../modules/shufflenote-cloud-kit/src/ShuffleNoteCloudKitModule';
import { createICloudDriveService } from './iCloudDriveCore';

export {
  createICloudDriveService,
  ICloudDriveUnavailableError,
  retainedDeletedNoteIDsForSync,
  syncedNotesExcludingDeletedIDs,
  type ICloudDriveAccountStatus,
  type ICloudDriveNoteSyncResult,
  type ICloudDriveRemoteChangeEvent,
  type ICloudDriveSyncResult,
  type NativeICloudDriveClient,
} from './iCloudDriveCore';

export const ICloudDriveService = createICloudDriveService({
  platformOS: Platform.OS,
  nativeClient: ShuffleNoteCloudKitModule,
});

export default ICloudDriveService;
