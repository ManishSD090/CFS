// src/utils/date.util.js

/**
 * Parse a date input into a UTC midnight Date (or UTC end-of-day when endOfDay=true)
 * suitable for Prisma `@db.Date` columns without local-timezone day shifts.
 *
 * - Naive strings ("YYYY-MM-DD" or "YYYY-MM-DDTHH:mm:ss(.sss)" without Z/offset)
 *   preserve their explicit calendar date in UTC.
 * - Exact UTC midnight values ("...T00:00:00.000Z") preserve their UTC calendar date.
 * - Offset-aware timestamps (e.g. client local midnight via `.toISOString()`) use
 *   the server's local calendar date in UTC.
 */
export const toUtcDate = (input, { endOfDay = false } = {}) => {
  const hour = endOfDay ? 23 : 0;
  const minute = endOfDay ? 59 : 0;
  const second = endOfDay ? 59 : 0;
  const ms = endOfDay ? 999 : 0;

  if (!input) {
    const now = new Date();
    return new Date(
      Date.UTC(now.getFullYear(), now.getMonth(), now.getDate(), hour, minute, second, ms)
    );
  }

  if (typeof input === 'string') {
    const trimmed = input.trim();
    const naiveMatch = trimmed.match(/^(\d{4})-(\d{2})-(\d{2})(?:$|T[\d:.]+$)/);
    if (naiveMatch) {
      const year = Number(naiveMatch[1]);
      const month = Number(naiveMatch[2]) - 1;
      const day = Number(naiveMatch[3]);
      return new Date(Date.UTC(year, month, day, hour, minute, second, ms));
    }
  }

  const parsed = input instanceof Date ? new Date(input.getTime()) : new Date(input);
  if (Number.isNaN(parsed.getTime())) {
    return parsed;
  }

  if (
    parsed.getUTCHours() === 0 &&
    parsed.getUTCMinutes() === 0 &&
    parsed.getUTCSeconds() === 0 &&
    parsed.getUTCMilliseconds() === 0
  ) {
    return new Date(
      Date.UTC(
        parsed.getUTCFullYear(),
        parsed.getUTCMonth(),
        parsed.getUTCDate(),
        hour,
        minute,
        second,
        ms
      )
    );
  }

  return new Date(
    Date.UTC(
      parsed.getFullYear(),
      parsed.getMonth(),
      parsed.getDate(),
      hour,
      minute,
      second,
      ms
    )
  );
};
