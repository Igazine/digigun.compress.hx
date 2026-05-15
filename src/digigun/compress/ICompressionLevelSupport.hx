package digigun.compress;

/**
 * Optional interface for compressors that expose a 0-9 compression level.
 */
interface ICompressionLevelSupport {
  function setCompressionLevel(level: Int): Void;
  function getCompressionLevel(): Int;
}
