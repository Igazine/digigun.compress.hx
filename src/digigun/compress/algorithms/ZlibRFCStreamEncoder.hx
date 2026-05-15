package digigun.compress.algorithms;

import digigun.compress.IStreamingEncoder;
import digigun.compress.utils.ByteFormat;
import haxe.crypto.Adler32;
import haxe.io.Bytes;
import haxe.io.BytesBuffer;

class ZlibRFCStreamEncoder implements IStreamingEncoder {
  private var owner: ZlibRFC;
  private var deflateEncoder: DeflateRFCStreamEncoder;
  private var checksum: Adler32;
  private var headerWritten: Bool;
  private var finished: Bool;

  public function new(owner: ZlibRFC, deflateEncoder: DeflateRFCStreamEncoder) {
    this.owner = owner;
    this.deflateEncoder = deflateEncoder;
    checksum = new Adler32();
    headerWritten = false;
    finished = false;
  }

  public function write(data: Bytes): Bytes {
    ensureOpen();
    var buffer = new BytesBuffer();
    writeHeader(buffer);
    if (data.length > 0) {
      checksum.update(data, 0, data.length);
      var compressed = deflateEncoder.write(data);
      buffer.addBytes(compressed, 0, compressed.length);
    }
    return buffer.getBytes();
  }

  public function flush(): Bytes {
    ensureOpen();
    var buffer = new BytesBuffer();
    writeHeader(buffer);
    var flushed = deflateEncoder.flush();
    buffer.addBytes(flushed, 0, flushed.length);
    return buffer.getBytes();
  }

  public function finish(): Bytes {
    if (finished) {
      return Bytes.alloc(0);
    }

    var buffer = new BytesBuffer();
    writeHeader(buffer);
    var finalBytes = deflateEncoder.finish();
    buffer.addBytes(finalBytes, 0, finalBytes.length);
    ByteFormat.writeUInt32BE(buffer, checksum.get());
    finished = true;
    return buffer.getBytes();
  }

  public function isFinished(): Bool {
    return finished;
  }

  private function writeHeader(buffer: BytesBuffer): Void {
    if (headerWritten) {
      return;
    }
    buffer.addByte(0x78);
    buffer.addByte(owner.buildFlags());
    headerWritten = true;
  }

  private function ensureOpen(): Void {
    if (finished) {
      throw "Streaming zlib encoder already finished";
    }
  }
}
