import { useCallback } from 'react';
import { useNotesStore } from '@/store/useNotesStore';
import type { LanguageOption } from '@/types/note';

type TranslationParams = Record<string, string | number | undefined>;

interface TranslationTree {
  [key: string]: string | TranslationTree;
}

const translations: Record<LanguageOption, TranslationTree> = {
  ko: {
    shareCapture: {
      importFailed: '공유한 노트를 아직 가져오지 못했어요. 앱을 다시 열면 재시도합니다.',
    },
    nav: {
      tabs: {
        writing: '작성',
        shuffle: '셔플',
        ranking: '랭킹',
        settings: '설정',
      },
      titles: {
        writing: '작성 모드',
        shuffle: '셔플 노트',
        ranking: '랭킹',
        settings: '설정',
      },
      actions: {
        newNote: '새 노트',
      },
    },
    writing: {
      placeholder: '아이디어를 적어보세요',
      location: {
        none: '위치 정보 없음',
        loading: '위치 확인 중...',
        pickerTitle: '위치 선택',
        useCurrent: '현재 위치로 이동',
        locating: '현재 위치 확인 중...',
        choose: '위치 선택',
      },
      counter: '{{characters}}자 · {{words}}단어',
      editorActions: {
        copy: '복사', cut: '잘라내기', delete: '삭제', share: '공유', plusOne: '+1', minusOne: '-1', find: '찾기', undo: '실행 취소', redo: '다시 실행',
        copyFeedback: '복사했어요!', cutFeedback: '잘라냈어요!', deleteFeedback: '삭제했어요!', shareFeedback: '공유 메뉴를 열었어요!', shareEmptyFeedback: '공유할 내용이 없어요',
        plusOneFeedback: '+1 완료', minusOneFeedback: '-1 완료', findFeedback: '찾기', undoFeedback: '실행 취소했어요!', redoFeedback: '다시 실행했어요!',
      },
    },
    shuffle: {
      actions: {
        dislike: '-1',
        skip: '스킵',
        like: '+1',
        back: '이전',
      },
      result: {
        like: '+1',
        dislike: '-1',
        skip: '스킵',
      },
      proximity: {
        on: '켜짐',
        off: '꺼짐',
      },
      loadingLocation: '위치를 확인하는 중입니다…',
      remaining: '남은 노트 {{count}}개',
      likes: '좋아요 {{count}}',
      emptyTitle: '모든 노트를 확인했습니다.',
      emptyDescription: '다시 셔플하여 새로운 순서로 확인해보세요.',
      reshuffle: '다시 셔플하기',
      recordedAt: '작성일 {{datetime}}',
      location: {
        none: '위치 정보 없음',
        loading: '위치 확인 중...',
        error: '위치 확인 실패',
      },
    },
    allNotes: {
      searchPlaceholder: '검색',
      sort: {
        recent: '최신순',
        oldest: '오래된순',
        likes: '랭킹',
        length: '길이순',
      },
      empty: '저장된 노트가 없습니다.',
      likes: '좋아요 {{count}}',
      organizer: {
        title: '랭킹',
        subtitle: '저장된 노트 {{count}}개',
        total: '전체',
        liked: '좋아요',
        words: '단어',
        empty: '정리할 노트가 없습니다.',
      },
      detail: {
        emptyContent: '빈 노트',
        updatedAt: '수정일',
        characters: '글자',
        words: '단어',
        save: '저장',
        saved: '저장됨',
        delete: '삭제',
        deleteTitle: '노트 삭제',
        deleteMessage: '이 노트를 삭제할까요?',
      },
    },
    settings: {
      editorActions: {
        title: '편집 버튼 순서',
        description: '오른쪽 핸들을 잡고 드래그해 표시 순서를 바꾸세요.',
        openDescription: '키보드 위에 표시할 버튼과 순서를 변경합니다.',
        dragHandle: '{{action}} 순서 변경 핸들',
      },
      autoNewNote: {
        title: '새 노트 자동 전환',
        description: '백그라운드에서 돌아왔을 때 새 노트를 열 타이밍을 고르세요.',
      },
      delayOptions: {
        none: '안함',
        immediate: '직후',
        later: '이후',
      },
      inputUnits: {
        minutes: '분',
        seconds: '초',
      },
      theme: {
        title: '테마',
        description: '앱 전체의 밝기 모드를 선택하세요.',
        system: '시스템',
        light: '라이트',
        dark: '다크',
      },
      writingBackground: {
        title: '앱 배경색',
        description: '모든 화면에 적용할 배경색을 선택하세요.',
      },
      dateFormat: {
        title: '날짜 형식',
        description: '노트에 표시되는 날짜 형식을 선택하세요.',
      },
      language: {
        title: '언어',
        description: '앱에서 사용할 언어를 선택하세요.',
      },
      dataManagement: {
        title: '데이터 관리',
        description: '노트 데이터를 내보내거나 동기화하세요.',
        sync: {
          title: 'iCloud 동기화',
          subtitle: '꺼짐 - 눌러서 자동 동기화 켜기',
          enabledSubtitle: '켜짐 - 변경될 때마다 자동 동기화',
          description: '노트 변경사항을 iCloud에 자동 동기화합니다.',
          upload: '동기화',
          enabled: '켜짐',
          disabled: '꺼짐',
          syncing: 'iCloud와 동기화 중...',
          shareTitle: 'ShuffleNote iCloud 동기화',
          success: '{{count}}개의 노트가 iCloud에 동기화되었습니다.',
          error: 'iCloud 동기화 중 오류가 발생했습니다.',
          noNotes: '동기화할 노트가 없습니다.',
        },
        restore: {
          title: 'iCloud에서 복원',
          subtitle: 'iCloud에서 노트 가져오기',
          description: 'iCloud에서 노트를 가져오시겠습니까?',
          download: '가져오기',
          success: '{{filename}}에서 {{count}}개의 노트를 가져왔습니다.',
          error: 'iCloud 복원 중 오류가 발생했습니다.',
          noBackups: 'iCloud에 동기화된 노트가 없습니다.',
          invalidFile: '유효하지 않은 백업 파일 형식입니다.',
        },
        export: {
          title: '노트 내보내기',
          subtitle: '모든 노트를 하나의 Markdown 파일로 내보내기',
          description: '모든 노트를 Markdown 파일로 내보내시겠습니까?',
          shareTitle: 'ShuffleNote 내보내기',
          success: '{{filename}} 파일이 생성되었습니다.',
          error: '내보내기 중 오류가 발생했습니다.',
          noNotes: '내보낼 노트가 없습니다.',
        },
        localInventory: {
          title: '이전 자료 점검',
          subtitle: '본문을 표시하거나 자료를 변경하지 않고 이 기기의 이전 자료 개수만 확인',
          loading: '이전 자료를 점검하는 중...',
          error: '이전 자료 점검 중 오류가 발생했습니다.',
          unavailable: '이 기기에서는 사용할 수 없습니다.',
          liveCount: '저장된 자료: {{count}}',
          tombstoneCount: '삭제 기록: {{count}}',
          unknownCount: '알 수 없음',
          completeness: {
            complete: '점검 완료',
            incomplete: '일부 자료를 확인하지 못했습니다.',
            error: '점검 결과를 확인할 수 없습니다.',
          },
        },
      },
    },
    common: {
      likes: '좋아요 {{count}}',
      cancel: '취소',
      done: '완료',
      export: '내보내기',
      success: '성공',
      error: '오류',
      confirm: '확인',
    },
  },
  en: {
    shareCapture: {
      importFailed: 'The shared note could not be imported yet. Reopen the app to retry.',
    },
    nav: {
      tabs: {
        writing: 'Writing',
        shuffle: 'Shuffle',
        ranking: 'Ranking',
        settings: 'Settings',
      },
      titles: {
        writing: 'Writing Mode',
        shuffle: 'Shuffle Notes',
        ranking: 'Ranking',
        settings: 'Settings',
      },
      actions: {
        newNote: 'New Note',
      },
    },
    writing: {
      placeholder: 'Write down your idea',
      location: {
        none: 'No location',
        loading: 'Resolving location...',
        pickerTitle: 'Choose Location',
        useCurrent: 'Use Current Location',
        locating: 'Locating...',
        choose: 'Choose location',
      },
      counter: '{{characters}} chars · {{words}} words',
      editorActions: {
        copy: 'Copy', cut: 'Cut', delete: 'Delete', share: 'Share', plusOne: '+1', minusOne: '-1', find: 'Find', undo: 'Undo', redo: 'Redo',
        copyFeedback: 'Copied!', cutFeedback: 'Cut!', deleteFeedback: 'Deleted!', shareFeedback: 'Ready to share!', shareEmptyFeedback: 'Nothing to share',
        plusOneFeedback: '+1 applied', minusOneFeedback: '-1 applied', findFeedback: 'Find', undoFeedback: 'Undone!', redoFeedback: 'Redone!',
      },
    },
    shuffle: {
      actions: {
        dislike: '-1',
        skip: 'Skip',
        like: '+1',
        back: 'Back',
      },
      result: {
        like: '+1',
        dislike: '-1',
        skip: 'Skipped',
      },
      proximity: {
        on: 'On',
        off: 'Off',
      },
      loadingLocation: 'Checking location…',
      remaining: '{{count}} notes remaining',
      likes: '{{count}} likes',
      emptyTitle: 'You reviewed every note.',
      emptyDescription: 'Shuffle again to see them in a new order.',
      reshuffle: 'Shuffle Again',
      recordedAt: 'Created {{datetime}}',
      location: {
        none: 'No location',
        loading: 'Resolving location...',
        error: 'Location unavailable',
      },
    },
    allNotes: {
      searchPlaceholder: 'Search',
      sort: {
        recent: 'Newest',
        oldest: 'Oldest',
        likes: 'Ranking',
        length: 'Longest',
      },
      empty: 'No notes saved yet.',
      likes: '{{count}} likes',
      organizer: {
        title: 'Ranking',
        subtitle: '{{count}} saved notes',
        total: 'Total',
        liked: 'Liked',
        words: 'Words',
        empty: 'No notes to organize.',
      },
      detail: {
        emptyContent: 'Untitled note',
        updatedAt: 'Updated',
        characters: 'Chars',
        words: 'Words',
        save: 'Save',
        saved: 'Saved',
        delete: 'Delete',
        deleteTitle: 'Delete Note',
        deleteMessage: 'Delete this note?',
      },
    },
    settings: {
      editorActions: {
        title: 'Editor Button Order',
        description: 'Drag the handle on the right to change the button order.',
        openDescription: 'Choose which actions appear above the keyboard and their order.',
        dragHandle: 'Reorder {{action}}',
      },
      autoNewNote: {
        title: 'Auto new note',
        description: 'Choose when to open a fresh note after returning to the app.',
      },
      delayOptions: {
        none: 'Off',
        immediate: 'Immediately',
        later: 'After',
      },
      inputUnits: {
        minutes: 'min',
        seconds: 'sec',
      },
      theme: {
        title: 'Theme',
        description: 'Choose the overall appearance of the app.',
        system: 'System',
        light: 'Light',
        dark: 'Dark',
      },
      writingBackground: {
        title: 'App background',
        description: 'Pick a background color for every screen.',
      },
      dateFormat: {
        title: 'Date format',
        description: 'Choose how dates appear on notes.',
      },
      language: {
        title: 'Language',
        description: 'Select the language used in the app.',
      },
      dataManagement: {
        title: 'Data Management',
        description: 'Export or sync your note data.',
        sync: {
          title: 'iCloud Sync',
          subtitle: 'Off - tap to enable automatic sync',
          enabledSubtitle: 'On - syncs automatically after changes',
          description: 'Automatically sync note changes to iCloud.',
          upload: 'Sync',
          enabled: 'On',
          disabled: 'Off',
          syncing: 'Syncing with iCloud...',
          shareTitle: 'ShuffleNote iCloud Sync',
          success: '{{count}} notes synced to iCloud successfully.',
          error: 'An error occurred during iCloud sync.',
          noNotes: 'No notes to sync.',
        },
        restore: {
          title: 'Restore from iCloud',
          subtitle: 'Fetch notes from iCloud',
          description: 'Would you like to fetch notes from iCloud?',
          download: 'Fetch',
          success: 'Fetched {{count}} notes from {{filename}}.',
          error: 'An error occurred during iCloud restore.',
          noBackups: 'No notes found in iCloud.',
          invalidFile: 'Invalid backup file format.',
        },
        export: {
          title: 'Export Notes',
          subtitle: 'Export all notes as a single Markdown file',
          description: 'Would you like to export all notes as a Markdown file?',
          shareTitle: 'ShuffleNote Export',
          success: '{{filename}} file has been created.',
          error: 'An error occurred during export.',
          noNotes: 'No notes to export.',
        },
        localInventory: {
          title: 'Check Previous Data',
          subtitle: 'Counts previous data on this device without showing note text or changing data',
          loading: 'Checking previous data...',
          error: 'An error occurred while checking previous data.',
          unavailable: 'Unavailable on this device.',
          liveCount: 'Saved items: {{count}}',
          tombstoneCount: 'Deleted records: {{count}}',
          unknownCount: 'Unknown',
          completeness: {
            complete: 'Check complete',
            incomplete: 'Some data could not be checked.',
            error: 'The check result is unavailable.',
          },
        },
      },
    },
    common: {
      likes: '{{count}} likes',
      cancel: 'Cancel',
      done: 'Done',
      export: 'Export',
      success: 'Success',
      error: 'Error',
      confirm: 'Confirm',
    },
  },
};

const FALLBACK_LANGUAGE: LanguageOption = 'ko';

const interpolate = (template: string, params?: TranslationParams) =>
  template.replace(/\{\{(.*?)\}\}/g, (match, key) => {
    const trimmed = key.trim();
    const value = params?.[trimmed];
    return value != null ? String(value) : match;
  });

const resolveKey = (language: LanguageOption, key: string): string | undefined => {
  const segments = key.split('.');
  let current: any = translations[language];
  for (const segment of segments) {
    if (current && typeof current === 'object' && segment in current) {
      current = current[segment];
    } else {
      current = undefined;
      break;
    }
  }
  if (typeof current === 'string') {
    return current;
  }
  if (language !== FALLBACK_LANGUAGE) {
    return resolveKey(FALLBACK_LANGUAGE, key);
  }
  return undefined;
};

export const translate = (language: LanguageOption, key: string, params?: TranslationParams) => {
  const template = resolveKey(language, key);
  if (!template) {
    return key;
  }
  return interpolate(template, params);
};

export const useTranslation = () => {
  const language = useNotesStore((state) => state.preferences.language);
  const t = useCallback((key: string, params?: TranslationParams) => translate(language, key, params), [language]);
  return { t, language };
};
