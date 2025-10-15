import { useCallback } from 'react';
import { useNotesStore } from '@/store/useNotesStore';
import type { LanguageOption } from '@/types/note';

type TranslationParams = Record<string, string | number | undefined>;

interface TranslationTree {
  [key: string]: string | TranslationTree;
}

const translations: Record<LanguageOption, TranslationTree> = {
  ko: {
    nav: {
      tabs: {
        writing: '작성',
        shuffle: '셔플',
        ranking: '랭킹',
        all: '전체보기',
        settings: '설정',
      },
      titles: {
        writing: '작성 모드',
        shuffle: '셔플 노트',
        ranking: '랭킹',
        all: '전체 노트',
        settings: '설정',
      },
    },
    writing: {
      placeholder: '아이디어를 적어보세요',
      location: {
        none: '위치 정보 없음',
        loading: '위치 확인 중...',
      },
      counter: '{{characters}}자 · {{words}}단어',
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
    ranking: {
      likes: '좋아요 {{count}}',
      empty: '아직 좋아요를 받은 노트가 없습니다.',
    },
    allNotes: {
      searchPlaceholder: '검색',
      sort: {
        recent: '최신순',
        oldest: '오래된순',
        likes: '좋아요순',
        length: '길이순',
      },
      empty: '저장된 노트가 없습니다.',
      likes: '좋아요 {{count}}',
    },
    settings: {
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
        title: '작성 모드 배경색',
        description: '글 작성 화면의 배경색을 선택하세요.',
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
          title: '백업 파일 생성',
          subtitle: '노트 데이터를 백업 파일로 저장',
          description: '모든 노트를 백업 파일로 생성하시겠습니까?',
          upload: '백업',
          shareTitle: 'ShuffleNote 백업',
          success: '{{filename}} 백업 파일이 생성되었습니다.',
          error: '백업 파일 생성 중 오류가 발생했습니다.',
          noNotes: '백업할 노트가 없습니다.',
        },
        restore: {
          title: '백업에서 복원',
          subtitle: '백업 파일에서 노트 복원하기',
          description: '백업 파일에서 노트를 복원하시겠습니까?',
          download: '복원',
          success: '{{filename}}에서 {{count}}개의 노트를 복원했습니다.',
          error: '백업 파일 복원 중 오류가 발생했습니다.',
          noBackups: '백업 파일이 없습니다.',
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
      },
    },
    common: {
      likes: '좋아요 {{count}}',
      cancel: '취소',
      export: '내보내기',
      success: '성공',
      error: '오류',
    },
  },
  en: {
    nav: {
      tabs: {
        writing: 'Writing',
        shuffle: 'Shuffle',
        ranking: 'Ranking',
        all: 'All Notes',
        settings: 'Settings',
      },
      titles: {
        writing: 'Writing Mode',
        shuffle: 'Shuffle Notes',
        ranking: 'Ranking',
        all: 'All Notes',
        settings: 'Settings',
      },
    },
    writing: {
      placeholder: 'Write down your idea',
      location: {
        none: 'No location',
        loading: 'Resolving location...',
      },
      counter: '{{characters}} chars · {{words}} words',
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
    ranking: {
      likes: '{{count}} likes',
      empty: 'No notes have likes yet.',
    },
    allNotes: {
      searchPlaceholder: 'Search',
      sort: {
        recent: 'Newest',
        oldest: 'Oldest',
        likes: 'Most liked',
        length: 'Longest',
      },
      empty: 'No notes saved yet.',
      likes: '{{count}} likes',
    },
    settings: {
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
        title: 'Writing background',
        description: 'Pick a background color for the writing screen.',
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
          title: 'Create Backup',
          subtitle: 'Save note data as backup file',
          description: 'Would you like to create a backup file of all notes?',
          upload: 'Backup',
          shareTitle: 'ShuffleNote Backup',
          success: '{{filename}} backup file has been created.',
          error: 'An error occurred during backup creation.',
          noNotes: 'No notes to backup.',
        },
        restore: {
          title: 'Restore from Backup',
          subtitle: 'Restore notes from backup file',
          description: 'Would you like to restore notes from a backup file?',
          download: 'Restore',
          success: 'Restored {{count}} notes from {{filename}}.',
          error: 'An error occurred during backup restore.',
          noBackups: 'No backup files found.',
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
      },
    },
    common: {
      likes: '{{count}} likes',
      cancel: 'Cancel',
      export: 'Export',
      success: 'Success',
      error: 'Error',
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
