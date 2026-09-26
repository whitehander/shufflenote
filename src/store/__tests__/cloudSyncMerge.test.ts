import { preservingLocalEditsDuringSync } from '../cloudSyncMerge';
import type { Note } from '../../types/note';

const note = (id: string, content: string, updatedAt: number): Note => ({
  id,
  content,
  createdAt: 1,
  updatedAt,
  likeScore: 0,
  latitude: null,
  longitude: null,
  characterCount: content.length,
  wordCount: content.trim() ? content.trim().split(/\s+/u).length : 0,
});

const initial = note('edited', 'before sync', 10);
const synced = note('edited', 'stale cloud copy', 20);
const remoteOnly = note('remote', 'arrived from iCloud', 30);
const localEdit = note('edited', 'typed during sync', 40);
const createdDuringSync = note('new-local', 'new note', 50);

const merged = preservingLocalEditsDuringSync(
  [synced, remoteOnly],
  [initial],
  [localEdit, createdDuringSync],
);
const byId = new Map(merged.map((item) => [item.id, item]));

if (byId.get('edited')?.content !== localEdit.content) {
  throw new Error('A newer local edit must survive a stale sync response.');
}
if (byId.get('new-local')?.content !== createdDuringSync.content) {
  throw new Error('A note created during sync must survive the response.');
}
if (byId.get('remote')?.content !== remoteOnly.content) {
  throw new Error('Unchanged remote notes must still be applied.');
}

console.log('PASS preserves local edits and additions made during sync');
