package digigun.compress.algorithms;

import digigun.compress.IStreamingEncoder;
import digigun.compress.utils.ByteFormat;
import haxe.crypto.Crc32;
import haxe.io.Bytes;
import haxe.io.BytesBuffer;

class GzipRFCStreamEncoder implements IStreamingEncoder {
  private var owner: GzipRFC;
  private var deflateEncoder: DeflateRFCStreamEncoder;
  private var crc: Crc32;
  private var totalSize: Int;
  private var headerWritten: Bool;
  private var finished: Bool;

  public function new(owner: GzipRFC, deflateEncoder: DeflateRFCStreamEncoder) {
    this.owner = owner;
    this.deflateEncoder = deflateEncoder;
    crc = new Crc32();
    totalSize = 0;
    headerWritten = false;
    finished = false;
  }

  public function write(data: Bytes): Bytes {
    ensureOpen();
    var buffer = new BytesBuffer();
    writeHeader(buffer);
    if (data.length > 0) {
      crc.update(data, 0, data.length);
      totalSize += data.length;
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
    ByteFormat.writeUInt32LE(buffer, crc.get());
    ByteFormat.writeUInt32LE(buffer, totalSize);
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

    buffer.addByte(0x1F);
    buffer.addByte(0x8B);
    buffer.addByte(8);
    buffer.addByte(0);
    ByteFormat.writeUInt32LE(buffer, 0);
    buffer.addByte(owner.getExtraFlags());
    buffer.addByte(255);
    headerWritten = true;
  }

  private function ensureOpen(): Void {
    if (finished) {
      throw "Streaming gzip encoder already finished";
    }
  }
}
