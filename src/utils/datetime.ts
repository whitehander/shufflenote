const pad = (input: number) => input.toString().padStart(2, '0');

export const formatKoreanDateTime = (value: number) => {
  const date = new Date(value);
  return `${date.getFullYear()}년 ${pad(date.getMonth() + 1)}월 ${pad(date.getDate())}일 ${pad(date.getHours())}시 ${pad(date.getMinutes())}분 ${pad(date.getSeconds())}초`;
};
