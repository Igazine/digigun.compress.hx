package digigun.compress;

import haxe.io.Bytes;

/**
 * Incremental encoder for chunked compression output.
 */
interface IStreamingEncoder {
  function write(data: Bytes): Bytes;
  function flush(): Bytes;
  function finish(): Bytes;
  function isFinished(): Bool;
}
