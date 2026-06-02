import type { ReactNode } from 'react';
import type { TextStyle } from 'react-native';
import { Text } from 'react-native';

interface NoteContentTextProps {
  content: string;
  fallback?: string;
  numberOfLines?: number;
  style?: TextStyle | TextStyle[];
  firstLineStyle?: TextStyle | TextStyle[];
  restStyle?: TextStyle | TextStyle[];
}

type MarkdownPreviewBlockType = 'paragraph' | 'heading' | 'quote' | 'bullet' | 'ordered' | 'todo' | 'code' | 'divider';

interface MarkdownPreviewBlock {
  type: MarkdownPreviewBlockType;
  text: string;
  checked?: boolean;
  marker?: string;
}

export const NoteContentText = ({
  content,
  fallback = '',
  numberOfLines,
  style,
  firstLineStyle,
  restStyle,
}: NoteContentTextProps) => {
  const displayContent = content.trim().length > 0 ? content : fallback;
  const blocks = parseMarkdownPreviewBlocks(displayContent);

  return (
    <Text style={style} numberOfLines={numberOfLines}>
      {blocks.map((block, index) => {
        const isFirstLine = index === 0;
        return (
          <Text
            key={`${index}-${block.type}`}
            style={[
              isFirstLine ? firstLineStyle : restStyle,
              block.type === 'heading' && markdownStyles.heading,
              block.type === 'quote' && markdownStyles.quote,
              block.type === 'code' && markdownStyles.code,
              block.type === 'todo' && block.checked && markdownStyles.checkedTodo,
            ]}
          >
            {index > 0 ? '\n' : null}
            {renderBlockPrefix(block)}
            {renderInlineMarkdown(block.text)}
          </Text>
        );
      })}
    </Text>
  );
};

export const getMarkdownPlainTextPreview = (content: string, fallback = '') => {
  const displayContent = content.trim().length > 0 ? content : fallback;
  return parseMarkdownPreviewBlocks(displayContent)
    .map((block) => `${renderBlockPrefixText(block)}${stripInlineMarkdown(block.text)}`)
    .find((line) => line.trim().length > 0) ?? fallback;
};

const parseMarkdownPreviewBlocks = (content: string): MarkdownPreviewBlock[] => {
  const lines = content.split('\n');
  const blocks = lines.map(parseMarkdownPreviewLine);
  return blocks.length > 0 ? blocks : [{ type: 'paragraph', text: '' }];
};

const parseMarkdownPreviewLine = (raw: string): MarkdownPreviewBlock => {
  const todoMatch = raw.match(/^[-*]\s+\[([ xX])\]\s?(.*)$/);
  if (todoMatch) {
    return {
      type: 'todo',
      text: todoMatch[2] ?? '',
      checked: todoMatch[1].toLowerCase() === 'x',
    };
  }

  const headingMatch = raw.match(/^#{1,3}\s+(.*)$/);
  if (headingMatch) {
    return {
      type: 'heading',
      text: headingMatch[1] ?? '',
    };
  }

  const orderedMatch = raw.match(/^(\d+)\.\s+(.*)$/);
  if (orderedMatch) {
    return {
      type: 'ordered',
      marker: `${orderedMatch[1]}.`,
      text: orderedMatch[2] ?? '',
    };
  }

  const bulletMatch = raw.match(/^[-*]\s+(.*)$/);
  if (bulletMatch) {
    return {
      type: 'bullet',
      text: bulletMatch[1] ?? '',
    };
  }

  const quoteMatch = raw.match(/^>\s?(.*)$/);
  if (quoteMatch) {
    return {
      type: 'quote',
      text: quoteMatch[1] ?? '',
    };
  }

  const codeMatch = raw.match(/^(?:`{3}\s?| {4})(.*)$/);
  if (codeMatch) {
    return {
      type: 'code',
      text: codeMatch[1] ?? '',
    };
  }

  if (/^(?:-{3,}|\*{3,})$/.test(raw.trim())) {
    return {
      type: 'divider',
      text: '---',
    };
  }

  return {
    type: 'paragraph',
    text: raw,
  };
};

const renderBlockPrefix = (block: MarkdownPreviewBlock) => {
  const prefix = renderBlockPrefixText(block);
  return prefix.length > 0 ? <Text style={markdownStyles.marker}>{prefix}</Text> : null;
};

const renderBlockPrefixText = (block: MarkdownPreviewBlock) => {
  switch (block.type) {
    case 'bullet':
      return '• ';
    case 'ordered':
      return `${block.marker ?? '1.'} `;
    case 'todo':
      return `${block.checked ? '☑' : '☐'} `;
    case 'quote':
      return '| ';
    default:
      return '';
  }
};

const renderInlineMarkdown = (text: string): ReactNode => {
  if (text.length === 0) {
    return null;
  }

  const segments: ReactNode[] = [];
  const pattern = /(`[^`]+`|\*\*[^*]+\*\*|__[^_]+__|~~[^~]+~~|\*[^*\s][^*]*\*|_[^_\s][^_]*_|\[[^\]]+\]\([^)]+\))/g;
  let lastIndex = 0;
  let match: RegExpExecArray | null;

  while ((match = pattern.exec(text)) !== null) {
    if (match.index > lastIndex) {
      segments.push(text.slice(lastIndex, match.index));
    }

    segments.push(renderInlineToken(match[0], segments.length));
    lastIndex = match.index + match[0].length;
  }

  if (lastIndex < text.length) {
    segments.push(text.slice(lastIndex));
  }

  return segments;
};

const renderInlineToken = (token: string, key: number) => {
  if (token.startsWith('`') && token.endsWith('`')) {
    return (
      <Text key={key} style={markdownStyles.inlineCode}>
        {token.slice(1, -1)}
      </Text>
    );
  }

  if (token.startsWith('**') && token.endsWith('**')) {
    return (
      <Text key={key} style={markdownStyles.bold}>
        {token.slice(2, -2)}
      </Text>
    );
  }

  if (token.startsWith('__') && token.endsWith('__')) {
    return (
      <Text key={key} style={markdownStyles.bold}>
        {token.slice(2, -2)}
      </Text>
    );
  }

  if (token.startsWith('~~') && token.endsWith('~~')) {
    return (
      <Text key={key} style={markdownStyles.strike}>
        {token.slice(2, -2)}
      </Text>
    );
  }

  if (token.startsWith('*') && token.endsWith('*')) {
    return (
      <Text key={key} style={markdownStyles.italic}>
        {token.slice(1, -1)}
      </Text>
    );
  }

  if (token.startsWith('_') && token.endsWith('_')) {
    return (
      <Text key={key} style={markdownStyles.italic}>
        {token.slice(1, -1)}
      </Text>
    );
  }

  const linkMatch = token.match(/^\[([^\]]+)\]\([^)]+\)$/);
  if (linkMatch) {
    return (
      <Text key={key} style={markdownStyles.link}>
        {linkMatch[1]}
      </Text>
    );
  }

  return token;
};

const stripInlineMarkdown = (text: string) => {
  return text
    .replace(/`([^`]+)`/g, '$1')
    .replace(/\*\*([^*]+)\*\*/g, '$1')
    .replace(/__([^_]+)__/g, '$1')
    .replace(/~~([^~]+)~~/g, '$1')
    .replace(/\*([^*\s][^*]*)\*/g, '$1')
    .replace(/_([^_\s][^_]*)_/g, '$1')
    .replace(/\[([^\]]+)\]\([^)]+\)/g, '$1');
};

const markdownStyles = {
  heading: {
    fontSize: 21,
    fontWeight: '800',
    lineHeight: 28,
  },
  quote: {
    fontStyle: 'italic',
    opacity: 0.82,
  },
  code: {
    fontFamily: 'Courier',
  },
  checkedTodo: {
    textDecorationLine: 'line-through',
    opacity: 0.72,
  },
  marker: {
    opacity: 0.72,
  },
  inlineCode: {
    fontFamily: 'Courier',
    fontSize: 14,
  },
  bold: {
    fontWeight: '800',
  },
  italic: {
    fontStyle: 'italic',
  },
  strike: {
    textDecorationLine: 'line-through',
  },
  link: {
    fontWeight: '700',
    textDecorationLine: 'underline',
  },
} satisfies Record<string, TextStyle>;
