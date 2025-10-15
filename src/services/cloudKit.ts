import { NativeModules, Platform } from 'react-native';
import type { Note } from '@/types/note';

interface CloudKitInterface {
  checkAccountStatus(): Promise<'available' | 'noAccount' | 'restricted' | 'couldNotDetermine' | 'unknown'>;
  saveNotes(notesData: { notes: Note[] }): Promise<{ success: boolean; savedCount: number }>;
  fetchNotes(): Promise<{ notes: Note[] }>;
  deleteAllNotes(): Promise<{ success: boolean; deletedCount: number }>;
}

const { CloudKitManager } = NativeModules;

export class CloudKitService {
  private static isAvailable(): boolean {
    return Platform.OS === 'ios' && CloudKitManager;
  }

  static async checkAccountStatus(): Promise<'available' | 'noAccount' | 'restricted' | 'couldNotDetermine' | 'unknown'> {
    if (!this.isAvailable()) {
      throw new Error('CloudKit is not available on this platform');
    }
    
    return CloudKitManager.checkAccountStatus();
  }

  static async syncNotesToCloud(notes: Note[]): Promise<{ success: boolean; savedCount: number }> {
    if (!this.isAvailable()) {
      throw new Error('CloudKit is not available on this platform');
    }

    // Check account status first
    const accountStatus = await this.checkAccountStatus();
    if (accountStatus !== 'available') {
      throw new Error(`iCloud account not available: ${accountStatus}`);
    }

    return CloudKitManager.saveNotes({ notes });
  }

  static async fetchNotesFromCloud(): Promise<Note[]> {
    if (!this.isAvailable()) {
      throw new Error('CloudKit is not available on this platform');
    }

    // Check account status first
    const accountStatus = await this.checkAccountStatus();
    if (accountStatus !== 'available') {
      throw new Error(`iCloud account not available: ${accountStatus}`);
    }

    const result = await CloudKitManager.fetchNotes();
    return result.notes;
  }

  static async deleteAllNotesFromCloud(): Promise<{ success: boolean; deletedCount: number }> {
    if (!this.isAvailable()) {
      throw new Error('CloudKit is not available on this platform');
    }

    // Check account status first
    const accountStatus = await this.checkAccountStatus();
    if (accountStatus !== 'available') {
      throw new Error(`iCloud account not available: ${accountStatus}`);
    }

    return CloudKitManager.deleteAllNotes();
  }

  static async isCloudKitAvailable(): Promise<boolean> {
    if (!this.isAvailable()) {
      return false;
    }

    try {
      const accountStatus = await this.checkAccountStatus();
      return accountStatus === 'available';
    } catch {
      return false;
    }
  }
}

export default CloudKitService;