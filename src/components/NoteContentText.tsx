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

export const NoteContentText = ({
  content,
  fallback = '',
  numberOfLines,
  style,
  firstLineStyle,
  restStyle,
}: NoteContentTextProps) => {
  const displayContent = content.trim().length > 0 ? content : fallback;
  const lineBreakIndex = displayContent.indexOf('\n');
  const hasRest = lineBreakIndex >= 0;
  const firstLine = hasRest ? displayContent.slice(0, lineBreakIndex) || fallback : displayContent;
  const rest = hasRest ? displayContent.slice(lineBreakIndex + 1).trimStart() : '';

  return (
    <Text style={style} numberOfLines={numberOfLines}>
      <Text style={firstLineStyle}>{firstLine}</Text>
      {rest.length > 0 ? <Text style={restStyle}>{`\n${rest}`}</Text> : null}
    </Text>
  );
};
