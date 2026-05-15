package digigun.compress;

/**
 * ICompressor - Interface for compression algorithms
 */
interface ICompressor {
  /**
   * Compress data
   * @param data The raw data to compress
   * @return The compressed data
   */
  function compress(data: haxe.io.Bytes): haxe.io.Bytes;

  /**
   * Decompress data
   * @param data The compressed data
   * @return The decompressed data
   */
  function decompress(data: haxe.io.Bytes): haxe.io.Bytes;

  /**
   * Get the name of the compression algorithm
   * @return Algorithm name
   */
  function getName(): String;

  /**
   * Check whether this compressor exposes the streaming API.
   * Streaming-capable compressors should return true.
   */
  function supportsStreaming(): Bool;

  /**
   * Create a streaming encoder when supported.
   * Returns null for compressors that do not expose streaming encode support.
   */
  function createEncoder(): Null<IStreamingEncoder>;

  /**
   * Create a streaming decoder when supported.
   * Returns null for compressors that do not expose streaming decode support.
   */
  function createDecoder(): Null<IStreamingDecoder>;
}
