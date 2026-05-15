package digigun.compress.algorithms;

import digigun.compress.IStreamingDecoder;
import digigun.compress.utils.ByteFormat;
import haxe.crypto.Crc32;
import haxe.io.Bytes;

class GzipRFCStreamDecoder implements IStreamingDecoder {
  private static inline var ID1: Int = 0x1F;
  private static inline var ID2: Int = 0x8B;
  private static inline var CM_DEFLATE: Int = 8;

  private var deflateDecoder: DeflateRFCStreamDecoder;
  private var headerBuffer: Array<Int>;
  private var trailerBuffer: Array<Int>;
  private var headerParsed: Bool;
  private var crc: Crc32;
  private var totalSize: Int;
  private var finished: Bool;

  public function new(deflateDecoder: DeflateRFCStreamDecoder) {
    this.deflateDecoder = deflateDecoder;
    headerBuffer = [];
    trailerBuffer = [];
    headerParsed = false;
    crc = new Crc32();
    totalSize = 0;
    finished = false;
  }

  public function write(data: Bytes): Bytes {
    ensureOpen();
    var output = Bytes.alloc(0);

    if (!headerParsed) {
      appendBytes(headerBuffer, data);
      var headerLength = tryParseHeaderLength();
      if (headerLength == null) {
        return output;
      }
      headerParsed = true;
      var remainder = ByteFormat.fromArray(headerBuffer.slice(headerLength, headerBuffer.length));
      headerBuffer = [];
      if (remainder.length > 0) {
        output = feedCompressedBytes(remainder);
      }
      return output;
    }

    return feedCompressedBytes(data);
  }

  public function finish(): Bytes {
    ensureOpen();
    if (!headerParsed) {
      throw "Invalid gzip stream: too short";
    }

    var output = Bytes.alloc(0);
    if (!deflateDecoder.isFinished()) {
      output = deflateDecoder.finish();
      updateState(output);
      appendBytes(trailerBuffer, deflateDecoder.getUnreadInput());
    }

    if (trailerBuffer.length != 8) {
      throw trailerBuffer.length < 8 ? "Invalid gzip stream: truncated trailer" : "Invalid gzip stream: unexpected trailing data";
    }

    var expectedCrc = ByteFormat.readUInt32LEFromArray(trailerBuffer, 0);
    var expectedSize = ByteFormat.readUInt32LEFromArray(trailerBuffer, 4);
    var actualCrc = crc.get();
    if (actualCrc != expectedCrc) {
      throw "Invalid gzip stream: CRC32 mismatch";
    }
    if ((totalSize & 0xFFFFFFFF) != expectedSize) {
      throw "Invalid gzip stream: size mismatch";
    }

    finished = true;
    return output;
  }

  public function isFinished(): Bool {
    return finished;
  }

  private function feedCompressedBytes(data: Bytes): Bytes {
    if (!deflateDecoder.isFinished()) {
      var output = deflateDecoder.write(data);
      updateState(output);
      if (deflateDecoder.isFinished()) {
        appendBytes(trailerBuffer, deflateDecoder.getUnreadInput());
      }
      return output;
    }

    appendBytes(trailerBuffer, data);
    return Bytes.alloc(0);
  }

  private function tryParseHeaderLength(): Null<Int> {
    if (headerBuffer.length < 10) {
      return null;
    }
    if (headerBuffer[0] != ID1 || headerBuffer[1] != ID2) {
      throw "Invalid gzip stream: bad magic";
    }
    if (headerBuffer[2] != CM_DEFLATE) {
      throw "Invalid gzip stream: unsupported compression method";
    }

    var flags = headerBuffer[3];
    if ((flags & 0xE0) != 0) {
      throw "Invalid gzip stream: reserved flags set";
    }
    var offset = 10;

    if ((flags & 0x04) != 0) {
      if (headerBuffer.length < offset + 2) {
        return null;
      }
      var xlen = headerBuffer[offset] | (headerBuffer[offset + 1] << 8);
      if (headerBuffer.length < offset + 2 + xlen) {
        return null;
      }
      offset += 2 + xlen;
    }
    if ((flags & 0x08) != 0) {
      offset = findZeroTerminatedOffset(offset);
      if (offset < 0) {
        return null;
      }
    }
    if ((flags & 0x10) != 0) {
      offset = findZeroTerminatedOffset(offset);
      if (offset < 0) {
        return null;
      }
    }
    if ((flags & 0x02) != 0) {
      if (headerBuffer.length < offset + 2) {
        return null;
      }
      offset += 2;
    }

    return offset;
  }

  private function findZeroTerminatedOffset(offset: Int): Int {
    var position = offset;
    while (position < headerBuffer.length) {
      if (headerBuffer[position] == 0) {
        return position + 1;
      }
      position++;
    }
    return -1;
  }

  private function updateState(data: Bytes): Void {
    crc.update(data, 0, data.length);
    totalSize += data.length;
  }

  private function ensureOpen(): Void {
    if (finished) {
      throw "Streaming gzip decoder already finished";
    }
  }

  private static function appendBytes(target: Array<Int>, bytes: Bytes): Void {
    for (i in 0...bytes.length) {
      target.push(bytes.get(i));
    }
  }
}
