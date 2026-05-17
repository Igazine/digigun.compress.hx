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
  private var sawMember: Bool;

  public function new(deflateDecoder: DeflateRFCStreamDecoder) {
    this.deflateDecoder = deflateDecoder;
    headerBuffer = [];
    trailerBuffer = [];
    headerParsed = false;
    crc = new Crc32();
    totalSize = 0;
    finished = false;
    sawMember = false;
  }

  public function write(data: Bytes): Bytes {
    ensureOpen();
    return processInput(data, false);
  }

  public function finish(): Bytes {
    ensureOpen();
    if (!headerParsed && !sawMember) {
      throw "Invalid gzip stream: too short";
    }
    var output = processInput(Bytes.alloc(0), true);
    finished = true;
    return output;
  }

  public function isFinished(): Bool {
    return finished;
  }

  private function processInput(data: Bytes, atEnd: Bool): Bytes {
    var emitted = new haxe.io.BytesBuffer();
    var pending = data;

    while (true) {
      if (!headerParsed) {
        if (pending.length > 0) {
          appendBytes(headerBuffer, pending);
        }
        var headerLength = tryParseHeaderLength();
        if (headerLength == null) {
          if (atEnd && sawMember) {
            break;
          }
          return emitted.getBytes();
        }
        headerParsed = true;
        pending = ByteFormat.fromArray(headerBuffer.slice(headerLength, headerBuffer.length));
        headerBuffer = [];
      }

      if (!deflateDecoder.isFinished()) {
        var output = atEnd && pending.length == 0
          ? deflateDecoder.finish()
          : deflateDecoder.write(pending);
        emitted.addBytes(output, 0, output.length);
        updateState(output);
        if (!deflateDecoder.isFinished()) {
          return emitted.getBytes();
        }

        pending = deflateDecoder.getUnreadInput();
      }

      if (pending.length > 0) {
        appendBytes(trailerBuffer, pending);
        pending = Bytes.alloc(0);
      }

      var remainder = tryConsumeTrailer(atEnd);
      if (remainder == null) {
        return emitted.getBytes();
      }

      sawMember = true;
      if (remainder.length == 0) {
        if (atEnd) {
          break;
        }
        resetMember();
        return emitted.getBytes();
      }

      resetMember();
      pending = remainder;
    }
    return emitted.getBytes();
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
      var xlen = ByteFormat.readUInt16LEFromArray(headerBuffer, offset);
      offset += 2;
      if (headerBuffer.length < offset + xlen) {
        return null;
      }
      offset += xlen;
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
      var expectedHeaderCrc = ByteFormat.readUInt16LEFromArray(headerBuffer, offset);
      var actualHeaderCrc = Crc32.make(ByteFormat.fromArray(headerBuffer.slice(0, offset))) & 0xFFFF;
      if (actualHeaderCrc != expectedHeaderCrc) {
        throw "Invalid gzip stream: header crc mismatch";
      }
      offset += 2;
    }

    return offset;
  }

  private function tryConsumeTrailer(atEnd: Bool): Null<Bytes> {
    if (trailerBuffer.length < 8) {
      if (atEnd) {
        throw "Invalid gzip stream: truncated trailer";
      }
      return null;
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

    return ByteFormat.fromArray(trailerBuffer.slice(8, trailerBuffer.length));
  }

  private function resetMember(): Void {
    deflateDecoder = new DeflateRFCStreamDecoder();
    trailerBuffer = [];
    headerParsed = false;
    crc = new Crc32();
    totalSize = 0;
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
