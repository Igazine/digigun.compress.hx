package digigun.compress;

/**
 * Optional interface for algorithms that expose stateful streaming encoders and decoders.
 */
interface IStreamingCompressionSupport {
  function createEncoder(): IStreamingEncoder;
  function createDecoder(): IStreamingDecoder;
}
