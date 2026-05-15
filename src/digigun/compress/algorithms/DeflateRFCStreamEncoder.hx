package digigun.compress.algorithms;

import digigun.compress.IStreamingEncoder;
import digigun.compress.algorithms.rfc1951.RfcBitWriter;
import haxe.io.Bytes;

class DeflateRFCStreamEncoder implements IStreamingEncoder {
  private var owner: DeflateRFC;
  private var writer: RfcBitWriter;
  private var emittedLength: Int;
  private var finished: Bool;

  public function new(owner: DeflateRFC) {
    this.owner = owner;
    writer = new RfcBitWriter();
    emittedLength = 0;
    finished = false;
  }

  public function write(data: Bytes): Bytes {
    ensureOpen();
    if (data.length == 0) {
      return Bytes.alloc(0);
    }

    owner.appendCompressedData(writer, data, false);
    return drainWriter();
  }

  public function flush(): Bytes {
    ensureOpen();
    owner.appendSyncFlush(writer);
    return drainWriter();
  }

  public function finish(): Bytes {
    if (finished) {
      return Bytes.alloc(0);
    }

    owner.appendCompressedData(writer, Bytes.alloc(0), true);
    finished = true;
    return drainWriter(true);
  }

  public function isFinished(): Bool {
    return finished;
  }

  private function ensureOpen(): Void {
    if (finished) {
      throw "Streaming DEFLATE encoder already finished";
    }
  }

  private function drainWriter(?finalize: Bool = false): Bytes {
    var bytes = finalize ? writer.getBytes() : writer.getCommittedBytes();
    if (bytes.length <= emittedLength) {
      return Bytes.alloc(0);
    }

    var result = Bytes.alloc(bytes.length - emittedLength);
    for (i in emittedLength...bytes.length) {
      result.set(i - emittedLength, bytes.get(i));
    }
    emittedLength = bytes.length;
    return result;
  }
}
