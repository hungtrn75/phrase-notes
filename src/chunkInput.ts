type ChunkInput = {phrase:string; context:string};

const bullet = /^(?:[*•-]\s+)/;

export function parseChunkInput(input:string):ChunkInput[] {
  const entries:ChunkInput[] = [];
  for (const rawLine of input.split(/\r\n|[\n\r\u2028\u2029]/)) {
    const line = rawLine.trim();
    if (!line) continue;

    const previous = entries.at(-1);
    if (previous && previous.phrase.includes('+') && bullet.test(line)) {
      const detail = line.replace(bullet,'').trim();
      if (detail) previous.context = [previous.context,detail].filter(Boolean).join('\n');
      continue;
    }

    const [phrasePart,...contextParts] = line.replace(bullet,'').split('|');
    const phrase = phrasePart.trim();
    if (phrase) entries.push({phrase,context:contextParts.join('|').trim()});
  }
  return entries;
}
