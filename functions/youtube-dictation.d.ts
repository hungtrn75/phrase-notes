export class YouTubeDictationError extends Error {
  constructor(message: string, status?: number);
  status: number;
}

export function segmentCaptions(captions: unknown, durationMs: number, options?: {rolling?: boolean}):
  {text: string; startMs: number; endMs: number}[];

export function createYouTubeDictation(payload: unknown, options?: {signal?: AbortSignal}): Promise<{
  title: string;
  segments: {text: string; startMs: number; endMs: number}[];
  audio: {extension: string; contentType: string; data: string};
}>;
