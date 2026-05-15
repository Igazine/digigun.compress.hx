package digigun.compress;

import haxe.io.Bytes;

/**
 * Incremental decoder for chunked compressed input.
 */
interface IStreamingDecoder {
  function write(data: Bytes): Bytes;
  function finish(): Bytes;
  function isFinished(): Bool;
}
