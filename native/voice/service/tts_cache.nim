## Bounded LRU cache for short synthesized TTS clips.

import
  std/[options, tables],
  ../speech

const
  MaxTtsCacheEntries* = 64
  MaxCachedSpeechLen* = 80
  MaxCachedAudioBytes* = 256_000
  CachedPcmFrameBytes* = StreamChunkBytes * 4

type
  TtsCacheEntry* = object
    format*: string
    sampleRate*: int
    data*: string

proc lookupTtsCache*(cache: var OrderedTable[string, TtsCacheEntry], key: string): Option[TtsCacheEntry] =
  ## Fetch a cached short TTS clip and refresh its LRU position; caller holds stateLock.
  if not cache.hasKey(key): return none(TtsCacheEntry)
  let entry = cache[key]
  cache.del(key)
  cache[key] = entry
  some(entry)

proc storeTtsCache*(cache: var OrderedTable[string, TtsCacheEntry], key: string, entry: TtsCacheEntry) =
  ## Save a short TTS clip in the bounded LRU cache; caller holds stateLock.
  if cache.hasKey(key): cache.del(key)
  elif cache.len >= MaxTtsCacheEntries:
    var oldest = ""
    for k in cache.keys:
      oldest = k
      break
    if oldest != "": cache.del(oldest)
  cache[key] = entry
