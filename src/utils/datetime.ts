import type { DateFormatOption } from '@/types/note';

const pad = (input: number) => input.toString().padStart(2, '0');

const formatByPattern = (date: Date, format: DateFormatOption) => {
  const year = date.getFullYear();
  const month = pad(date.getMonth() + 1);
  const day = pad(date.getDate());
  const hour = pad(date.getHours());
  const minute = pad(date.getMinutes());
  const second = pad(date.getSeconds());

  switch (format) {
    case 'MDY':
      return `${month}/${day}/${year} ${hour}:${minute}:${second}`;
    case 'DMY':
      return `${day}/${month}/${year} ${hour}:${minute}:${second}`;
    case 'YMD':
    default:
      return `${year}/${month}/${day} ${hour}:${minute}:${second}`;
  }
};

export const formatDateTime = (value: number, format: DateFormatOption) => {
  const date = new Date(value);
  return formatByPattern(date, format);
};
