export const formatLikeScore = (score: number): string => {
  if (score > 0) {
    return `+${score}`;
  }
  if (score < 0) {
    return score.toString();
  }
  return '0';
};
